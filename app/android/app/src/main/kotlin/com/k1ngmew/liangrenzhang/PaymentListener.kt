package com.k1ngmew.liangrenzhang

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference
import java.security.MessageDigest
import java.util.concurrent.Executors

class PaymentListener : NotificationListenerService() {
    private val worker = Executors.newSingleThreadExecutor()
    private val active = mutableMapOf<String, String>()

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val prefs = store(this)
        val scope = prefs.getString("scope", null) ?: return
        val enabled = prefs.getStringSet("sources", null) ?: return
        val source = when (sbn.packageName) {
            "com.tencent.mm" -> "wechat"
            "com.eg.android.AlipayGphone" -> "alipay"
            else -> if ("sms" in enabled && sbn.packageName == Telephony.Sms.getDefaultSmsPackage(this)) "sms" else return
        }
        if (source !in enabled) return
        val n = sbn.notification
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0 || n.flags and Notification.FLAG_ONGOING_EVENT != 0) return
        val epoch = prefs.getLong("epoch", 0)
        worker.execute {
            if (!allowed(this, scope, source, epoch)) return@execute
            val extras = n.extras ?: return@execute
            val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
            val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))
                ?.toString() ?: return@execute
            val payment = PaymentParser.parse(source, title, body, sbn.postTime) ?: return@execute
            val fingerprint = digest(listOf(scope, source, sbn.key, payment.cents, payment.merchant,
                payment.channel, n.`when`).joinToString("|"))
            if (active[sbn.key] == fingerprint) return@execute
            val token = digest(fingerprint + "|" + sbn.postTime)
            val row = JSONObject().put("token", token).put("source", source).put("scope", scope)
                .put("time", payment.time).put("amount", payment.cents).put("channel", payment.channel)
                .put("merchant", payment.merchant)
            synchronized(lock) {
                if (!allowed(this, scope, source, epoch)) return@execute
                if (!prefs.edit().putString("row:$token", row.toString()).commit()) return@execute
                active[sbn.key] = fingerprint
            }
            android.os.Handler(mainLooper).post { channel?.get()?.invokeMethod("captureChanged", null) }
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        worker.execute { active.remove(sbn.key) }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    companion object {
        var channel: WeakReference<MethodChannel>? = null
        private val lock = Any()
        private const val policy = "2026-12-23"
        private const val lifetime = 30L * 24 * 60 * 60 * 1000
        private fun digest(value: String) = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
            .joinToString("") { "%02x".format(it) }
        private fun store(ctx: Context) = ctx.getSharedPreferences("payment_inbox", Context.MODE_PRIVATE)
        private fun granted(ctx: Context): Boolean {
            val component = ComponentName(ctx, PaymentListener::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                return ctx.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
            }
            // Android 8.0 lacks NotificationManager's component-level check.
            val enabled = Settings.Secure.getString(ctx.contentResolver, "enabled_notification_listeners")
            return enabled?.split(':')?.any { ComponentName.unflattenFromString(it) == component } == true
        }
        private fun allowed(ctx: Context, scope: String, source: String, epoch: Long): Boolean {
            val p = store(ctx)
            return p.getLong("epoch", 0) == epoch && p.getString("scope", null) == scope &&
                source in (p.getStringSet("sources", null) ?: return false) &&
                runCatching { File(ctx.filesDir, "privacy_consent").readText().trim() == policy }.getOrDefault(false)
        }

        fun status(ctx: Context, scope: String): Map<String, Any> {
            val p = store(ctx)
            val access = granted(ctx)
            if (!access && p.contains("scope")) stop(ctx, false)
            val enabled = access && p.getString("scope", null) == scope
            return mapOf("supported" to true, "granted" to access,
                "sources" to if (enabled) p.getStringSet("sources", emptySet())!!.toList() else emptyList<String>())
        }

        fun configure(ctx: Context, scope: String, sources: List<String>, version: String): Boolean = synchronized(lock) {
            if (sources.isEmpty()) return stop(ctx, false)
            if (scope.isBlank() || version != policy || !granted(ctx)) return false
            val p = store(ctx)
            p.edit().putString("scope", scope).putStringSet("sources", sources.toSet())
                .putLong("epoch", p.getLong("epoch", 0) + 1).commit()
        }

        fun stop(ctx: Context, clear: Boolean): Boolean = synchronized(lock) {
            val p = store(ctx)
            val editor = p.edit()
            if (clear) editor.clear()
            editor.remove("scope").remove("sources").putLong("epoch", p.getLong("epoch", 0) + 1).commit()
        }

        fun read(ctx: Context, scope: String): List<Map<String, Any>> = synchronized(lock) {
            val p = store(ctx)
            val rows = mutableListOf<Map<String, Any>>()
            val expired = p.edit()
            for ((key, value) in p.all) {
                if (!key.startsWith("row:")) continue
                val row = runCatching { JSONObject(value as String) }.getOrNull()
                if (row == null || row.optLong("time") < System.currentTimeMillis() - lifetime) {
                    expired.remove(key)
                } else if (row.optString("scope") == scope) {
                    rows.add(row.keys().asSequence().associateWith { row.get(it) })
                }
            }
            expired.apply()
            rows.sortedBy { (it["time"] as Number).toLong() }
        }

        fun ack(ctx: Context, tokens: List<String>) = synchronized(lock) {
            val editor = store(ctx).edit()
            tokens.forEach { editor.remove("row:$it") }
            editor.commit()
        }
    }
}
