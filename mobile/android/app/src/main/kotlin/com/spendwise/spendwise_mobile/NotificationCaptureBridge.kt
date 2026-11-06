package com.spendwise.spendwise_mobile

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

object NotificationCaptureBridge {
    const val METHOD_CHANNEL = "com.spendwise.mobile/notification_capture"
    const val EVENT_CHANNEL = "com.spendwise.mobile/notification_events"
    private const val NOTIFICATION_PERMISSION_REQUEST = 48320

    @Volatile
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    fun setEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    fun emit(candidate: NativeTransactionCandidate) {
        eventSink?.success(candidate.toPlatformEvent())
    }

    fun onNotificationPermissionResult(granted: Boolean) {
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
    }

    fun handleMethodCall(
        activity: Activity,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val context = activity.applicationContext
        when (call.method) {
            "isEnabled" -> result.success(isEnabled(context))
            "openSettings" -> {
                activity.startActivity(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS),
                )
                result.success(null)
            }
            "requestNotificationPermission" -> requestNotificationPermission(activity, result)
            "showPendingNotifications" -> {
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (ownerHash == null) {
                    result.error("missing_capture_owner", "Sign in before showing captured alerts.", null)
                } else {
                    NativeReviewNotifications.showPendingNotifications(context, ownerHash)
                    result.success(null)
                }
            }
            "setCaptureOwner" -> {
                val email = call.argument<String>("email")
                if (email.isNullOrBlank()) {
                    result.error("invalid_capture_owner", "Signed-in account is required.", null)
                } else {
                    result.success(NativeCaptureOwner.set(context, email))
                }
            }
            "setDebugLocalOwner" -> {
                if (!isDebuggable()) {
                    result.error(
                        "debug_only",
                        "The local test account is available only in debug builds.",
                        null,
                    )
                } else {
                    result.success(NativeCaptureOwner.setDebugLocalOwner(context))
                }
            }
            "setLocalGuestOwner" -> {
                result.success(NativeCaptureOwner.setLocalGuestOwner(context))
            }
            "clearCaptureOwner" -> {
                NativeCaptureOwner.clear(context)
                result.success(null)
            }
            "fetchLocalCandidates" -> {
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (!NativeCaptureOwner.isLocalOnly(context) || ownerHash == null) {
                    result.error("not_local_account", "A local account is not active.", null)
                } else {
                    result.success(
                        NativeCandidateStore(context).all(ownerHash)
                            .map { it.toPlatformEvent() },
                    )
                }
            }
            "fetchLocalFinanceRecords" -> {
                val recordKind = call.argument<String>("recordKind")
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (!NativeCaptureOwner.isLocalOnly(context) || ownerHash == null) {
                    result.error("not_local_account", "A local account is not active.", null)
                } else if (recordKind !in NativeCandidateStore.LOCAL_FINANCE_RECORD_KINDS) {
                    result.error("invalid_record_kind", "Local record type is invalid.", null)
                } else {
                    val store = NativeCandidateStore(context)
                    result.success(store.localFinanceRecords(ownerHash, recordKind!!))
                    store.close()
                }
            }
            "saveLocalFinanceRecord" -> {
                val recordKind = call.argument<String>("recordKind")
                val recordId = call.argument<String>("recordId")
                val payload = call.argument<String>("payload")
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (!NativeCaptureOwner.isLocalOnly(context) || ownerHash == null) {
                    result.error("not_local_account", "A local account is not active.", null)
                } else if (recordKind !in NativeCandidateStore.LOCAL_FINANCE_RECORD_KINDS ||
                    recordId.isNullOrBlank() ||
                    payload.isNullOrBlank()
                ) {
                    result.error("invalid_local_record", "Local record is invalid.", null)
                } else {
                    val store = NativeCandidateStore(context)
                    store.saveLocalFinanceRecord(ownerHash, recordKind!!, recordId!!, payload!!)
                    store.close()
                    result.success(null)
                }
            }
            "deleteLocalFinanceRecord" -> {
                val recordKind = call.argument<String>("recordKind")
                val recordId = call.argument<String>("recordId")
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (!NativeCaptureOwner.isLocalOnly(context) || ownerHash == null) {
                    result.error("not_local_account", "A local account is not active.", null)
                } else if (recordKind !in NativeCandidateStore.LOCAL_FINANCE_RECORD_KINDS ||
                    recordId.isNullOrBlank()
                ) {
                    result.error("invalid_local_record", "Local record is invalid.", null)
                } else {
                    val store = NativeCandidateStore(context)
                    val deleted = store.deleteLocalFinanceRecord(ownerHash, recordKind!!, recordId!!)
                    store.close()
                    result.success(deleted)
                }
            }
            "saveLocalReviewAction" -> {
                val candidateId = call.argument<String>("candidateId")
                val action = call.argument<String>("action")
                if (!NativeCaptureOwner.isLocalOnly(context)) {
                    result.error("not_local_account", "A local account is not active.", null)
                } else if (candidateId.isNullOrBlank() ||
                    action == null ||
                    action !in setOf("confirm", "reject", "review_later")
                ) {
                    result.error("invalid_local_action", "Candidate action is invalid.", null)
                } else {
                    val updated = NativeLocalReviewActions.record(context, candidateId, action)
                    if (updated == null) {
                        result.error("candidate_not_found", "The local candidate was not found.", null)
                    } else {
                        result.success(updated.toPlatformEvent())
                    }
                }
            }
            "fetchPendingCandidates" -> {
                val ownerHash = NativeCaptureOwner.currentHash(context)
                result.success(
                    ownerHash?.let { NativeCandidateStore(context).pendingSync(it) }
                        ?.map { it.toPlatformEvent() }
                        ?: emptyList<Map<String, Any?>>(),
                )
            }
            "fetchCandidate" -> {
                val candidateId = call.argument<String>("candidateId")
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (candidateId == null) {
                    result.error("invalid_candidate_id", "Candidate ID is required.", null)
                } else {
                    result.success(
                        ownerHash?.let {
                            NativeCandidateStore(context).get(candidateId, it)
                        }?.toPlatformEvent(),
                    )
                }
            }
            "markCandidateQueued" -> updateCandidate(context, call, result) { current ->
                if (current.state == NativeTransactionCandidate.STATE_PENDING) {
                    current.copy(state = NativeTransactionCandidate.STATE_SYNC_QUEUED)
                } else current
            }
            "archiveResolvedCandidate" -> {
                val candidateId = call.argument<String>("candidateId")
                if (candidateId == null) {
                    result.error("invalid_candidate_id", "Candidate ID is required.", null)
                } else {
                    val ownerHash = NativeCaptureOwner.currentHash(context)
                    val archived = ownerHash?.let {
                        NativeCandidateStore(context).archiveResolved(candidateId, it)
                    } ?: false
                    if (archived) {
                        NativeReviewNotifications.cancelReminder(context, candidateId)
                    }
                    result.success(archived)
                }
            }
            "markCandidateSynced" -> {
                val transactionId = call.argument<String>("transactionId")
                val reviewStatus = call.argument<String>("reviewStatus")
                if (NativeCaptureOwner.isLocalOnly(context)) {
                    result.error(
                        "local_only",
                        "Local test candidates cannot be marked server-synchronized.",
                        null,
                    )
                } else if (transactionId.isNullOrBlank() ||
                    reviewStatus !in setOf("NEEDS_REVIEW", "CONFIRMED", "REJECTED")
                ) {
                    result.error("invalid_sync_status", "Server acknowledgement is invalid.", null)
                } else {
                    val candidateId = call.argument<String>("candidateId")
                    val ownerHash = NativeCaptureOwner.currentHash(context)
                    val updated = if (candidateId == null || ownerHash == null) {
                        null
                    } else {
                        NativeCandidateStore(context).update(
                            candidateId,
                            ownerHash,
                        ) { current ->
                        val serverFoundDuplicate =
                            reviewStatus == "NEEDS_REVIEW" &&
                                current.confidence == NativeTransactionCandidate.CONFIDENCE_HIGH
                        current.copy(
                            state = when {
                                current.action != null ->
                                    NativeTransactionCandidate.STATE_ACTION_QUEUED
                                reviewStatus == "CONFIRMED" || reviewStatus == "REJECTED" ->
                                    NativeTransactionCandidate.STATE_ACTION_SYNCED
                                else -> NativeTransactionCandidate.STATE_NEEDS_REVIEW
                            },
                            confidence = if (serverFoundDuplicate) {
                                NativeTransactionCandidate.CONFIDENCE_MEDIUM
                            } else current.confidence,
                            confidenceReason = if (serverFoundDuplicate) {
                                TransactionConfidenceEngine.REASON_DUPLICATE
                            } else current.confidenceReason,
                            possibleDuplicate = current.possibleDuplicate || serverFoundDuplicate,
                            serverTransactionId = transactionId,
                        )
                    }
                    }
                    if (updated?.state == NativeTransactionCandidate.STATE_ACTION_SYNCED &&
                        updated.action == null
                    ) {
                        NativeReviewNotifications.cancelReminder(context, updated.candidateId)
                        context.getSystemService(android.app.NotificationManager::class.java)
                            .cancel(updated.candidateId.hashCode())
                        NativeReviewNotifications.refreshSummary(context)
                    } else if (updated?.state == NativeTransactionCandidate.STATE_NEEDS_REVIEW &&
                        updated.action == null
                    ) {
                        NativeReviewNotifications.showCandidate(context, updated)
                    }
                    result.success(updated != null)
                }
            }
            "fetchPendingActions" -> {
                val ownerHash = NativeCaptureOwner.currentHash(context)
                result.success(
                    ownerHash?.takeUnless { NativeCaptureOwner.isLocalOnly(context) }
                        ?.let { NativeCandidateStore(context).all(it) }
                        ?.filter {
                            it.state == NativeTransactionCandidate.STATE_ACTION_QUEUED &&
                                it.serverTransactionId != null
                        }
                        ?.map { it.toPlatformEvent() + ("action" to it.action) }
                        ?: emptyList<Map<String, Any?>>(),
                )
            }
            "markTransactionActionSynced" -> {
                val transactionId = call.argument<String>("transactionId")
                val reviewStatus = call.argument<String>("reviewStatus")
                val ownerHash = NativeCaptureOwner.currentHash(context)
                if (NativeCaptureOwner.isLocalOnly(context)) {
                    result.error(
                        "local_only",
                        "Local test actions cannot be marked server-synchronized.",
                        null,
                    )
                } else if (transactionId.isNullOrBlank() ||
                    ownerHash == null ||
                    reviewStatus !in setOf("NEEDS_REVIEW", "CONFIRMED", "REJECTED")
                ) {
                    result.error(
                        "invalid_review_acknowledgement",
                        "A matching server review acknowledgement is required.",
                        null,
                    )
                } else {
                    val store = NativeCandidateStore(context)
                    val candidates = store.all(ownerHash).filter {
                        it.serverTransactionId == transactionId &&
                            it.state == NativeTransactionCandidate.STATE_ACTION_QUEUED &&
                            when (it.action) {
                                "confirm" -> reviewStatus == "CONFIRMED"
                                "reject" -> reviewStatus == "REJECTED"
                                "review_later" -> reviewStatus == "NEEDS_REVIEW"
                                else -> false
                            }
                    }
                    candidates.forEach { candidate ->
                        val updated = store.update(candidate.candidateId, ownerHash) { current ->
                            if (current.action == "review_later" &&
                                reviewStatus != "CONFIRMED"
                            ) {
                                current.copy(
                                    state = NativeTransactionCandidate.STATE_NEEDS_REVIEW,
                                    action = null,
                                )
                            } else {
                                current.copy(state = NativeTransactionCandidate.STATE_ACTION_SYNCED)
                            }
                        }
                        if (updated != null) {
                            NativeReviewNotifications.cancelCandidate(context, candidate.candidateId)
                            if (candidate.action == "review_later") {
                                NativeReviewNotifications.scheduleNextReminder(context, updated)
                            }
                        }
                    }
                    NativeReviewNotifications.refreshSummary(context)
                    result.success(candidates.isNotEmpty())
                }
            }
            "setReminderPreferences" -> {
                val enabled = call.argument<Boolean>("remindersEnabled")
                val start = call.argument<Int>("quietHoursStartMinute")
                val end = call.argument<Int>("quietHoursEndMinute")
                val interval = call.argument<Int>("reminderIntervalMinutes")
                if (enabled == null || start == null || end == null || interval == null) {
                    result.error("invalid_preferences", "Reminder settings are incomplete.", null)
                } else {
                    NativeReviewNotifications.updatePreferences(context, enabled, start, end, interval)
                    result.success(null)
                }
            }
            "getNotificationAccessSettings" -> result.success(isEnabled(context))
            else -> result.notImplemented()
        }
    }

    private fun updateCandidate(
        context: Context,
        call: MethodCall,
        result: MethodChannel.Result,
        transform: (NativeTransactionCandidate) -> NativeTransactionCandidate,
    ) {
        val candidateId = call.argument<String>("candidateId")
        if (candidateId.isNullOrBlank()) {
            result.error("invalid_candidate_id", "Candidate ID is required.", null)
            return
        }
        val ownerHash = NativeCaptureOwner.currentHash(context)
        if (ownerHash == null) {
            result.error("missing_capture_owner", "Sign in before managing captured alerts.", null)
            return
        }
        val candidate = NativeCandidateStore(context).update(candidateId, ownerHash, transform)
        result.success(candidate != null)
    }

    private fun requestNotificationPermission(
        activity: Activity,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < 33 ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }

        if (pendingPermissionResult != null) {
            result.error("permission_request_in_progress", "A notification permission request is active.", null)
            return
        }
        pendingPermissionResult = result
        activity.requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST,
        )
    }

    private fun isDebuggable(): Boolean =
        BuildConfig.DEBUG

    fun handlesPermissionRequest(requestCode: Int): Boolean =
        requestCode == NOTIFICATION_PERMISSION_REQUEST

    private fun isEnabled(context: Context): Boolean {
        val enabledListeners = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        val component = ComponentName(context, SpendWiseNotificationListener::class.java)
        return enabledListeners.split(':').any { ComponentName.unflattenFromString(it) == component }
    }
}
