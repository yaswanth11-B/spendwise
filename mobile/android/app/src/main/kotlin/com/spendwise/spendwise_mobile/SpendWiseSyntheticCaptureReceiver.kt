package com.spendwise.spendwise_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class SpendWiseSyntheticCaptureReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Log.i(TAG, "synthetic receiver invoked")
        if (!BuildConfig.DEBUG) {
            Log.w(TAG, "synthetic validation failed: debug build required")
            return
        }
        if (intent.action != ACTION_SYNTHETIC_CAPTURE) {
            Log.w(TAG, "synthetic validation failed: unsupported action")
            return
        }

        val outcome = try {
            processSyntheticEvent(context, intent)
        } catch (error: Exception) {
            Log.e(TAG, "synthetic processing failed (${error.javaClass.simpleName})")
            return
        }
        when (outcome) {
            SyntheticCaptureOutcome.INVALID_INPUT ->
                Log.e(TAG, "synthetic event rejected: invalid required fields")
            SyntheticCaptureOutcome.MISSING_OWNER ->
                Log.e(TAG, "synthetic event rejected: capture scope unavailable")
            SyntheticCaptureOutcome.PARSE_REJECTED ->
                Log.i(TAG, "synthetic parsing result=rejected")
            SyntheticCaptureOutcome.STORAGE_FAILED ->
                Log.e(TAG, "synthetic candidate persistence failed")
            SyntheticCaptureOutcome.NOTIFICATION_FAILED ->
                Log.e(TAG, "synthetic notification posting failed")
            SyntheticCaptureOutcome.DEDUPLICATED ->
                Log.i(TAG, "synthetic candidate persistence=duplicate")
            SyntheticCaptureOutcome.PERSISTED_AUTO_CONFIRMED ->
                Log.i(TAG, "synthetic candidate auto-confirmed locally; approval notification suppressed")
            SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_POSTED ->
                Log.i(TAG, "synthetic candidate persisted; notification posted")
            SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_BLOCKED ->
                Log.w(TAG, "synthetic candidate persisted; notification blocked by Android settings")
        }
    }

    internal fun processSyntheticEvent(
        context: Context,
        intent: Intent,
    ): SyntheticCaptureOutcome {
        val packageName = intent.getStringExtra("providerPackage")
        val eventId = intent.getStringExtra("eventId")
        val detectedAt = intent.getLongExtra("detectedAtMillis", System.currentTimeMillis())
        if (packageName.isNullOrBlank() ||
            eventId.isNullOrBlank() ||
            eventId.length > MAX_EVENT_ID_LENGTH ||
            detectedAt <= 0
        ) {
            Log.w(TAG, "synthetic validation failed: required fields invalid")
            return SyntheticCaptureOutcome.INVALID_INPUT
        }
        Log.i(TAG, "synthetic validation passed")

        val ownerHash = NativeCaptureOwner.currentHash(context)
            ?: return SyntheticCaptureOutcome.MISSING_OWNER.also {
                Log.w(TAG, "synthetic validation failed: capture scope unavailable")
            }
        val candidate = ProviderNotificationParser.parse(
            packageName,
            "synthetic:$eventId",
            intent.getStringExtra("title"),
            intent.getStringExtra("body"),
            detectedAt,
            isSmsNotificationApp = isSupportedSmsNotificationApp(packageName),
        ) ?: return SyntheticCaptureOutcome.PARSE_REJECTED.also {
            Log.i(TAG, "synthetic parsing result=rejected")
        }
        Log.i(TAG, "synthetic parsing result=accepted")

        val store = NativeCandidateStore(context)
        val stored = try {
            store.insertIfNew(candidate, ownerHash)
        } catch (error: Exception) {
            Log.e(TAG, "synthetic candidate persistence failed (${error.javaClass.simpleName})")
            return SyntheticCaptureOutcome.STORAGE_FAILED
        } finally {
            store.close()
        }
        if (!stored.inserted) return SyntheticCaptureOutcome.DEDUPLICATED
        Log.i(TAG, "synthetic candidate persistence=inserted")

        val outcome = if (stored.candidate.confidence == NativeTransactionCandidate.CONFIDENCE_HIGH) {
            SyntheticCaptureOutcome.PERSISTED_AUTO_CONFIRMED
        } else {
            val notificationPosted = try {
                NativeReviewNotifications.showCandidate(context, stored.candidate)
            } catch (error: Exception) {
                Log.e(TAG, "synthetic notification posting failed (${error.javaClass.simpleName})")
                return SyntheticCaptureOutcome.NOTIFICATION_FAILED
            }
            if (notificationPosted) {
                SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_POSTED
            } else {
                SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_BLOCKED
            }
        }
        try {
            NotificationCaptureBridge.emit(stored.candidate)
        } catch (error: Exception) {
            Log.w(TAG, "synthetic optional event update failed (${error.javaClass.simpleName})")
        }
        return outcome
    }

    companion object {
        const val ACTION_SYNTHETIC_CAPTURE = "com.spendwise.mobile.DEBUG_SYNTHETIC_CAPTURE"
        private const val MAX_EVENT_ID_LENGTH = 100
        private const val TAG = "SpendWiseCapture"
    }
}

internal enum class SyntheticCaptureOutcome {
    INVALID_INPUT,
    MISSING_OWNER,
    PARSE_REJECTED,
    DEDUPLICATED,
    PERSISTED_AUTO_CONFIRMED,
    PERSISTED_NOTIFICATION_POSTED,
    PERSISTED_NOTIFICATION_BLOCKED,
    STORAGE_FAILED,
    NOTIFICATION_FAILED,
}
