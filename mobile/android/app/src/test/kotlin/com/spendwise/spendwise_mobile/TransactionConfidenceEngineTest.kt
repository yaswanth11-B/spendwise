package com.spendwise.spendwise_mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class TransactionConfidenceEngineTest {
    private val engine = TransactionConfidenceEngine()

    @Test
    fun highConfidenceAutoConfirmsOnlyAfterCompleteUniqueEvidence() {
        val result = engine.assess(
            candidate(
                sourceTransactionAt = "2026-11-05T10:00:00Z",
                referenceId = "UPI123456",
            ),
            possibleDuplicate = false,
            localOnly = false,
        )

        assertEquals("HIGH", result.confidence)
        assertEquals(TransactionConfidenceEngine.REASON_COMPLETE_UNIQUE, result.reason)
        assertEquals(
            NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC,
            result.state,
        )
    }

    @Test
    fun mediumConfidenceRequiresReviewWhenEvidenceIsIncompleteOrConflicting() {
        val missingReference = engine.assess(
            candidate(sourceTransactionAt = "2026-11-05T10:00:00Z"),
            possibleDuplicate = false,
            localOnly = false,
        )
        val duplicate = engine.assess(
            candidate(
                sourceTransactionAt = "2026-11-05T10:00:00Z",
                referenceId = "UPI123456",
            ),
            possibleDuplicate = true,
            localOnly = false,
        )

        assertEquals("MEDIUM", missingReference.confidence)
        assertEquals(NativeTransactionCandidate.STATE_NEEDS_REVIEW, missingReference.state)
        assertEquals("MEDIUM", duplicate.confidence)
        assertEquals(TransactionConfidenceEngine.REASON_DUPLICATE, duplicate.reason)
        assertEquals(NativeTransactionCandidate.STATE_NEEDS_REVIEW, duplicate.state)
    }

    @Test
    fun lowConfidenceIncompleteCandidateCannotBeConfirmed() {
        val result = engine.assess(
            candidate(amount = null, type = null, confidence = "LOW"),
            possibleDuplicate = false,
            localOnly = false,
        )

        assertEquals("LOW", result.confidence)
        assertEquals(NativeTransactionCandidate.STATE_NEEDS_REVIEW, result.state)
        assertEquals(TransactionConfidenceEngine.REASON_INCOMPLETE, result.reason)
    }

    @Test
    fun debugLocalHighConfidenceNeverClaimsServerConfirmation() {
        val result = engine.assess(
            candidate(
                sourceTransactionAt = "2026-11-05T10:00:00Z",
                referenceId = "UPI123456",
            ),
            possibleDuplicate = false,
            localOnly = true,
        )

        assertEquals(NativeTransactionCandidate.STATE_AUTO_CONFIRMED_LOCAL, result.state)
    }

    @Test
    fun automaticConfirmationCanBeDisabledByConfiguration() {
        val configuredEngine = TransactionConfidenceEngine(
            TransactionConfidenceConfig(automaticConfirmationEnabled = false),
        )
        val result = configuredEngine.assess(
            candidate(
                sourceTransactionAt = "2026-11-05T10:00:00Z",
                referenceId = "UPI123456",
            ),
            possibleDuplicate = false,
            localOnly = false,
        )

        assertEquals("MEDIUM", result.confidence)
        assertEquals(
            TransactionConfidenceEngine.REASON_AUTOCONFIRM_DISABLED,
            result.reason,
        )
        assertEquals(NativeTransactionCandidate.STATE_NEEDS_REVIEW, result.state)
    }

    @Test
    fun refundsAndReversalsAlwaysRemainPendingForAccountingReview() {
        listOf(
            NativeTransactionCandidate.CLASSIFICATION_REFUND,
            NativeTransactionCandidate.CLASSIFICATION_REVERSAL,
        ).forEach { classification ->
            val result = engine.assess(
                candidate(
                    sourceTransactionAt = "2026-11-05T10:00:00Z",
                    referenceId = "UPI123456",
                    classification = classification,
                ),
                possibleDuplicate = false,
                localOnly = false,
            )

            assertEquals("MEDIUM", result.confidence)
            assertEquals(
                TransactionConfidenceEngine.REASON_CLASSIFICATION_REQUIRES_REVIEW,
                result.reason,
            )
            assertEquals(NativeTransactionCandidate.STATE_NEEDS_REVIEW, result.state)
        }
    }

    private fun candidate(
        sourceTransactionAt: String? = null,
        referenceId: String? = null,
        amount: Double? = 125.0,
        type: String? = "EXPENSE",
        confidence: String = "MEDIUM",
        classification: String = NativeTransactionCandidate.CLASSIFICATION_PAYMENT,
    ) = NativeTransactionCandidate(
        candidateId = "native:test",
        sourceEventId = "notification:test",
        sourcePackage = "com.phonepe.app",
        merchant = "Coffee House",
        amount = amount,
        currency = "INR",
        type = type,
        sourceTransactionAt = sourceTransactionAt,
        detectedAt = "2026-11-05T10:01:00Z",
        referenceId = referenceId,
        confidence = confidence,
        classification = classification,
    )
}
