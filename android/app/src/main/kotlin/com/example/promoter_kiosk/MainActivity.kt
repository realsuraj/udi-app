package com.example.promoter_kiosk

import android.Manifest
import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {
    companion object {
        const val ACTION_PUNCH_OUT = "com.example.promoter_kiosk.ACTION_PUNCH_OUT"
    }

    private var notificationChannel: MethodChannel? = null
    private var pendingPunchOut = false

    private fun handlePunchOutIntent(intent: Intent?) {
        if (intent?.action != ACTION_PUNCH_OUT) return
        intent.action = null
        pendingPunchOut = true
        notificationChannel?.invokeMethod("punchOutRequested", null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handlePunchOutIntent(intent)
    }

    private fun checkFace(bytes: ByteArray, result: MethodChannel.Result) {
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        if (bitmap == null) {
            result.success(null)
            return
        }
        val detector = FaceDetection.getClient(FaceDetectorOptions.Builder().build())
        detector.process(InputImage.fromBitmap(bitmap, 0)).addOnCompleteListener { task ->
            detector.close()
            bitmap.recycle()
            result.success(if (task.isSuccessful) task.result.isNotEmpty() else null)
        }
    }

    private var notificationPermissionResult: MethodChannel.Result? = null

    private val notificationPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            notificationPermissionResult?.success(granted)
            notificationPermissionResult = null
            if (
                !granted &&
                !shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
            ) {
                startActivity(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(
                        Settings.EXTRA_APP_PACKAGE,
                        packageName
                    )
                )
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "promoter_kiosk/selfie")
            .setMethodCallHandler { call, result ->
                if (call.method == "hasFace") checkFace(call.arguments as ByteArray, result)
                else result.notImplemented()
            }
        AppUpdateInstaller(this).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "promoter_kiosk/attendance")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> {
                            AttendanceLocationService.start(this, JSONObject(call.arguments as Map<*, *>))
                            result.success(null)
                        }
                        "stop" -> {
                            AttendanceLocationService.stop(this)
                            result.success(null)
                        }
                        "status" -> result.success(AttendanceLocationService.status(this))
                        "isBackgroundRestricted" -> result.success(AttendanceLocationService.isBackgroundRestricted(this))
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("ATTENDANCE_SERVICE", error.message, null)
                }
            }
        notificationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "promoter_kiosk/notifications").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingPunchOut" -> {
                        val pending = pendingPunchOut
                        pendingPunchOut = false
                        result.success(pending)
                    }
                    "requestAttendanceNotificationPermission" -> {
                        if (
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else if (notificationPermissionResult != null) {
                            result.error("REQUEST_IN_PROGRESS", "Notification permission request is already open.", null)
                        } else {
                            notificationPermissionResult = result
                            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        handlePunchOutIntent(intent)
    }
}
