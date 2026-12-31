package com.k1ngmew.liangrenzhang

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var receiptResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "couple_ledger/native")
        PaymentListener.channel = java.lang.ref.WeakReference(channel)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickReceipt" -> pickReceipt(result)
                "captureStatus" -> result.success(PaymentListener.status(this, call.argument<String>("scope") ?: ""))
                "configureCapture" -> result.success(PaymentListener.configure(this, call.argument<String>("scope") ?: "",
                    call.argument<List<String>>("sources") ?: emptyList(), call.argument<String>("policy") ?: ""))
                "stopCapture" -> result.success(PaymentListener.stop(this, call.argument<Boolean>("clear") == true))
                "readCaptures" -> result.success(PaymentListener.read(this, call.argument<String>("scope") ?: ""))
                "ackCaptures" -> result.success(PaymentListener.ack(this, call.argument<List<String>>("tokens") ?: emptyList()))
                "openCaptureSettings" -> result.success(startSafely(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)))
                "platform" -> result.success("android")
                "filesDir" -> result.success(filesDir.absolutePath)
                "appVersion" -> result.success(appVersion())
                "notificationsEnabled" -> result.success(notificationsEnabled())
                "requestNotificationPermission" -> requestNotificationPermission(result)
                "startAlertService" -> {
                    AlertService.configure(
                        this,
                        baseUrl = call.argument<String>("baseUrl") ?: "",
                        token = call.argument<String>("token") ?: "",
                        userId = call.argument<String>("userId") ?: "",
                        caPem = call.argument<String>("caPem") ?: "",
                    )
                    AlertService.start(this)
                    result.success(null)
                }
                "stopAlertService" -> {
                    AlertService.disable(this)
                    result.success(null)
                }
                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(PowerManager::class.java)
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "requestIgnoreBatteryOptimizations" -> {
                    startSafely(
                        Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                    )
                    result.success(null)
                }
                "openAppSettings" -> {
                    startSafely(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pickReceipt(result: MethodChannel.Result) {
        if (receiptResult != null) return result.error("busy", "正在选择图片", null)
        receiptResult = result
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }, REQUEST_RECEIPT)
        } catch (e: Exception) {
            receiptResult = null
            result.error("picker", "无法打开图片选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_RECEIPT) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = receiptResult ?: return
        receiptResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return result.success(null)
        thread(name = "receipt") {
            val encoded = runCatching { readReceipt(uri) }.getOrNull()
            runOnUiThread {
                if (encoded == null) result.error("receipt", "无法读取截图", null)
                else result.success(encoded)
            }
        }
    }

    // Decode a sampled bitmap and re-encode the pixels without metadata.
    private fun readReceipt(uri: Uri): String? {
        require(uri.scheme == "content")
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, opts) }
        val edge = maxOf(opts.outWidth, opts.outHeight)
        require(opts.outWidth > 0 && opts.outHeight > 0)
        opts.inJustDecodeBounds = false
        opts.inSampleSize = 1
        while (edge / opts.inSampleSize > 3000) opts.inSampleSize *= 2
        val source = contentResolver.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, opts) }
            ?: return null
        try {
            for (limit in listOf(1800, 1440, 1080, 800, 600)) {
                val scale = minOf(1f, limit.toFloat() / maxOf(source.width, source.height))
                val resized = Bitmap.createScaledBitmap(source, maxOf(1, (source.width * scale).roundToInt()),
                    maxOf(1, (source.height * scale).roundToInt()), true)
                val output = ByteArrayOutputStream()
                try {
                    if (resized.compress(Bitmap.CompressFormat.JPEG, 85, output) && output.size() <= 240 * 1024) {
                        return Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
                    }
                } finally {
                    if (resized !== source) resized.recycle()
                }
            }
        } finally {
            source.recycle()
        }
        return null
    }

    private fun appVersion(): String =
        try {
            packageManager.getPackageInfo(packageName, 0).versionName ?: ""
        } catch (e: PackageManager.NameNotFoundException) {
            ""
        }

    private fun notificationsEnabled(): Boolean =
        getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || notificationsEnabled()) {
            if (!notificationsEnabled()) {
                startSafely(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
            }
            result.success(notificationsEnabled())
            return
        }
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATIONS) {
            pendingPermissionResult?.success(notificationsEnabled())
            pendingPermissionResult = null
        }
    }

    private fun startSafely(vararg intents: Intent): Boolean {
        for (intent in intents) {
            try {
                startActivity(intent)
                return true
            } catch (e: Exception) {
                // try the next, more generic settings screen
            }
        }
        return false
    }

    companion object {
        private const val REQUEST_NOTIFICATIONS = 1001
        private const val REQUEST_RECEIPT = 1002
    }
}
