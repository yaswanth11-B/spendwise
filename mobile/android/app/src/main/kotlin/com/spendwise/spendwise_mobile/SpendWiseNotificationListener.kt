package com.spendwise.spendwise_mobile

import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.concurrent.Executors

class SpendWiseNotificationListener : NotificationListenerService() {
    private val processor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "SpendWiseCapture").apply { isDaemon = true }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val isSmsNotificationApp = isSupportedSmsNotificationApp(sbn.packageName)
        if (sbn.packageName !in SUPPORTED_PACKAGES && !isSmsNotificationApp) return
        if (isSmsNotificationApp &&
            sbn.notification.category != android.app.Notification.CATEGORY_MESSAGE
        ) return
        val ownerHash = NativeCaptureOwner.currentHash(this) ?: return
        try {
            val extras = sbn.notification.extras ?: return
            val packageName = sbn.packageName
            val eventId = notificationEventId(sbn)
            val title = extras.text("android.title")
            val body = notificationBody(extras)
            val detectedAtMillis = sbn.postTime
            processor.execute {
                processNotification(
                    packageName,
                    eventId,
                    title,
                    body,
                    detectedAtMillis,
                    isSmsNotificationApp,
                    ownerHash,
                )
            }
        } catch (_: Exception) {
            Log.w(TAG, "A supported notification could not be queued for processing.")
        }
    }

    private fun processNotification(
        packageName: String,
        eventId: String,
        title: String?,
        body: String?,
        detectedAtMillis: Long,
        isSmsNotificationApp: Boolean,
        ownerHash: String,
    ) {
        try {
            val parsed = ProviderNotificationParser.parse(
                packageName = packageName,
                sourceEventId = eventId,
                title = title,
                body = body,
                detectedAtMillis = detectedAtMillis,
                isSmsNotificationApp = isSmsNotificationApp,
            ) ?: return
            val store = NativeCandidateStore(this)
            val stored = try {
                store.insertIfNew(parsed, ownerHash)
            } finally {
                store.close()
            }
            if (!stored.inserted) return
            if (stored.candidate.confidence != NativeTransactionCandidate.CONFIDENCE_HIGH) {
                NativeReviewNotifications.showCandidate(this, stored.candidate)
            }
            NotificationCaptureBridge.emit(stored.candidate)
            Log.i(
                TAG,
                "candidate persisted; confidence=${stored.candidate.confidence}; " +
                    "reason=${stored.candidate.confidenceReason}",
            )
        } catch (_: Exception) {
            Log.w(TAG, "A supported notification could not be parsed or stored.")
        }
    }

    override fun onDestroy() {
        processor.shutdown()
        super.onDestroy()
    }

    private fun notificationBody(extras: Bundle): String? {
        val parts = listOf("android.text", "android.bigText")
            .mapNotNull { extras.text(it) }
            .toMutableList()
        extras.getCharSequenceArray("android.textLines")
            ?.mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
            ?.let(parts::addAll)
        return parts.distinct().joinToString(". ")
            .takeIf { it.isNotBlank() && it.length <= MAX_NOTIFICATION_CHARS }
    }

    private fun Bundle.text(key: String): String? =
        getCharSequence(key)?.toString()?.trim()?.takeIf(String::isNotEmpty)

    private fun notificationEventId(sbn: StatusBarNotification): String {
        val identity = listOf(
            sbn.packageName,
            sbn.tag.orEmpty(),
            sbn.id.toString(),
            sbn.postTime.toString(),
        ).joinToString("|")
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(identity.toByteArray(StandardCharsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return "event:$digest"
    }

    companion object {
        private const val TAG = "SpendWiseCapture"
        private const val MAX_NOTIFICATION_CHARS = 4_000
        private val SUPPORTED_PACKAGES = setOf(
            "com.google.android.apps.nbu.paisa.user",
            "com.phonepe.app",
            "net.one97.paytm",
            "in.org.npci.upiapp",
        )
    }
}

private val SMS_NOTIFICATION_PACKAGES = setOf(
    "com.google.android.apps.messaging",
    "com.samsung.android.messaging",
    "com.android.messaging",
    "com.android.mms",
    "com.motorola.messaging",
    "com.miui.sms",
)

internal fun isSupportedSmsNotificationApp(packageName: String): Boolean =
    packageName in SMS_NOTIFICATION_PACKAGES
