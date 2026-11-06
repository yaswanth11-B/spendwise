package com.spendwise.spendwise_mobile

import android.content.Intent
import android.app.NotificationManager
import android.os.Build
import android.Manifest
import android.content.pm.PackageManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class NativeCandidateStoreTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var ownerHash: String
    private lateinit var store: NativeCandidateStore

    @Before
    fun setUp() {
        ownerHash = NativeCaptureOwner.set(context, "native-test@example.com")
        store = NativeCandidateStore(context)
    }

    @After
    fun tearDown() {
        store.all(ownerHash).forEach { candidate ->
            store.update(candidate.candidateId, ownerHash) {
                it.copy(state = NativeTransactionCandidate.STATE_ACTION_SYNCED)
            }
            store.archiveResolved(candidate.candidateId, ownerHash)
        }
        store.close()
        NativeCaptureOwner.clear(context)
    }

    @Test
    fun candidateSurvivesStoreRecreationAndOwnerIsolation() {
        val candidate = sampleCandidate("native:one")
        val inserted = store.insertIfNew(candidate, ownerHash)
        assertTrue(inserted.inserted)
        store.close()

        val reopened = NativeCandidateStore(context)
        try {
            assertEquals(candidate.candidateId, reopened.get(candidate.candidateId, ownerHash)?.candidateId)
            assertNull(reopened.get(candidate.candidateId, NativeTransactionCandidate.sha256("other@example.com")))
        } finally {
            reopened.close()
            store = NativeCandidateStore(context)
        }
    }

    @Test
    fun repeatedEventsAreIdempotentAndFingerprintMatchesRemainWarnings() {
        val first = sampleCandidate("native:two")
        assertTrue(store.insertIfNew(first, ownerHash).inserted)
        assertFalse(store.insertIfNew(first, ownerHash).inserted)

        val repeatedPayment = first.copy(
            candidateId = "native:three",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("new event")}",
        )
        val possibleDuplicate = store.insertIfNew(repeatedPayment, ownerHash)
        assertTrue(possibleDuplicate.inserted)
        assertTrue(possibleDuplicate.candidate.possibleDuplicate)
    }

    @Test
    fun appAndSmsEventsWithTheSameReferenceAreRetainedButRequireReview() {
        val appEvent = sampleCandidate("native:cross-source-app")
            .copy(sourceTransactionAt = "2026-11-05T10:12:30Z")
        val smsEvent = appEvent.copy(
            candidateId = "native:cross-source-sms",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("sms-event")}",
            sourcePackage = "com.google.android.apps.messaging",
            isBankSms = true,
            sourceTransactionAt = null,
            detectedAt = "2026-11-05T11:00:00Z",
        )

        assertTrue(store.insertIfNew(appEvent, ownerHash).inserted)
        val repeatedAcrossSources = store.insertIfNew(smsEvent, ownerHash)

        assertTrue(repeatedAcrossSources.inserted)
        assertTrue(repeatedAcrossSources.candidate.possibleDuplicate)
        assertEquals("MEDIUM", repeatedAcrossSources.candidate.confidence)
        assertEquals(
            NativeTransactionCandidate.STATE_NEEDS_REVIEW,
            repeatedAcrossSources.candidate.state,
        )
        assertEquals(2, store.all(ownerHash).size)
    }

    @Test
    fun distinctReferencesPreventCoarseFingerprintFromFlaggingSeparatePayments() {
        val first = sampleCandidate("native:distinct-reference-first")
            .copy(
                sourceTransactionAt = "2026-11-05T10:12:30Z",
                referenceId = "REF000101",
            )
        val second = first.copy(
            candidateId = "native:distinct-reference-second",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("distinct-reference-second")}",
            referenceId = "REF000102",
            sourceTransactionAt = "2026-11-05T10:13:00Z",
        )

        assertTrue(store.insertIfNew(first, ownerHash).inserted)
        val separate = store.insertIfNew(second, ownerHash)

        assertTrue(separate.inserted)
        assertFalse(separate.candidate.possibleDuplicate)
        assertEquals(NativeTransactionCandidate.CONFIDENCE_HIGH, separate.candidate.confidence)
    }

    @Test
    fun matchingAmountMerchantAndNearbyTimeAcrossSourcesRequiresReview() {
        val appEvent = sampleCandidate("native:cross-source-window")
            .copy(
                sourceTransactionAt = "2026-11-05T10:12:30Z",
                referenceId = null,
            )
        val smsEvent = appEvent.copy(
            candidateId = "native:cross-source-window-sms",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("sms-window")}",
            sourcePackage = "com.google.android.apps.messaging",
            isBankSms = true,
            detectedAt = "2026-11-05T10:14:00Z",
        )

        assertTrue(store.insertIfNew(appEvent, ownerHash).inserted)
        val possibleDuplicate = store.insertIfNew(smsEvent, ownerHash)

        assertTrue(possibleDuplicate.inserted)
        assertTrue(possibleDuplicate.candidate.possibleDuplicate)
        assertEquals(
            NativeTransactionCandidate.CONFIDENCE_MEDIUM,
            possibleDuplicate.candidate.confidence,
        )
    }

    @Test
    fun conflictingEvidenceWithTheSameReferenceIsHeldForReview() {
        val first = sampleCandidate("native:reference-conflict")
            .copy(
                sourceTransactionAt = "2026-11-05T10:12:30Z",
                referenceId = "REF000777",
            )
        val conflicting = first.copy(
            candidateId = "native:reference-conflict-two",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("reference-conflict-two")}",
            amount = 450.0,
            merchant = "Different Merchant",
            sourceTransactionAt = "2026-11-05T10:14:30Z",
        )

        assertTrue(store.insertIfNew(first, ownerHash).inserted)
        val possibleDuplicate = store.insertIfNew(conflicting, ownerHash)

        assertTrue(possibleDuplicate.candidate.possibleDuplicate)
        assertEquals(
            NativeTransactionCandidate.CONFIDENCE_MEDIUM,
            possibleDuplicate.candidate.confidence,
        )
    }

    @Test
    fun equalAmountMerchantTransactionsOutsideTheReviewWindowRemainDistinct() {
        val first = sampleCandidate("native:legitimate-first")
            .copy(sourceTransactionAt = "2026-11-05T10:00:00Z", referenceId = "REF000001")
        val second = first.copy(
            candidateId = "native:legitimate-second",
            sourceEventId = "notification:${NativeTransactionCandidate.sha256("second")}",
            sourceTransactionAt = "2026-11-05T10:20:00Z",
            referenceId = "REF000002",
        )

        assertTrue(store.insertIfNew(first, ownerHash).inserted)
        val distinct = store.insertIfNew(second, ownerHash)

        assertTrue(distinct.inserted)
        assertFalse(distinct.candidate.possibleDuplicate)
        assertEquals("HIGH", distinct.candidate.confidence)
        assertEquals(2, store.all(ownerHash).size)
    }

    @Test
    fun highConfidenceCandidatesAreStoredAsAutoConfirmedWithoutApprovalNotification() {
        val candidate = sampleCandidate("native:auto-confirm")
            .copy(
                sourceTransactionAt = "2026-11-05T10:12:30Z",
                referenceId = "REF123456",
            )

        val stored = store.insertIfNew(candidate, ownerHash)

        assertEquals("HIGH", stored.candidate.confidence)
        assertEquals(
            NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC,
            stored.candidate.state,
        )
        assertFalse(NativeReviewNotifications.showCandidate(context, stored.candidate))
    }

    @Test
    fun persistedPayloadIsEncryptedAndContainsNoNotificationBody() {
        val candidate = sampleCandidate("native:encrypted")
        store.insertIfNew(candidate, ownerHash)
        store.close()

        val databaseBytes = context.getDatabasePath("spendwise_candidates.db").readBytes()
        val databaseText = databaseBytes.toString(Charsets.ISO_8859_1)
        assertFalse(databaseText.contains("Coffee House"))
        assertFalse(databaseText.contains("You paid Rs. 125.00 to Coffee House"))

        store = NativeCandidateStore(context)
        assertEquals(candidate.merchant, store.get(candidate.candidateId, ownerHash)?.merchant)
    }

    @Test
    fun confirmAndRejectActionsArePersistedAndRepeatedBroadcastCannotReplaceAction() {
        val candidate = sampleCandidate("native:four")
        store.insertIfNew(candidate, ownerHash)
        val receiver = SpendWiseReviewActionReceiver()
        receiver.onReceive(
            context,
            Intent(NativeReviewNotifications.ACTION_CONFIRM)
                .putExtra("candidateId", candidate.candidateId),
        )
        receiver.onReceive(
            context,
            Intent(NativeReviewNotifications.ACTION_REJECT)
                .putExtra("candidateId", candidate.candidateId),
        )

        val recovered = NativeCandidateStore(context)
        try {
            val stored = recovered.get(candidate.candidateId, ownerHash)
            assertNotNull(stored)
            assertEquals("confirm", stored!!.action)
            assertEquals(
                NativeTransactionCandidate.STATE_ACTION_QUEUED,
                stored.state,
            )
        } finally {
            recovered.close()
        }
    }

    @Test
    fun debugLocalOwnerIsStableAndLocalActionSurvivesOwnerRecoveryWithoutServerAck() {
        val authenticatedOwnerHash = ownerHash
        ownerHash = NativeCaptureOwner.setDebugLocalOwner(context)
        assertTrue(NativeCaptureOwner.isLocalOnly(context))
        assertFalse(ownerHash == authenticatedOwnerHash)
        val candidate = sampleCandidate("native:debug-local-action")
        store.insertIfNew(candidate, ownerHash)

        val saved = NativeLocalReviewActions.record(
            context,
            candidate.candidateId,
            "confirm",
        )
        assertNotNull(saved)
        assertEquals("confirm", saved!!.action)
        assertEquals(NativeTransactionCandidate.STATE_ACTION_QUEUED, saved.state)
        assertNull(saved.serverTransactionId)

        NativeCaptureOwner.clear(context)
        assertFalse(NativeCaptureOwner.isLocalOnly(context))
        val restoredOwnerHash = NativeCaptureOwner.setDebugLocalOwner(context)
        assertEquals(ownerHash, restoredOwnerHash)
        assertTrue(NativeCaptureOwner.isLocalOnly(context))
        val reopened = NativeCandidateStore(context)
        try {
            val recovered = reopened.get(candidate.candidateId, restoredOwnerHash)
            assertEquals("confirm", recovered?.action)
            assertEquals(
                NativeTransactionCandidate.STATE_ACTION_QUEUED,
                recovered?.state,
            )
            assertNull(recovered?.serverTransactionId)
        } finally {
            reopened.close()
        }
    }

    @Test
    fun syntheticBroadcastPersistsAndDeduplicatesOnlyStrictlyParsedCandidates() {
        ownerHash = NativeCaptureOwner.setDebugLocalOwner(context)
        NativeReviewNotifications.updatePreferences(
            context,
            remindersEnabled = false,
            quietStart = 22 * 60,
            quietEnd = 7 * 60,
            reminderIntervalMinutes = 24 * 60,
        )
        val receiver = SpendWiseSyntheticCaptureReceiver()
        val event = Intent(SpendWiseSyntheticCaptureReceiver.ACTION_SYNTHETIC_CAPTURE)
            .putExtra("providerPackage", "com.phonepe.app")
            .putExtra("eventId", "instrumentation-synthetic-001")
            .putExtra("title", "PhonePe")
            .putExtra("body", "You paid Rs. 125.00 to Cafe House")
            .putExtra("detectedAtMillis", 1_798_800_000_000L)

        try {
            val firstResult = receiver.processSyntheticEvent(context, event)
            assertTrue(
                firstResult == SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_POSTED ||
                    firstResult == SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_BLOCKED,
            )
            val candidate = NativeCandidateStore(context).all(ownerHash).single {
                it.sourceEventId == "notification:${
                    NativeTransactionCandidate.sha256("synthetic:instrumentation-synthetic-001")
                }"
            }
            assertEquals("Cafe House", candidate.merchant)
            assertEquals(125.0, candidate.amount!!, 0.0)

            assertEquals(
                SyntheticCaptureOutcome.DEDUPLICATED,
                receiver.processSyntheticEvent(context, event),
            )

            val malformed =
                Intent(SpendWiseSyntheticCaptureReceiver.ACTION_SYNTHETIC_CAPTURE)
                    .putExtra("providerPackage", "com.example.unapproved")
                    .putExtra("eventId", "instrumentation-unsupported-001")
                    .putExtra("title", "Example")
                    .putExtra("body", "You paid Rs. 125.00 to Cafe House")
                    .putExtra("detectedAtMillis", 1_798_800_000_000L)
            assertEquals(
                SyntheticCaptureOutcome.PARSE_REJECTED,
                receiver.processSyntheticEvent(context, malformed),
            )
        } finally {
            val candidateId = "native:${
                NativeTransactionCandidate.sha256(
                    "notification:${
                        NativeTransactionCandidate.sha256("synthetic:instrumentation-synthetic-001")
                    }",
                )
            }"
            NativeReviewNotifications.cancelReminder(context, candidateId)
            context.getSystemService(NotificationManager::class.java)
                .cancel(candidateId.hashCode())
        }
    }

    @Test
    fun supportedSmsNotificationAppSyntheticDebitIsStoredWithoutMessageText() {
        val smsPackage = "com.google.android.apps.messaging"
        assertTrue(isSupportedSmsNotificationApp(smsPackage))

        val event = Intent(SpendWiseSyntheticCaptureReceiver.ACTION_SYNTHETIC_CAPTURE)
            .putExtra("providerPackage", smsPackage)
            .putExtra("eventId", "instrumentation-bank-sms-001")
            .putExtra("title", "Synthetic Bank")
            .putExtra(
                "body",
                "Your A/c XX1234 is debited by Rs. 125.00 at Cafe House. Ref: AB123456",
            )
            .putExtra("detectedAtMillis", 1_798_800_000_000L)
        val receiver = SpendWiseSyntheticCaptureReceiver()

        try {
            val result = receiver.processSyntheticEvent(context, event)
            assertTrue(
                result == SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_POSTED ||
                    result == SyntheticCaptureOutcome.PERSISTED_NOTIFICATION_BLOCKED,
            )
            val candidate = store.all(ownerHash).single {
                it.sourceEventId == "notification:${
                    NativeTransactionCandidate.sha256("synthetic:instrumentation-bank-sms-001")
                }"
            }
            assertEquals("EXPENSE", candidate.type)
            assertEquals("Cafe House", candidate.merchant)
            assertEquals(NativeTransactionCandidate.ALERT_TRANSACTION, candidate.alertKind)
            assertTrue(candidate.isBankSms)
            assertFalse(candidate.toJson().toString().contains("debited"))
        } finally {
            store.all(ownerHash)
                .filter { it.sourceEventId.contains("instrumentation-bank-sms-001") }
                .forEach { NativeReviewNotifications.cancelReminder(context, it.candidateId) }
        }
    }

    @Test
    fun nativeNotificationActionPersistsConfirmWithoutLaunchingFlutterActivity() {
        val canPostNotifications = Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        try {
            val candidate = sampleCandidate("native:notification-action")
            val inserted = store.insertIfNew(candidate, ownerHash)
            NativeReviewNotifications.updatePreferences(
                context,
                remindersEnabled = true,
                quietStart = 0,
                quietEnd = 0,
                reminderIntervalMinutes = 24 * 60,
            )
            NativeReviewNotifications.scheduleReminder(
                context,
                inserted.candidate,
                10 * 60 * 1000L,
            )
            assertTrue(NativeReviewNotifications.isReminderScheduled(context, candidate.candidateId))
            SpendWiseBootReceiver().onReceive(
                context,
                Intent(NativeReviewNotifications.ACTION_BOOT),
            )
            assertTrue(NativeReviewNotifications.isReminderScheduled(context, candidate.candidateId))

            val builtNotification = NativeReviewNotifications.buildCandidateNotification(
                context,
                inserted.candidate,
            )
            assertEquals(3, builtNotification.actions.size)
            val confirmAction = builtNotification.actions.first {
                it.title.toString() == "Confirm"
            }
            if (canPostNotifications) {
                NativeReviewNotifications.showCandidate(context, inserted.candidate)
                val manager = context.getSystemService(NotificationManager::class.java)
                val active = manager.activeNotifications
                    .firstOrNull { it.id == candidate.candidateId.hashCode() }
                assertNotNull(active)
                assertEquals(3, active!!.notification.actions.size)
            }

            confirmAction.actionIntent.send()
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
            var stored: NativeTransactionCandidate? = null
            while (System.nanoTime() < deadline) {
                stored = store.get(candidate.candidateId, ownerHash)
                if (stored?.action == "confirm" &&
                    !NativeReviewNotifications.isReminderScheduled(
                        context,
                        candidate.candidateId,
                    )
                ) break
                Thread.sleep(25)
            }
            assertNotNull(stored)
            assertEquals("confirm", stored!!.action)
            assertEquals(
                NativeTransactionCandidate.STATE_ACTION_QUEUED,
                stored.state,
            )
            assertEquals(
                "com.spendwise.spendwise_mobile",
                confirmAction.actionIntent.creatorPackage,
            )
            assertFalse(
                NativeReviewNotifications.isReminderScheduled(
                    context,
                    candidate.candidateId,
                ),
            )

            val manager = context.getSystemService(NotificationManager::class.java)
            manager.activeNotifications.forEach { manager.cancel(it.id) }
        } finally {
            NativeReviewNotifications.updatePreferences(
                context,
                remindersEnabled = false,
                quietStart = 22 * 60,
                quietEnd = 7 * 60,
                reminderIntervalMinutes = 24 * 60,
            )
        }
    }

    private fun sampleCandidate(id: String) = NativeTransactionCandidate(
        candidateId = id,
        sourceEventId = "notification:${NativeTransactionCandidate.sha256(id)}",
        sourcePackage = "com.phonepe.app",
        merchant = "Coffee House",
        amount = 125.5,
        currency = "INR",
        type = "EXPENSE",
        sourceTransactionAt = null,
        detectedAt = "2026-11-05T10:12:30Z",
        referenceId = "UPI123456",
        confidence = "MEDIUM",
        confidenceReason = TransactionConfidenceEngine.REASON_MISSING_TIME,
    )
}
