package com.spendwise.spendwise_mobile

data class TransactionConfidenceConfig(
    val automaticConfirmationEnabled: Boolean = true,
    val requireReference: Boolean = true,
    val requireTransactionTimestamp: Boolean = true,
)

data class TransactionConfidenceAssessment(
    val confidence: String,
    val reason: String,
    val state: String,
)

class TransactionConfidenceEngine(
    private val config: TransactionConfidenceConfig = TransactionConfidenceConfig(),
) {
    fun assess(
        candidate: NativeTransactionCandidate,
        possibleDuplicate: Boolean,
        localOnly: Boolean,
    ): TransactionConfidenceAssessment {
        if (candidate.amount == null ||
            candidate.type == null ||
            candidate.merchant.isNullOrBlank()
        ) {
            return TransactionConfidenceAssessment(
                NativeTransactionCandidate.CONFIDENCE_LOW,
                candidate.confidenceReason.ifBlank { REASON_INCOMPLETE },
                NativeTransactionCandidate.STATE_NEEDS_REVIEW,
            )
        }
        if (possibleDuplicate) {
            return TransactionConfidenceAssessment(
                NativeTransactionCandidate.CONFIDENCE_MEDIUM,
                REASON_DUPLICATE,
                NativeTransactionCandidate.STATE_NEEDS_REVIEW,
            )
        }
        if (candidate.classification != NativeTransactionCandidate.CLASSIFICATION_PAYMENT) {
            return TransactionConfidenceAssessment(
                NativeTransactionCandidate.CONFIDENCE_MEDIUM,
                REASON_CLASSIFICATION_REQUIRES_REVIEW,
                NativeTransactionCandidate.STATE_NEEDS_REVIEW,
            )
        }
        if (config.automaticConfirmationEnabled &&
            (!config.requireReference || !candidate.referenceId.isNullOrBlank()) &&
            (!config.requireTransactionTimestamp || candidate.sourceTransactionAt != null)
        ) {
            return TransactionConfidenceAssessment(
                NativeTransactionCandidate.CONFIDENCE_HIGH,
                REASON_COMPLETE_UNIQUE,
                if (localOnly) {
                    NativeTransactionCandidate.STATE_AUTO_CONFIRMED_LOCAL
                } else {
                    NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC
                },
            )
        }
        val reason = when {
            config.requireReference && candidate.referenceId.isNullOrBlank() &&
                config.requireTransactionTimestamp && candidate.sourceTransactionAt == null ->
                REASON_MISSING_REFERENCE_AND_TIME
            config.requireReference && candidate.referenceId.isNullOrBlank() ->
                REASON_MISSING_REFERENCE
            config.requireTransactionTimestamp && candidate.sourceTransactionAt == null ->
                REASON_MISSING_TIME
            else -> REASON_AUTOCONFIRM_DISABLED
        }
        return TransactionConfidenceAssessment(
            NativeTransactionCandidate.CONFIDENCE_MEDIUM,
            reason,
            NativeTransactionCandidate.STATE_NEEDS_REVIEW,
        )
    }

    companion object {
        const val DUPLICATE_REVIEW_WINDOW_MILLIS = 5 * 60 * 1000L
        const val REASON_COMPLETE_UNIQUE = "complete_parse_unique_reference"
        const val REASON_DUPLICATE = "possible_duplicate_requires_review"
        const val REASON_INCOMPLETE = "plausible_transaction_incomplete"
        const val REASON_MISSING_REFERENCE = "missing_transaction_reference"
        const val REASON_MISSING_TIME = "missing_transaction_timestamp"
        const val REASON_MISSING_REFERENCE_AND_TIME =
            "missing_transaction_reference_and_timestamp"
        const val REASON_AUTOCONFIRM_DISABLED = "automatic_confirmation_disabled"
        const val REASON_CLASSIFICATION_REQUIRES_REVIEW =
            "refund_or_reversal_requires_accounting_review"
    }
}
