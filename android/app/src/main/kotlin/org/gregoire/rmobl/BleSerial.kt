package org.gregoire.rmobl

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

private const val PERMISSION_REQUEST = 0x524f
private const val CONNECT_TIMEOUT_MS = 20_000L
private const val WRITE_TIMEOUT_MS = 5_000L
private const val WANTED_MTU = 517
private const val DEFAULT_MTU = 23

/** What a write's header takes from the MTU. */
private const val WRITE_HEADER = 3

/** RNodes, stock and Reticulum-C, name themselves "RNode XXXX". */
private const val NAME_PREFIX = "RNode"

/** The Nordic UART service: the host writes to RX and is notified on TX. */
private val SERVICE = UUID.fromString("6e400001-b5a3-f393-e0a9-e50e24dcca9e")
private val RX = UUID.fromString("6e400002-b5a3-f393-e0a9-e50e24dcca9e")
private val TX = UUID.fromString("6e400003-b5a3-f393-e0a9-e50e24dcca9e")
private val NOTIFICATIONS = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

/** GATT statuses that mean the link is not paired well enough. */
private val PAIRING_FAILURES = setOf(
    BluetoothGatt.GATT_INSUFFICIENT_AUTHENTICATION,
    BluetoothGatt.GATT_INSUFFICIENT_AUTHORIZATION,
    BluetoothGatt.GATT_INSUFFICIENT_ENCRYPTION,
    137, // The stack's own "authentication failed".
)

/**
 * Moves bytes to and from one paired RNode over Bluetooth LE.
 *
 * Listening to the data stream receives, and the stream ends when the radio is
 * lost. Writes are sent in order, one at a time, and closing waits for them, so
 * that what was written reaches the radio first. All state belongs to the main
 * thread, to which the GATT callbacks are posted.
 */
