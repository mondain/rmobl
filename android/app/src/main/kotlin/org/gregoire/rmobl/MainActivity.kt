package org.gregoire.rmobl

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var audio: VoiceAudio? = null
    private var identity: IdentityStore? = null
    private var usb: UsbSerial? = null
    private var ble: BleSerial? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Applies only while this window is on screen.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audio = VoiceAudio(this, flutterEngine.dartExecutor.binaryMessenger)
        identity = IdentityStore(this, flutterEngine.dartExecutor.binaryMessenger)
        usb = UsbSerial(this, flutterEngine.dartExecutor.binaryMessenger)
        ble = BleSerial(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audio?.dispose()
        audio = null
        identity?.dispose()
        identity = null
        usb?.dispose()
        usb = null
        ble?.dispose()
        ble = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        audio?.resume()
    }

    override fun onPause() {
        audio?.pause()
        super.onPause()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        identity?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        audio?.onPermissionResult(requestCode, grantResults)
        ble?.onPermissionResult(requestCode, grantResults)
    }
}
