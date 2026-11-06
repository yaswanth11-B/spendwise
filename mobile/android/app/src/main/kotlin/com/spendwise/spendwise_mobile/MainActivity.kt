package com.spendwise.spendwise_mobile

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NotificationCaptureBridge.METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            NotificationCaptureBridge.handleMethodCall(this, call, result)
        }
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NotificationCaptureBridge.EVENT_CHANNEL,
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    NotificationCaptureBridge.setEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    NotificationCaptureBridge.setEventSink(null)
                }
            },
        )
    }

    @Deprecated("Deprecated in Android")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (NotificationCaptureBridge.handlesPermissionRequest(requestCode)) {
            NotificationCaptureBridge.onNotificationPermissionResult(
                grantResults.isNotEmpty() &&
                    grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED,
            )
        }
    }
}