// Every use of a device follows a check of the permission in list or open.
@SuppressLint("MissingPermission")
class BleSerial(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private class Write(bytes: ByteArray, val result: MethodChannel.Result) {
        var rest = bytes
    }

    private val adapter: BluetoothAdapter? =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter
    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(messenger, "org.gregoire.rmobl/ble")
    private val data = EventChannel(messenger, "org.gregoire.rmobl/ble/data")
    private var link: Link? = null
    private var sink: EventChannel.EventSink? = null
    private val waitingToList = mutableListOf<MethodChannel.Result>()

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val state = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.STATE_ON)
            if (state == BluetoothAdapter.STATE_TURNING_OFF || state == BluetoothAdapter.STATE_OFF) {
                link?.fail("off")
            }
        }
    }

    init {
        methods.setMethodCallHandler(this)
        data.setStreamHandler(this)
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(receiver, filter)
        }
    }

    fun dispose() {
        activity.unregisterReceiver(receiver)
        methods.setMethodCallHandler(null)
        data.setStreamHandler(null)
        waitingToList.clear()
        sink = null
        link?.end()
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        val waiting = waitingToList.toList()
        waitingToList.clear()
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        for (result in waiting) {
            if (granted) list(result)
            else result.error("permission", "Permission was refused", null)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> list(result)
            "open" -> {
                val id = call.argument<String>("id")
                if (id == null) result.error("open", "Expected a device", null)
                else open(id, result)
            }
            "write" -> {
                val bytes = call.arguments as? ByteArray
                val open = link?.takeIf { it.ready }
                when {
                    bytes == null -> result.error("open", "Expected bytes", null)
                    open == null -> result.error("gone", "No radio is open", null)
                    else -> open.write(bytes, result)
                }
            }
            "close" -> link?.close(result) ?: result.success(null)
            else -> result.notImplemented()
        }
    }

    private fun supported() =
        adapter != null &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)

    private fun permitted() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED

    private fun list(result: MethodChannel.Result) {
        if (!supported()) {
            result.error("unsupported", "No Bluetooth LE", null)
            return
        }
        if (!permitted()) {
            waitingToList.add(result)
            // permitted() is always true below API 31.
            if (waitingToList.size == 1 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                activity.requestPermissions(
                    arrayOf(Manifest.permission.BLUETOOTH_CONNECT),
                    PERMISSION_REQUEST,
                )
            }
            return
        }
        if (!adapter!!.isEnabled) {
            result.error("off", "Bluetooth is off", null)
            return
        }
        result.success(
            adapter.bondedDevices.orEmpty()
                .filter {
                    it.name?.startsWith(NAME_PREFIX) == true &&
                        it.type != BluetoothDevice.DEVICE_TYPE_CLASSIC
                }
                .sortedBy { it.name }
                .map { mapOf("id" to it.address, "name" to it.name) },
        )
    }

    private fun open(id: String, result: MethodChannel.Result) {
        val refusal = when {
            !supported() -> "unsupported"
            !permitted() -> "permission"
            !adapter!!.isEnabled -> "off"
            else -> null
        }
        if (refusal != null) {
            result.error(refusal, "Bluetooth cannot be used", null)
            return
        }
        val device = adapter!!.bondedDevices.orEmpty().firstOrNull { it.address == id }
        if (device == null) {
            result.error("unpaired", "The radio is not paired", null)
            return
        }
        // A new attempt ends what came before, finished or not.
        link?.fail("open")
        Link(result).also { link = it }.connect(device)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        if (link?.ready != true) {
            events.endOfStream()
            return
        }
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    /** One connection to a radio. Only the one in [link] is listened to. */
    private inner class Link(private var opening: MethodChannel.Result?) :
        BluetoothGattCallback() {
        private var gatt: BluetoothGatt? = null
        private var receive: BluetoothGattCharacteristic? = null
        private var mtu = DEFAULT_MTU
        private var discovering = false
        private val writes = ArrayDeque<Write>()
        private var sending = false
        private var closing: MethodChannel.Result? = null
        var ready = false
            private set

        private val connectTimeout = Runnable { fail("unreachable") }
        private val writeTimeout = Runnable { fail("open") }

        fun connect(device: BluetoothDevice) {
            main.postDelayed(connectTimeout, CONNECT_TIMEOUT_MS)
            gatt = device.connectGatt(
                activity.applicationContext,
                false,
                this,
                BluetoothDevice.TRANSPORT_LE,
            )
            if (gatt == null) fail("unreachable")
        }

        fun write(bytes: ByteArray, result: MethodChannel.Result) {
            writes.addLast(Write(bytes, result))
            send()
        }

        fun close(result: MethodChannel.Result) {
            if (opening != null) {
                // Given up while connecting: the open fails, and nothing waits.
                fail("open")
                result.success(null)
                return
            }
            closing = result
            if (writes.isEmpty()) end()
        }

        /** Ends the link because of [code], telling whoever is waiting. */
        fun fail(code: String) {
            if (link !== this) return
            val attempt = opening
            opening = null
            attempt?.error(code, "The radio did not open", null)
            if (ready) {
                sink?.endOfStream()
                sink = null
            }
            end()
        }

        /** Lets the connection go. Writes still waiting have failed. */
        fun end() {
            if (link !== this) return
            link = null
            ready = false
            main.removeCallbacks(connectTimeout)
            main.removeCallbacks(writeTimeout)
            while (writes.isNotEmpty()) {
                writes.removeFirst().result.error("gone", "The radio was lost", null)
            }
            gatt?.let {
                it.disconnect()
                it.close()
            }
            gatt = null
            closing?.success(null)
            closing = null
        }

        /** Sends the next chunk, unless one is on its way. */
        private fun send() {
            if (sending) return
            val next = writes.firstOrNull() ?: return
            val connection = gatt ?: return
            val target = receive ?: return
            val size = minOf(next.rest.size, mtu - WRITE_HEADER)
            val chunk = next.rest.copyOfRange(0, size)
            next.rest = next.rest.copyOfRange(size, next.rest.size)
            sending = true
            main.postDelayed(writeTimeout, WRITE_TIMEOUT_MS)
            if (!put(connection, target, chunk)) fail("open")
        }

        private fun sent(status: Int) {
            main.removeCallbacks(writeTimeout)
            if (status != BluetoothGatt.GATT_SUCCESS) {
                fail("open")
                return
            }
            sending = false
            val current = writes.firstOrNull() ?: return
            if (current.rest.isEmpty()) {
                writes.removeFirst()
                current.result.success(null)
            }
            if (writes.isEmpty() && closing != null) end() else send()
        }

        private fun put(
            connection: BluetoothGatt,
            target: BluetoothGattCharacteristic,
            bytes: ByteArray,
        ): Boolean {
            val type = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                return connection.writeCharacteristic(target, bytes, type) ==
                    BluetoothStatusCodes.SUCCESS
            }
            @Suppress("DEPRECATION") // The replacement needs API 33.
            return run {
                target.writeType = type
                target.value = bytes
                connection.writeCharacteristic(target)
            }
        }

        private fun discover() {
            if (discovering) return
            discovering = true
            if (gatt?.discoverServices() != true) fail("unreachable")
        }

        private fun subscribe() {
            val connection = gatt ?: return
            val service = connection.getService(SERVICE)
            val notify = service?.getCharacteristic(TX)
            val enable = notify?.getDescriptor(NOTIFICATIONS)
            receive = service?.getCharacteristic(RX)
            if (receive == null || notify == null || enable == null) {
                fail("service")
                return
            }
            val value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            val asked = connection.setCharacteristicNotification(notify, true) &&
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    connection.writeDescriptor(enable, value) == BluetoothStatusCodes.SUCCESS
                } else {
                    @Suppress("DEPRECATION") // The replacement needs API 33.
                    run {
                        enable.value = value
                        connection.writeDescriptor(enable)
                    }
                }
            if (!asked) fail("open")
        }

        private fun subscribed(status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                fail(if (status in PAIRING_FAILURES) "unpaired" else "open")
                return
            }
            main.removeCallbacks(connectTimeout)
            ready = true
            opening?.success(null)
            opening = null
        }

        private fun received(bytes: ByteArray) {
            sink?.success(bytes)
        }

        /** Runs [action] on the main thread, unless this link has ended. */
        private fun onMain(action: () -> Unit) {
            main.post { if (link === this) action() }
        }

        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) =
            onMain {
                if (newState == BluetoothProfile.STATE_CONNECTED &&
                    status == BluetoothGatt.GATT_SUCCESS
                ) {
                    if (!gatt.requestMtu(WANTED_MTU)) discover()
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    val refused = status == BluetoothGatt.GATT_INSUFFICIENT_AUTHENTICATION
                    fail(if (refused) "unpaired" else "unreachable")
                }
            }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) = onMain {
            if (status == BluetoothGatt.GATT_SUCCESS) this.mtu = mtu
            discover()
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) = onMain {
            if (status == BluetoothGatt.GATT_SUCCESS) subscribe() else fail("unreachable")
        }

        override fun onDescriptorWrite(
            gatt: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int,
        ) = onMain { subscribed(status) }

        override fun onCharacteristicWrite(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) = onMain { sent(status) }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) = onMain { received(value) }

        @Deprecated("Called below API 33.")
        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
        ) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return
            // Copied now: the next notification overwrites it.
            @Suppress("DEPRECATION")
            val value = characteristic.value?.copyOf() ?: return
            onMain { received(value) }
        }
    }
}
