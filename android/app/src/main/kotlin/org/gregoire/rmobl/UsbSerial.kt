package org.gregoire.rmobl

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.hoho.android.usbserial.driver.UsbSerialDriver
import com.hoho.android.usbserial.driver.UsbSerialPort
import com.hoho.android.usbserial.driver.UsbSerialProber
import com.hoho.android.usbserial.util.SerialInputOutputManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

private const val PERMISSION_ACTION = "org.gregoire.rmobl.USB_PERMISSION"
private const val BAUD_RATE = 115200
private const val WRITE_TIMEOUT_MS = 2000

/**
 * Moves bytes to and from one USB serial device, as RNodes are on USB.
 *
 * Listening to the data stream reads, and the stream ends when the device is
 * lost. Writes and closing happen in order on one thread, so that what was
 * written reaches the device before it is closed. All entry points run on the
 * main thread.
 */
class UsbSerial(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private class Pending(val device: UsbDevice, val result: MethodChannel.Result)

    private val usb = activity.getSystemService(Context.USB_SERVICE) as UsbManager
    private val prober = UsbSerialProber.getDefaultProber()
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val methods = MethodChannel(messenger, "org.gregoire.rmobl/usb")
    private val data = EventChannel(messenger, "org.gregoire.rmobl/usb/data")
    private var port: UsbSerialPort? = null
    private var device: UsbDevice? = null
    private var reader: SerialInputOutputManager? = null
    private var sink: EventChannel.EventSink? = null
    private var pending: Pending? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                PERMISSION_ACTION -> permissionAnswered()
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    @Suppress("DEPRECATION") // The typed form needs API 33.
                    val gone: UsbDevice? = intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
                    if (gone?.deviceName == device?.deviceName) lost()
                }
            }
        }
    }

    init {
        methods.setMethodCallHandler(this)
        data.setStreamHandler(this)
        val filter = IntentFilter(PERMISSION_ACTION)
        filter.addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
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
        pending = null
        sink = null
        close(null)
        worker.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> result.success(list())
            "open" -> {
                val id = call.argument<Int>("id")
                if (id == null) result.error("open", "Expected a device", null)
                else open(id, result)
            }
            "write" -> {
                val bytes = call.arguments as? ByteArray
                if (bytes == null) result.error("open", "Expected bytes", null)
                else write(bytes, result)
            }
            "close" -> close(result)
            else -> result.notImplemented()
        }
    }

    private fun list(): List<Map<String, Any>> =
        usb.deviceList.values
            .filter { prober.probeDevice(it) != null }
            .sortedBy { it.deviceName }
            .map {
                mapOf(
                    "id" to it.deviceId,
                    "name" to (it.productName ?: "USB %04x:%04x".format(it.vendorId, it.productId)),
                )
            }

    private fun open(id: Int, result: MethodChannel.Result) {
        val found = usb.deviceList.values.firstOrNull { it.deviceId == id }
        if (found == null) {
            result.error("gone", "The device is not attached", null)
            return
        }
        val driver = prober.probeDevice(found)
        if (driver == null) {
            result.error("driver", "No driver for the device", null)
            return
        }
        if (usb.hasPermission(found)) {
            connect(driver, result)
            return
        }
        if (pending != null) {
            result.error("open", "A device is already being opened", null)
            return
        }
        pending = Pending(found, result)
        // The system adds its answer to the intent, so it must be mutable.
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        val answer = Intent(PERMISSION_ACTION).setPackage(activity.packageName)
        usb.requestPermission(found, PendingIntent.getBroadcast(activity, 0, answer, flags))
    }

    private fun permissionAnswered() {
        val waiting = pending ?: return
        pending = null
        // Asked of the system rather than read from the broadcast.
        val driver = prober.probeDevice(waiting.device)
        if (!usb.hasPermission(waiting.device) || driver == null) {
            waiting.result.error("permission", "Permission was refused", null)
        } else {
            connect(driver, waiting.result)
        }
    }

    private fun connect(driver: UsbSerialDriver, result: MethodChannel.Result) {
        close(null)
        val connection = usb.openDevice(driver.device)
        if (connection == null) {
            result.error("open", "The device cannot be opened", null)
            return
        }
        val opened = driver.ports.first()
        try {
            opened.open(connection)
            opened.setParameters(
                BAUD_RATE,
                8,
                UsbSerialPort.STOPBITS_1,
                UsbSerialPort.PARITY_NONE,
            )
            // Boards with a native USB port wait for DTR. With both set, boards
            // with a bridge chip are not reset.
            runCatching { opened.dtr = true }
            runCatching { opened.rts = true }
        } catch (error: Exception) {
            runCatching { opened.close() }
            connection.close()
            result.error("open", error.toString(), null)
            return
        }
        port = opened
        device = driver.device
        result.success(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stopReading()
        val open = port
        if (open == null) {
            events.endOfStream()
            return
        }
        sink = events
        val started = SerialInputOutputManager(
            open,
            object : SerialInputOutputManager.Listener {
                override fun onNewData(bytes: ByteArray) {
                    main.post { if (port === open) sink?.success(bytes) }
                }

                override fun onRunError(error: Exception) {
                    main.post { if (port === open) lost() }
                }
            },
        )
        reader = started
        started.start()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        stopReading()
    }

    private fun stopReading() {
        reader?.listener = null
        reader?.stop()
        reader = null
    }

    private fun write(bytes: ByteArray, result: MethodChannel.Result) {
        val open = port
        if (open == null) {
            result.error("gone", "No device is open", null)
            return
        }
        worker.execute {
            val outcome = runCatching { open.write(bytes, WRITE_TIMEOUT_MS) }
            main.post {
                outcome.fold(
                    { result.success(null) },
                    { result.error("open", it.toString(), null) },
                )
            }
        }
    }

    private fun lost() {
        sink?.endOfStream()
        sink = null
        close(null)
    }

    private fun close(result: MethodChannel.Result?) {
        stopReading()
        val closing = port
        port = null
        device = null
        if (closing == null) {
            result?.success(null)
            return
        }
        worker.execute {
            runCatching { closing.close() }
            if (result != null) main.post { result.success(null) }
        }
    }
}
