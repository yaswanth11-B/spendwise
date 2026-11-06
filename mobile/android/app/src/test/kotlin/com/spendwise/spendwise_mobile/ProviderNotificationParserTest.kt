package com.spendwise.spendwise_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar

class ProviderNotificationParserTest {
    @Test
    fun parsesSyntheticGooglePayDebitWithoutRetainingSourceText() {
        val candidate = ProviderNotificationParser.parse(
            packageName = GOOGLE_PAY,
            sourceEventId = "event-one",
            title = "Google Pay",
            body = "Paid ₹1,234.50 to Coffee House UPI Ref 123456789012 2026-11-05T10:12:30Z",
            detectedAtMillis = DETECTED_AT,
        )

        assertNotNull(candidate)
        assertEquals(1234.5, candidate!!.amount!!, 0.0)
        assertEquals("Coffee House", candidate.merchant)
        assertEquals("EXPENSE", candidate.type)
        assertEquals("123456789012", candidate.referenceId)
        assertEquals("HIGH", candidate.confidence)
        assertEquals("INR", candidate.currency)
    }

    @Test
    fun parsesSupportedProviderCreditsAsUnconfirmedIncome() {
        val candidate = ProviderNotificationParser.parse(
            packageName = "com.phonepe.app",
            sourceEventId = "event-two",
            title = null,
            body = "Money received ₹250.00 from Asha",
            detectedAtMillis = DETECTED_AT,
        )
        assertNotNull(candidate)
        assertEquals("INCOME", candidate!!.type)
        assertEquals(NativeTransactionCandidate.STATE_PENDING, candidate.state)
    }

    @Test
    fun parsesSyntheticPhonePePaymentReviewFixture() {
        val candidate = ProviderNotificationParser.parse(
            packageName = "com.phonepe.app",
            sourceEventId = "synthetic:local-first-test",
            title = "PhonePe",
            body = "You paid Rs. 125.00 to Cafe House",
            detectedAtMillis = DETECTED_AT,
        )

        assertNotNull(candidate)
        assertEquals("Cafe House", candidate!!.merchant)
        assertEquals(125.0, candidate.amount!!, 0.0)
        assertEquals("EXPENSE", candidate.type)
        assertEquals("MEDIUM", candidate.confidence)
        assertEquals(
            TransactionConfidenceEngine.REASON_MISSING_REFERENCE_AND_TIME,
            candidate.confidenceReason,
        )
    }

    @Test
    fun parsesSyntheticBankSmsDebitsAndCreditsWithoutRetainingMessageText() {
        val debit = parseBankSms(
            "Your A/c XX1234 is debited by Rs. 125.00 at Cafe House. Ref: AX123456",
        )
        val credit = parseBankSms(
            "Your account has been credited with Rs. 500.00 from Asha. Ref: AX654321",
        )

        assertNotNull(debit)
        assertEquals("EXPENSE", debit!!.type)
        assertEquals("Cafe House", debit.merchant)
        assertEquals(NativeTransactionCandidate.ALERT_TRANSACTION, debit.alertKind)
        assertTrue(debit.isBankSms)
        assertNotNull(credit)
        assertEquals("INCOME", credit!!.type)
        assertEquals("Asha", credit.merchant)
        assertFalse(credit.toApiCandidate().toString().contains("credited"))
    }

    @Test
    fun parsesBankSmsPaymentsRefundsAndReversalsWithExplicitClassification() {
        val upi = parseBankSms("UPI payment of Rs. 250.00 to Market Square")
        val refund = parseBankSms("Your card refund of Rs. 250.00 from Market Square")
        val debitReversal = parseBankSms("Account debit of Rs. 85.00 reversed at Metro Shop")
        val creditReversal = parseBankSms("Account credit of Rs. 85.00 reversed at Metro Shop")

        assertEquals("EXPENSE", upi?.type)
        assertEquals("INCOME", refund?.type)
        assertEquals(NativeTransactionCandidate.ALERT_REFUND, refund?.alertKind)
        assertEquals(NativeTransactionCandidate.CLASSIFICATION_REFUND, refund?.classification)
        assertEquals("INCOME", debitReversal?.type)
        assertEquals(NativeTransactionCandidate.ALERT_REVERSAL, debitReversal?.alertKind)
        assertEquals(NativeTransactionCandidate.CLASSIFICATION_REVERSAL, debitReversal?.classification)
        assertEquals("EXPENSE", creditReversal?.type)
        assertEquals(NativeTransactionCandidate.ALERT_REVERSAL, creditReversal?.alertKind)
        assertEquals(NativeTransactionCandidate.CLASSIFICATION_REVERSAL, creditReversal?.classification)
    }

