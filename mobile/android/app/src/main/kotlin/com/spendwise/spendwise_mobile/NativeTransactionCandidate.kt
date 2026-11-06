package com.spendwise.spendwise_mobile

import org.json.JSONObject
import java.security.MessageDigest

data class NativeTransactionCandidate(
    val candidateId: String,
    val sourceEventId: String,
    val sourcePackage: String,
    val merchant: String?,
    val amount: Double?,
    val currency: String,
    val type: String?,
    val sourceTransactionAt: String?,
    val detectedAt: String,
    val referenceId: String?,
    val confidence: String,
    val state: String = STATE_PENDING,
    val action: String? = null,
    val serverTransactionId: String? = null,
    val reminderCount: Int = 0,
    val possibleDuplicate: Boolean = false,
    val ownerHash: String = "",
    val alertKind: String = ALERT_TRANSACTION,
    val classification: String = CLASSIFICATION_PAYMENT,
    val isBankSms: Boolean = false,
    val confidenceReason: String = "",
    val suggestedCategory: String? = null,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("candidateId", candidateId)
        .put("sourceEventId", sourceEventId)
        .put("sourcePackage", sourcePackage)
        .putNullable("merchant", merchant)
        .putNullable("amount", amount)
        .put("currency", currency)
        .putNullable("type", type)
        .putNullable("sourceTransactionAt", sourceTransactionAt)
        .put("detectedAt", detectedAt)
        .putNullable("referenceId", referenceId)
        .put("confidence", confidence)
        .put("state", state)
        .putNullable("action", action)
        .putNullable("serverTransactionId", serverTransactionId)
        .put("reminderCount", reminderCount)
        .put("possibleDuplicate", possibleDuplicate)
        .put("ownerHash", ownerHash)
        .put("alertKind", alertKind)
        .put("classification", classification)
        .put("isBankSms", isBankSms)
        .put("confidenceReason", confidenceReason)
        .putNullable("suggestedCategory", suggestedCategory)

    fun toApiCandidate(): Map<String, Any?> = buildMap {
        put("candidateId", candidateId)
        put("sourceKind", if (isBankSms) "SMS" else "NOTIFICATION")
        put("sourceEventId", sourceEventId)
        merchant?.let { put("merchant", it) }
        amount?.let { put("amount", it) }
        put("currency", currency)
        type?.let { put("type", it) }
        sourceTransactionAt?.let { put("sourceTransactionAt", it) }
        put("detectedAt", detectedAt)
        put("locationConsent", false)
        put("confidence", confidence)
        put("confidenceReason", confidenceReason)
        referenceId?.let { put("referenceId", it) }
        put("alertKind", alertKind)
        put("classification", classification)
        suggestedCategory?.let { put("suggestedCategory", it) }
    }

    fun toPlatformEvent(): Map<String, Any?> = buildMap {
        put("candidateId", candidateId)
        put("sourceEventId", sourceEventId)
        put("sourcePackage", sourcePackage)
        put("merchant", merchant)
        put("amount", amount)
        put("currency", currency)
        put("type", type)
        sourceTransactionAt?.let { put("sourceTransactionAt", it) }
        put("detectedAt", detectedAt)
        put("referenceId", referenceId ?: "")
        put("confidence", confidence)
        put("state", state)
        put("action", action ?: "")
        put("serverTransactionId", serverTransactionId ?: "")
        put("reminderCount", reminderCount)
        put("possibleDuplicate", possibleDuplicate)
        put("alertKind", alertKind)
        put("classification", classification)
        put("confidenceReason", confidenceReason)
        put("suggestedCategory", suggestedCategory ?: "")
        put("captureSource", if (isBankSms) "BANK_SMS_NOTIFICATION" else "NOTIFICATION")
    }

    companion object {
        const val STATE_PENDING = "PENDING_SYNC"
        const val STATE_SYNC_QUEUED = "SYNC_QUEUED"
        const val STATE_NEEDS_REVIEW = "NEEDS_REVIEW"
        const val STATE_ACTION_QUEUED = "ACTION_QUEUED"
        const val STATE_ACTION_SYNCED = "ACTION_SYNCED"
        const val STATE_AUTO_CONFIRMED_PENDING_SYNC = "AUTO_CONFIRMED_PENDING_SYNC"
        const val STATE_AUTO_CONFIRMED_LOCAL = "AUTO_CONFIRMED_LOCAL"
        const val CONFIDENCE_HIGH = "HIGH"
        const val CONFIDENCE_MEDIUM = "MEDIUM"
        const val CONFIDENCE_LOW = "LOW"
        const val ALERT_TRANSACTION = "TRANSACTION"
        const val ALERT_REFUND = "REFUND"
        const val ALERT_REVERSAL = "REVERSAL"
        const val CLASSIFICATION_PAYMENT = "PAYMENT"
        const val CLASSIFICATION_REFUND = "REFUND"
        const val CLASSIFICATION_REVERSAL = "REVERSAL"

        fun fromJson(json: JSONObject): NativeTransactionCandidate =
            NativeTransactionCandidate(
                candidateId = json.getString("candidateId"),
                sourceEventId = json.getString("sourceEventId"),
                sourcePackage = json.getString("sourcePackage"),
                merchant = json.optNullableString("merchant"),
                amount = if (json.isNull("amount")) null else json.optDouble("amount"),
                currency = json.getString("currency"),
                type = json.optNullableString("type"),
                sourceTransactionAt = json.nullableString("sourceTransactionAt"),
                detectedAt = json.getString("detectedAt"),
                referenceId = json.nullableString("referenceId"),
                confidence = json.getString("confidence"),
                state = json.optString("state", STATE_PENDING),
                action = json.nullableString("action"),
                serverTransactionId = json.nullableString("serverTransactionId"),
                reminderCount = json.optInt("reminderCount", 0),
                possibleDuplicate = json.optBoolean("possibleDuplicate", false),
                ownerHash = json.optString("ownerHash"),
                alertKind = json.optString("alertKind", ALERT_TRANSACTION),
                classification = json.optString(
                    "classification",
                    when (json.optString("alertKind", ALERT_TRANSACTION)) {
                        ALERT_REFUND -> CLASSIFICATION_REFUND
                        ALERT_REVERSAL -> CLASSIFICATION_REVERSAL
                        else -> CLASSIFICATION_PAYMENT
                    },
                ),
                isBankSms = json.optBoolean("isBankSms", false),
                confidenceReason = json.optString(
                    "confidenceReason",
                    TransactionConfidenceEngine.REASON_MISSING_REFERENCE_AND_TIME,
                ).ifBlank { TransactionConfidenceEngine.REASON_MISSING_REFERENCE_AND_TIME },
                suggestedCategory = json.optNullableString("suggestedCategory"),
            )

        fun sha256(value: String): String = MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

        private fun JSONObject.putNullable(key: String, value: String?): JSONObject =
            put(key, value ?: JSONObject.NULL)

        private fun JSONObject.putNullable(key: String, value: Double?): JSONObject =
            put(key, value ?: JSONObject.NULL)

        private fun JSONObject.nullableString(key: String): String? =
            if (isNull(key)) null else optString(key).takeIf(String::isNotEmpty)

        private fun JSONObject.optNullableString(key: String): String? =
            if (!has(key) || isNull(key)) null else optString(key).takeIf(String::isNotEmpty)
    }
}
