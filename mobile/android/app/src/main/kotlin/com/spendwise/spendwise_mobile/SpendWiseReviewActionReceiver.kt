package com.spendwise.spendwise_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class SpendWiseReviewActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val candidateId = intent.getStringExtra("candidateId") ?: return
        val action = when (intent.action) {
            NativeReviewNotifications.ACTION_CONFIRM -> "confirm"
            NativeReviewNotifications.ACTION_REJECT -> "reject"
            NativeReviewNotifications.ACTION_REVIEW_LATER -> "review_later"
            else -> return
        }
        try {
            NativeLocalReviewActions.record(context, candidateId, action)
        } catch (_: Exception) {
            Log.w(TAG, "Unable to persist a notification review action.")
        }
    }

    companion object {
        private const val TAG = "SpendWiseReview"
    }
}

object NativeLocalReviewActions {
    fun record(
        context: Context,
        candidateId: String,
        action: String,
    ): NativeTransactionCandidate? {
        val ownerHash = NativeCaptureOwner.currentHash(context) ?: return null
        val localOnly = NativeCaptureOwner.isLocalOnly(context)
        var changed = false
        val updated = NativeCandidateStore(context).update(candidateId, ownerHash) { current ->
            when {
                current.state == NativeTransactionCandidate.STATE_AUTO_CONFIRMED_LOCAL ||
                    current.state == NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC ->
                    current
                current.confidence == NativeTransactionCandidate.CONFIDENCE_LOW &&
                    action == "confirm" -> current
                current.state == NativeTransactionCandidate.STATE_ACTION_SYNCED -> current
                current.action == action -> current
                current.action == null -> {
                    changed = true
                    current.copy(
                        state = NativeTransactionCandidate.STATE_ACTION_QUEUED,
                        action = action,
                    )
                }
                localOnly && current.action == "review_later" &&
                    action in setOf("confirm", "reject") -> {
                    changed = true
                    current.copy(
                        state = NativeTransactionCandidate.STATE_ACTION_QUEUED,
                        action = action,
                    )
                }
                else -> current
            }
        } ?: return null
        if (changed) {
            NativeReviewNotifications.cancelCandidate(context, candidateId)
            if (localOnly && action == "review_later") {
                NativeReviewNotifications.scheduleNextReminder(context, updated)
            }
        }
        return updated
    }
}

class SpendWiseAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != NativeReviewNotifications.ACTION_REMINDER) return
        val candidateId = intent.getStringExtra("candidateId") ?: return
        NativeReviewNotifications.cancelReminder(context, candidateId)
        NativeReviewNotifications.showReminder(context, candidateId)
    }
}

class SpendWiseBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == NativeReviewNotifications.ACTION_BOOT) {
            NativeReviewNotifications.restoreAfterBoot(context)
        }
    }
}