    @Test
    fun rejectsNonTransactionalSensitivePromotionalAndUntrustedMessages() {
        listOf(
            "Available balance is Rs. 5,000.00",
            "Your account debit OTP is 123456 for Rs. 125.00 at Cafe",
            "Your account was debited Rs. 125.00 at Cafe. Limited time offer, click here",
        ).forEachIndexed { index, text ->
            assertNull(parseBankSms(text, "bank-reject-$index"))
        }
        assertEquals(
            NativeTransactionCandidate.CONFIDENCE_LOW,
            parseBankSms("Refund of Rs. 125.00 from Cafe House")?.confidence,
        )
        assertEquals(
            NativeTransactionCandidate.CONFIDENCE_LOW,
            parseBankSms("Your account was debited Rs. 125.00")?.confidence,
        )
        assertNull(
            ProviderNotificationParser.parse(
                packageName = SMS_APP,
                sourceEventId = "not-role-verified",
                title = "Bank",
                body = "Your account was debited Rs. 125.00 at Cafe House",
                detectedAtMillis = DETECTED_AT,
            ),
        )
    }

    @Test
    fun holdsPlausibleIncompleteEventsButIgnoresUnrelatedAndUnsupportedEvents() {
        listOf(
            "Paid ₹10.00 to Shop. Your OTP is 123456",
            "Paid ₹10.00 and ₹2.00 to Shop",
            "Paid ₹1,234,56 to Shop",
            "Paid ₹0 to Shop",
            "Paid ₹10.00 to",
        ).forEachIndexed { index, body ->
            val candidate = ProviderNotificationParser.parse(
                packageName = GOOGLE_PAY,
                sourceEventId = "low-$index",
                title = "Google Pay",
                body = body,
                detectedAtMillis = DETECTED_AT,
            )
            if (index == 0) {
                assertNull(candidate)
            } else {
                assertEquals(
                    body,
                    NativeTransactionCandidate.CONFIDENCE_LOW,
                    candidate?.confidence,
                )
            }
        }
        assertNull(
            ProviderNotificationParser.parse(
                packageName = SMS_APP,
                sourceEventId = "unrelated",
                title = "Messages",
                body = "Your account login was successful",
                detectedAtMillis = DETECTED_AT,
                isSmsNotificationApp = true,
            ),
        )
        assertNull(
            ProviderNotificationParser.parse(
                packageName = "unsupported.bank.app",
                sourceEventId = "event-four",
                title = "Paid ₹10 to Shop",
                body = null,
                detectedAtMillis = DETECTED_AT,
            ),
        )
    }

    @Test
    fun createsStableEventIdsWithoutRetainingTheSourceMessage() {
        val first = parse("event-five")
        val repeated = parse("event-five")
        val changedEvent = parse("event-six")
        assertEquals(first!!.candidateId, repeated!!.candidateId)
        assertEquals("Cafe", first.merchant)
        assertFalse(first.toApiCandidate().toString().contains("Paid ₹125"))
        assertEquals("MEDIUM", changedEvent!!.confidence)
    }

    @Test
    fun quietHoursDeferWithinDaytimeAndOvernightWindows() {
        val daytime = Calendar.getInstance().apply {
            set(2026, Calendar.NOVEMBER, 5, 12, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val deferredDaytime = QuietHours.deferUntilEnd(
            daytime.timeInMillis,
            9 * 60,
            17 * 60,
        )
        val expectedDay = Calendar.getInstance().apply {
            timeInMillis = daytime.timeInMillis
            set(Calendar.HOUR_OF_DAY, 17)
        }
        assertEquals(expectedDay.timeInMillis, deferredDaytime)

        val overnight = Calendar.getInstance().apply {
            set(2026, Calendar.NOVEMBER, 5, 23, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val deferredOvernight = QuietHours.deferUntilEnd(
            overnight.timeInMillis,
            22 * 60,
            7 * 60,
        )
        val expectedNight = Calendar.getInstance().apply {
            timeInMillis = overnight.timeInMillis
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 7)
        }
        assertEquals(expectedNight.timeInMillis, deferredOvernight)
    }

    private fun parse(eventId: String) = ProviderNotificationParser.parse(
        packageName = GOOGLE_PAY,
        sourceEventId = eventId,
        title = "Google Pay",
        body = "Paid ₹125.00 to Cafe",
        detectedAtMillis = DETECTED_AT,
    )

    private fun parseBankSms(
        text: String,
        eventId: String = "bank-event",
    ) = ProviderNotificationParser.parse(
        packageName = SMS_APP,
        sourceEventId = eventId,
        title = "Bank",
        body = text,
        detectedAtMillis = DETECTED_AT,
        isSmsNotificationApp = true,
    )

    companion object {
        private const val GOOGLE_PAY = "com.google.android.apps.nbu.paisa.user"
        private const val SMS_APP = "com.google.android.apps.messaging"
        private const val DETECTED_AT = 1_794_000_000_000L
    }
}
