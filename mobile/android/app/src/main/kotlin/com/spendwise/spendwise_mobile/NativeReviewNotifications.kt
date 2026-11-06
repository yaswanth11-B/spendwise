package com.spendwise.spendwise_mobile

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

object NativeReviewNotifications {
    const val ACTION_CONFIRM = "com.spendwise.mobile.CONFIRM"
    const val ACTION_REJECT = "com.spendwise.mobile.REJECT"
    const val ACTION_REVIEW_LATER = "com.spendwise.mobile.REVIEW_LATER"
    const val ACTION_REMINDER = "com.spendwise.mobile.REMINDER"
    const val ACTION_BOOT = "android.intent.action.BOOT_COMPLETED"
    private const val CHANNEL_ID = "transaction_review"
    private const val GROUP_KEY = "com.spendwise.mobile.PENDING_REVIEWS"
    private const val SUMMARY_ID = 773299
    private const val FIRST_REMINDER_DELAY_MILLIS = 10 * 60 * 1000L
    private const val DEFAULT_REMINDER_INTERVAL_MINUTES = 24 * 60

    fun showCandidate(context: Context, candidate: NativeTransactionCandidate): Boolean {
        if (candidate.confidence == NativeTransactionCandidate.CONFIDENCE_HIGH) return false
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!canPost(context, manager)) return false
        ensureChannel(manager)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(CHANNEL_ID)?.importance ==
            NotificationManager.IMPORTANCE_NONE
        ) {
            return false
        }
        manager.notify(
            notificationId(candidate.candidateId),
            buildCandidateNotification(context, candidate),
        )
        showSummary(context, manager)
        if (remindersEnabled(context)) scheduleReminder(context, candidate, FIRST_REMINDER_DELAY_MILLIS)
        return true
    }

    fun refreshSummary(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        ensureChannel(manager)
        showSummary(context, manager)
    }

    fun cancelCandidate(context: Context, candidateId: String) {
        cancelReminder(context, candidateId)
        context.getSystemService(NotificationManager::class.java)
            .cancel(notificationId(candidateId))
        refreshSummary(context)
    }

    fun showPendingNotifications(context: Context, ownerHash: String) {
        NativeCandidateStore(context).all(ownerHash)
            .filter {
                it.action == null &&
                    it.confidence != NativeTransactionCandidate.CONFIDENCE_HIGH &&
                    it.state != NativeTransactionCandidate.STATE_ACTION_SYNCED
            }
            .forEach { candidate -> showCandidate(context, candidate) }
    }

    fun showReminder(context: Context, candidateId: String) {
        val ownerHash = NativeCaptureOwner.currentHash(context) ?: return
        val store = NativeCandidateStore(context)
        val candidate = store.get(candidateId, ownerHash) ?: return
        if ((candidate.action != null &&
                !(NativeCaptureOwner.isLocalOnly(context) &&
                    candidate.action == "review_later")) ||
            candidate.state == NativeTransactionCandidate.STATE_ACTION_SYNCED ||
            candidate.state == NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC ||
            candidate.state == NativeTransactionCandidate.STATE_AUTO_CONFIRMED_LOCAL
        ) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!canPost(context, manager)) return
        ensureChannel(manager)
        val updated = store.update(candidateId, ownerHash) {
            it.copy(reminderCount = it.reminderCount + 1)
        } ?: return
        manager.notify(notificationId(candidateId), buildCandidateNotification(context, updated))
        showSummary(context, manager)
        if (remindersEnabled(context) && updated.reminderCount < NativeCandidateStore.MAX_REMINDERS) {
            scheduleReminder(context, updated, subsequentReminderDelay(context))
        }
    }

    fun cancelReminder(context: Context, candidateId: String) {
        val intent = Intent(context, SpendWiseAlarmReceiver::class.java)
            .setAction(ACTION_REMINDER)
            .putExtra("candidateId", candidateId)
        val pending = PendingIntent.getBroadcast(
            context,
            notificationId(candidateId),
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )
        pending?.let { context.getSystemService(AlarmManager::class.java).cancel(it) }
        context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .edit()
            .remove(reminderKey(candidateId))
            .apply()
    }

    fun isReminderScheduled(context: Context, candidateId: String): Boolean {
        return context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .getBoolean(reminderKey(candidateId), false)
    }

    fun restoreAfterBoot(context: Context) {
        val ownerHash = NativeCaptureOwner.currentHash(context) ?: return
        restoreForOwner(context, ownerHash)
    }

    fun restoreForOwner(context: Context, ownerHash: String) {
        val store = NativeCandidateStore(context)
        store.pendingReminders(ownerHash).forEach { candidate ->
            if (candidate.action != "review_later") {
                showCandidate(context, candidate)
            }
            val delay = if (candidate.reminderCount == 0) {
                FIRST_REMINDER_DELAY_MILLIS
            } else {
                subsequentReminderDelay(context)
            }
            if (remindersEnabled(context)) scheduleReminder(context, candidate, delay)
        }
    }

    fun cancelOwnerNotifications(context: Context, ownerHash: String) {
        val manager = context.getSystemService(NotificationManager::class.java)
        NativeCandidateStore(context).all(ownerHash).forEach { candidate ->
            cancelReminder(context, candidate.candidateId)
            manager.cancel(notificationId(candidate.candidateId))
        }
        manager.cancel(SUMMARY_ID)
        NativeCaptureOwner.currentHash(context)?.let { refreshSummary(context) }
    }

    fun updatePreferences(
        context: Context,
        remindersEnabled: Boolean,
        quietStart: Int,
        quietEnd: Int,
        reminderIntervalMinutes: Int,
    ) {
        require(quietStart in 0 until 1440 && quietEnd in 0 until 1440)
        require(reminderIntervalMinutes in setOf(24 * 60, 3 * 24 * 60, 7 * 24 * 60))
        context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .edit()
            .putBoolean("remindersEnabled", remindersEnabled)
            .putInt("quietStart", quietStart)
            .putInt("quietEnd", quietEnd)
            .putInt("reminderIntervalMinutes", reminderIntervalMinutes)
            .apply()
        if (!remindersEnabled) {
            NativeCaptureOwner.currentHash(context)?.let { ownerHash ->
                NativeCandidateStore(context).all(ownerHash)
                    .forEach { cancelReminder(context, it.candidateId) }
            }
        } else {
            NativeCaptureOwner.currentHash(context)?.let { ownerHash ->
                NativeCandidateStore(context).pendingReminders(ownerHash).forEach { candidate ->
                    val delay = if (candidate.reminderCount == 0) {
                        FIRST_REMINDER_DELAY_MILLIS
                    } else {
                        subsequentReminderDelay(context)
                    }
                    scheduleReminder(context, candidate, delay)
                }
            }
        }
    }

    fun scheduleNextReminder(context: Context, candidate: NativeTransactionCandidate) {
        scheduleReminder(context, candidate, subsequentReminderDelay(context))
    }

    fun buildCandidateNotification(
        context: Context,
        candidate: NativeTransactionCandidate,
    ): Notification {
        val direction = when (candidate.type) {
            "INCOME" -> "Received"
            "EXPENSE" -> "Paid"
            else -> "Possible transaction"
        }
        val amount = candidate.amount?.let { "₹${"%.2f".format(it)}" }
        val merchant = candidate.merchant ?: "Merchant unclear"
        val summary = listOfNotNull(direction.takeIf { amount != null }, amount, merchant)
            .joinToString(" · ")
            .ifBlank { "Transaction needs review" }
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle(summary)
            .setContentText(
                if (candidate.possibleDuplicate) {
                    "Possible repeat alert from ${providerLabel(candidate.sourcePackage)}. Compare before confirming."
                } else if (candidate.confidence == NativeTransactionCandidate.CONFIDENCE_LOW) {
                    "Transaction details are incomplete. Review before recording."
                } else {
                    "Possible payment from ${providerLabel(candidate.sourcePackage)}. Review required."
                },
            )
            .setStyle(
                Notification.BigTextStyle().bigText(
                    "$summary. ${candidate.confidenceReason.replace('_', ' ')}. " +
                        if (candidate.possibleDuplicate) {
                            "This may repeat a prior alert. Compare it in SpendWise; it is not confirmed."
                        } else if (candidate.confidence == NativeTransactionCandidate.CONFIDENCE_LOW) {
                            "Some details could not be parsed. It is not confirmed."
                        } else {
                            "This is an unconfirmed candidate; check it in SpendWise."
                        },
                ),
            )
            .setAutoCancel(false)
            .setOngoing(false)
            .setGroup(GROUP_KEY)
            .setContentIntent(openAppIntent(context))
        if (candidate.confidence != NativeTransactionCandidate.CONFIDENCE_LOW) {
            builder.addAction(action(context, candidate, ACTION_CONFIRM, "Confirm"))
        }
        builder
            .addAction(action(context, candidate, ACTION_REJECT, "Reject"))
            .addAction(action(context, candidate, ACTION_REVIEW_LATER, "Review later"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            builder.setVisibility(Notification.VISIBILITY_PRIVATE)
        }
        return builder.build()
    }

    private fun action(
        context: Context,
        candidate: NativeTransactionCandidate,
        action: String,
        title: String,
    ): Notification.Action {
        val intent = Intent(context, SpendWiseReviewActionReceiver::class.java)
            .setAction(action)
            .putExtra("candidateId", candidate.candidateId)
        val pending = PendingIntent.getBroadcast(
            context,
            notificationId(candidate.candidateId) * 31 + action.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(null, title, pending).build()
    }

    private fun openAppIntent(context: Context): PendingIntent? {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        return PendingIntent.getActivity(
            context,
            SUMMARY_ID,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun showSummary(context: Context, manager: NotificationManager) {
        val ownerHash = NativeCaptureOwner.currentHash(context)
        val pending = ownerHash?.let { NativeCandidateStore(context).all(it) }.orEmpty()
            .count {
                it.confidence != NativeTransactionCandidate.CONFIDENCE_HIGH &&
                    it.state != NativeTransactionCandidate.STATE_ACTION_SYNCED &&
                    (it.action == null || it.action == "review_later")
            }
        if (pending == 0 || !canPost(context, manager)) {
            manager.cancel(SUMMARY_ID)
            return
        }
        manager.notify(
            SUMMARY_ID,
            Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle("$pending SpendWise item${if (pending == 1) "" else "s"} to review")
                .setContentText(
                    if (NativeCaptureOwner.isLocalOnly(context)) {
                        "Local items stay on this device."
                    } else {
                        "Open SpendWise to review pending payment alerts."
                    },
                )
                .setGroup(GROUP_KEY)
                .setGroupSummary(true)
                .setContentIntent(openAppIntent(context))
                .setAutoCancel(false)
                .build(),
        )
    }

    fun scheduleReminder(
        context: Context,
        candidate: NativeTransactionCandidate,
        delayMillis: Long,
    ) {
        if (!remindersEnabled(context) || candidate.reminderCount >= NativeCandidateStore.MAX_REMINDERS) return
        val alarm = context.getSystemService(AlarmManager::class.java)
        val triggerAt = nextQuietHourSafeTime(context, System.currentTimeMillis() + delayMillis)
        val intent = Intent(context, SpendWiseAlarmReceiver::class.java)
            .setAction(ACTION_REMINDER)
            .putExtra("candidateId", candidate.candidateId)
        val operation = PendingIntent.getBroadcast(
            context,
            notificationId(candidate.candidateId),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, operation)
        context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .edit()
            .putBoolean(reminderKey(candidate.candidateId), true)
            .apply()
    }

    private fun nextQuietHourSafeTime(context: Context, proposed: Long): Long {
        val prefs = context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
        val start = prefs.getInt("quietStart", 22 * 60)
        val end = prefs.getInt("quietEnd", 7 * 60)
        return QuietHours.deferUntilEnd(proposed, start, end)
    }

    private fun remindersEnabled(context: Context): Boolean =
        context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .getBoolean("remindersEnabled", true)

    private fun subsequentReminderDelay(context: Context): Long =
        context.getSharedPreferences("native_review_preferences", Context.MODE_PRIVATE)
            .getInt("reminderIntervalMinutes", DEFAULT_REMINDER_INTERVAL_MINUTES)
            .toLong() * 60 * 1000

    private fun canPost(context: Context, manager: NotificationManager): Boolean =
        manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 33 ||
                context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
                android.content.pm.PackageManager.PERMISSION_GRANTED)

    private fun ensureChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Transaction review",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = "Unconfirmed payment candidates and review reminders"
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                },
            )
        }
    }

    private fun notificationId(candidateId: String): Int = candidateId.hashCode()

    private fun reminderKey(candidateId: String): String =
        "scheduledReminder:${NativeTransactionCandidate.sha256(candidateId)}"

    private fun providerLabel(packageName: String): String = when (packageName) {
        "com.google.android.apps.nbu.paisa.user" -> "Google Pay"
        "com.phonepe.app" -> "PhonePe"
        "net.one97.paytm" -> "Paytm"
        "in.org.npci.upiapp" -> "BHIM"
        else -> "a payment app"
    }
}
