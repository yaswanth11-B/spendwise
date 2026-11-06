package com.spendwise.spendwise_mobile

import java.time.Instant
import java.time.format.DateTimeParseException
import java.text.Normalizer
import java.util.Locale

object ProviderNotificationParser {
    private val sensitiveContent = Regex(
        """\b(?:otp|one[- ]time(?: password| code)?|pin|password|cvv|cvc|passcode|verification code|security code)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val money = Regex(
        """(?:₹|INR|Rs\.?)\s*((?:\d{1,3}(?:,\d{2})*,\d{3}|\d+)(?:\.\d{1,2})?)(?![\d,.])""",
        RegexOption.IGNORE_CASE,
    )
    private val reference = Regex(
        """\b(?:UPI\s*)?(?:UTR|REF(?:ERENCE)?|TXN(?:\s*ID)?)\s*[:#-]?\s*([A-Z0-9-]{6,32})\b""",
        RegexOption.IGNORE_CASE,
    )
    private val isoTime = Regex(
        """\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?(?:Z|[+-]\d{2}:\d{2})\b""",
    )
    private val promotionalContent = Regex(
        """\b(?:offer|apply now|click here|limited time|win(?:ner)?|pre-approved loan|cashback offer|reward points|promo code)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val bankTransactionContext = Regex(
        """\b(?:account|a/c|acct|card|upi|bank|transaction|transfer|payment|purchase|deposit)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val transactionIntent = Regex(
        """\b(?:debited|debit|credited|credit|withdrawn|spent|paid|purchase|payment|deposit|received|refunded|refund|reversed|reversal|transfer|transaction)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val debitMarker = Regex(
        """\b(?:debited|debit|withdrawn|spent|paid|purchase)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val creditMarker = Regex(
        """\b(?:credited|credit|received|deposited)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val paymentDebitMarker = Regex(
        """\b(?:upi|card|account)\b.{0,30}\bpayment\b.{0,30}\b(?:successful|completed|of)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val refundMarker = Regex(
        """\brefund(?:ed)?\b""",
        RegexOption.IGNORE_CASE,
    )
    private val debitReversalMarker = Regex(
        """\b(?:debit(?:ed)?|withdrawal|payment|transaction|transfer)\b.{0,50}\b(?:reversed|reversal)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val creditReversalMarker = Regex(
        """\b(?:credit(?:ed)?|deposit)\b.{0,50}\b(?:reversed|reversal)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val bankMerchant = Regex(
        """\b(?:at|to|towards|from|by|via)\s+(?<merchant>[A-Za-z][A-Za-z0-9 &.'-]{1,70}?)(?=\s+(?:on|ref(?:erence)?|utr|txn|transaction|available balance|bal|a/c|account)\b|[.;]|$)""",
        RegexOption.IGNORE_CASE,
    )
    private val merchantStop = Regex(
        """\s+(?:on|ref(?:erence)?|utr|txn|transaction|available balance|bal|a/c|account)\b.*$""",
        RegexOption.IGNORE_CASE,
    )
    private val reservedMerchant = Regex(
        """^(?:your account|account|a/c|acct|bank account|card|wallet|beneficiary account)$""",
        RegexOption.IGNORE_CASE,
    )

    fun parse(
        packageName: String,
        sourceEventId: String,
        title: String?,
        body: String?,
        detectedAtMillis: Long,
        isSmsNotificationApp: Boolean = false,
    ): NativeTransactionCandidate? {
        val provider = providers[packageName]
        if (provider == null && !isSmsNotificationApp) return null
        if (sourceEventId.isBlank() || sourceEventId.length > 120 || detectedAtMillis <= 0) return null
        val content = listOfNotNull(title, body)
            .joinToString(". ") { it.trim() }
            .takeIf { it.isNotBlank() && it.length <= 4_000 }
            ?: return null
        if (sensitiveContent.containsMatchIn(content)) return null

        val bankContent = body?.takeIf(String::isNotBlank) ?: content
        if (isSmsNotificationApp && promotionalContent.containsMatchIn(content)) return null
        val smsClassification = if (isSmsNotificationApp && provider == null) {
            classifyBankSms(bankContent)
        } else null
        val debited = provider?.debit?.find(content)
        val credited = provider?.credit?.find(content)
        val directionConflict = debited != null && credited != null
        val type = smsClassification?.type ?: when {
            directionConflict -> null
            debited != null -> "EXPENSE"
            credited != null -> "INCOME"
            isSmsNotificationApp -> classifyDirection(bankContent)
            else -> null
        }

        val amounts = money.findAll(content).toList()
        val amount = amounts.singleOrNull()
            ?.groupValues
            ?.getOrNull(1)
            ?.takeIf(::validIndianAmount)
            ?.replace(",", "")
            ?.toDoubleOrNull()
            ?.takeIf { it.isFinite() && it > 0.0 && it <= 9_999_999_999.99 }
        val rawMerchant = smsClassification?.merchant
            ?: (debited ?: credited)?.groups?.get("merchant")?.value
            ?: extractBankMerchant(bankContent)
        val merchant = normalizeMerchant(rawMerchant)

        val eventTimeText = isoTime.find(content)?.value
        val sourceTime = eventTimeText?.let {
            try {
                Instant.parse(it).toString()
            } catch (_: DateTimeParseException) {
                null
            }
        }
        val detectedAt = Instant.ofEpochMilli(detectedAtMillis).toString()
        val referenceId = reference.find(content)?.groupValues?.getOrNull(1)
        val alertKind = smsClassification?.alertKind ?: classifyAlertKind(content)
        val classification = when (alertKind) {
            NativeTransactionCandidate.ALERT_REFUND ->
                NativeTransactionCandidate.CLASSIFICATION_REFUND
            NativeTransactionCandidate.ALERT_REVERSAL ->
                NativeTransactionCandidate.CLASSIFICATION_REVERSAL
            else -> NativeTransactionCandidate.CLASSIFICATION_PAYMENT
        }
        val plausibleTransaction = transactionIntent.containsMatchIn(content) &&
            (bankTransactionContext.containsMatchIn(content) || provider != null)
        if (!plausibleTransaction) return null
        val complete = amount != null &&
            type != null &&
            merchant != null &&
            !directionConflict &&
            amounts.size == 1
        val category = merchant?.let { suggestCategory(it, type) }
        val initialConfidence = if (complete &&
            referenceId != null &&
            sourceTime != null
        ) {
            NativeTransactionCandidate.CONFIDENCE_HIGH
        } else if (complete) {
            NativeTransactionCandidate.CONFIDENCE_MEDIUM
        } else {
            NativeTransactionCandidate.CONFIDENCE_LOW
        }
        val reason = when {
            directionConflict -> TransactionConfidenceEngine.REASON_INCOMPLETE
            amount == null -> "missing_or_invalid_transaction_amount"
            type == null -> "unclear_transaction_direction"
            merchant == null -> "merchant_not_identified"
            referenceId == null || sourceTime == null ->
                TransactionConfidenceEngine.REASON_MISSING_REFERENCE_AND_TIME
            else -> TransactionConfidenceEngine.REASON_COMPLETE_UNIQUE
        }
        val eventId = "notification:${NativeTransactionCandidate.sha256(sourceEventId)}"
        return NativeTransactionCandidate(
            candidateId = "native:${NativeTransactionCandidate.sha256(eventId)}",
            sourceEventId = eventId,
            sourcePackage = packageName,
            merchant = merchant,
            amount = amount,
            currency = "INR",
            type = type,
            sourceTransactionAt = sourceTime,
            detectedAt = detectedAt,
            referenceId = referenceId,
            confidence = initialConfidence,
            alertKind = alertKind,
            classification = classification,
            isBankSms = isSmsNotificationApp && provider == null,
            confidenceReason = reason,
            suggestedCategory = category,
        )
    }

    private fun classifyBankSms(content: String): BankSmsClassification? {
        if (promotionalContent.containsMatchIn(content)) return null

        val debitReversal = debitReversalMarker.containsMatchIn(content)
        val creditReversal = creditReversalMarker.containsMatchIn(content)
        if (debitReversal && creditReversal) return null
        val refund = refundMarker.containsMatchIn(content)
        if (debitReversal || creditReversal) {
            if (!bankTransactionContext.containsMatchIn(content)) return null
            val merchant = normalizeMerchant(extractBankMerchant(content))
            return BankSmsClassification(
                type = if (debitReversal) "INCOME" else "EXPENSE",
                merchant = merchant,
                alertKind = NativeTransactionCandidate.ALERT_REVERSAL,
            )
        }
        if (refund) {
            if (!bankTransactionContext.containsMatchIn(content)) return null
            val merchant = normalizeMerchant(extractBankMerchant(content))
            return BankSmsClassification(
                type = "INCOME",
                merchant = merchant,
                alertKind = NativeTransactionCandidate.ALERT_REFUND,
            )
        }

        val hasBankTransactionContext = bankTransactionContext.containsMatchIn(content)
        if (!hasBankTransactionContext) return null
        val type = classifyDirection(content) ?: return null
        val merchant = normalizeMerchant(extractBankMerchant(content))
        return BankSmsClassification(
            type = type,
            merchant = merchant,
            alertKind = NativeTransactionCandidate.ALERT_TRANSACTION,
        )
    }

    private fun extractBankMerchant(content: String): String? {
        val amount = money.find(content) ?: return null
        val transactionDetails = content.substring(amount.range.last + 1)
        val raw = bankMerchant.find(transactionDetails)?.groups?.get("merchant")?.value ?: return null
        val merchant = raw
            .split(merchantStop)
            .first()
            .trim()
            .trimEnd('.', ',', ';', ':')
        if (merchant.length !in 2..60 || reservedMerchant.containsMatchIn(merchant)) return null
        return merchant
    }

    private fun classifyDirection(content: String): String? {
        val debit = debitMarker.containsMatchIn(content) ||
            paymentDebitMarker.containsMatchIn(content)
        val credit = creditMarker.containsMatchIn(content)
        return when {
            debit == credit -> null
            debit -> "EXPENSE"
            else -> "INCOME"
        }
    }

    private fun classifyAlertKind(content: String): String = when {
        debitReversalMarker.containsMatchIn(content) ||
            creditReversalMarker.containsMatchIn(content) ->
            NativeTransactionCandidate.ALERT_REVERSAL
        refundMarker.containsMatchIn(content) -> NativeTransactionCandidate.ALERT_REFUND
        else -> NativeTransactionCandidate.ALERT_TRANSACTION
    }

    private fun normalizeMerchant(value: String?): String? {
        val normalized = value
            ?.let { Normalizer.normalize(it, Normalizer.Form.NFKC) }
            ?.replace(Regex("""\s+"""), " ")
            ?.trim()
            ?.trimEnd('.', ',', ';', ':')
            ?: return null
        if (normalized.length !in 2..80 ||
            reservedMerchant.containsMatchIn(normalized) ||
            sensitiveContent.containsMatchIn(normalized)
        ) return null
        return normalized
    }

    private fun suggestCategory(merchant: String, type: String?): String? {
        if (type == "INCOME") return "Income"
        val normalized = merchant.lowercase(Locale.ROOT)
        return when {
            listOf("restaurant", "cafe", "coffee", "food", "grocery", "market")
                .any(normalized::contains) -> "Food & Dining"
            listOf("uber", "ola", "metro", "taxi", "fuel", "petrol", "parking")
                .any(normalized::contains) -> "Transport"
            listOf("amazon", "flipkart", "store", "shop", "mart")
                .any(normalized::contains) -> "Shopping"
            listOf("electricity", "water", "mobile", "internet", "bill")
                .any(normalized::contains) -> "Bills & Utilities"
            listOf("movie", "cinema", "stream", "theatre")
                .any(normalized::contains) -> "Entertainment"
            else -> null
        }
    }

    private data class BankSmsClassification(
        val type: String,
        val merchant: String?,
        val alertKind: String,
    )

    private fun validIndianAmount(value: String): Boolean {
        val integer = value.substringBefore('.')
        return if (',' !in integer) {
            integer.matches(Regex("""\d+"""))
        } else {
            integer.matches(Regex("""\d{1,2}(?:,\d{2})*,\d{3}"""))
        }
    }

    private data class ProviderPatterns(val debit: Regex, val credit: Regex)

    private fun debitPattern(marker: String): Regex = Regex(
        """\b(?:$marker)\b.{0,50}(?:₹|INR|Rs\.?)\s*[\d,]+(?:\.\d{1,2})?\s+(?:to|at)\s+(?<merchant>[A-Za-z][A-Za-z0-9 &.'-]{1,70}?)(?=\s+(?:UPI\s*)?(?:UTR|REF(?:ERENCE)?|TXN(?:\s*ID)?)\b|[.;]|$)""",
        RegexOption.IGNORE_CASE,
    )

    private fun creditPattern(marker: String): Regex = Regex(
        """\b(?:$marker)\b.{0,50}(?:₹|INR|Rs\.?)\s*[\d,]+(?:\.\d{1,2})?\s+from\s+(?<merchant>[A-Za-z][A-Za-z0-9 &.'-]{1,70}?)(?=\s+(?:UPI\s*)?(?:UTR|REF(?:ERENCE)?|TXN(?:\s*ID)?)\b|[.;]|$)""",
        RegexOption.IGNORE_CASE,
    )

    private val providers = mapOf(
        "com.google.android.apps.nbu.paisa.user" to ProviderPatterns(
            debit = debitPattern("paid|sent"),
            credit = creditPattern("received|credited"),
        ),
        "com.phonepe.app" to ProviderPatterns(
            debit = debitPattern("payment successful|you paid|paid"),
            credit = creditPattern("money received|payment received|received"),
        ),
        "net.one97.paytm" to ProviderPatterns(
            debit = debitPattern("paid|payment successful|debited"),
            credit = creditPattern("received|credited"),
        ),
        "in.org.npci.upiapp" to ProviderPatterns(
            debit = debitPattern("debited|paid"),
            credit = creditPattern("credited|received"),
        ),
    )
}
