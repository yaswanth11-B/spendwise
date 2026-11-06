package com.spendwise.spendwise_mobile

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONObject
import java.security.KeyStore
import java.time.Instant
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class NativeCandidateStore(
    context: Context,
    private val confidenceEngine: TransactionConfidenceEngine = TransactionConfidenceEngine(),
) {
    private val appContext = context.applicationContext
    private val database = CandidateDatabase(appContext)
    private val cipher = CandidateCipher()

    fun close() {
        database.close()
    }

    fun insertIfNew(
        candidate: NativeTransactionCandidate,
        ownerHash: String,
    ): NativeStoreInsert {
        require(ownerHash.matches(Regex("^[a-f0-9]{64}$")))
        require(candidate.currency == "INR")
        require(candidate.amount == null ||
            (candidate.amount.isFinite() && candidate.amount > 0.0))
        val referenceFingerprint = referenceFingerprint(candidate)
        val coarseFingerprint = coarseFingerprint(candidate)?.let(
            NativeTransactionCandidate::sha256,
        )
        val fingerprint = NativeTransactionCandidate.sha256(candidate.sourceEventId)
        val db = database.writableDatabase
        db.beginTransaction()
        try {
            val existing = findById(db, candidate.candidateId, ownerHash)
            if (existing != null) {
                db.setTransactionSuccessful()
                return NativeStoreInsert(existing, false)
            }
            val possibleDuplicate = findPossibleDuplicate(
                db,
                coarseFingerprint,
                referenceFingerprint,
                candidate,
                ownerHash,
            )
            val assessment = confidenceEngine.assess(
                candidate,
                possibleDuplicate,
                NativeCaptureOwner.isLocalOnlyForHash(appContext, ownerHash),
            )
            val storedCandidate = candidate.copy(
                ownerHash = ownerHash,
                confidence = assessment.confidence,
                confidenceReason = assessment.reason,
                state = assessment.state,
                possibleDuplicate = possibleDuplicate,
            )
            val values = ContentValues().apply {
                put("candidate_id", storedCandidate.candidateId)
                put("owner_hash", ownerHash)
                put("fingerprint", fingerprint)
                putNullable("coarse_fingerprint", coarseFingerprint)
                putNullable("reference_fingerprint", referenceFingerprint)
                put("payload", cipher.encrypt(storedCandidate.toJson().toString()))
            }
            db.insertOrThrow("candidates", null, values)
            db.setTransactionSuccessful()
            return NativeStoreInsert(storedCandidate, true)
        } finally {
            db.endTransaction()
        }
    }

    fun get(candidateId: String, ownerHash: String): NativeTransactionCandidate? =
        database.readableDatabase.query(
            "candidates",
            arrayOf("payload"),
            "candidate_id = ? AND owner_hash = ?",
            arrayOf(candidateId, ownerHash),
            null,
            null,
            null,
        ).use { cursor ->
            if (!cursor.moveToFirst()) null else decode(cursor.getBlob(0))
        }

    fun all(ownerHash: String): List<NativeTransactionCandidate> =
        database.readableDatabase.query(
            "candidates",
            arrayOf("payload"),
            "owner_hash = ?",
            arrayOf(ownerHash),
            null,
            null,
            "rowid ASC",
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(decode(cursor.getBlob(0)))
            }
        }

    fun pendingSync(ownerHash: String): List<NativeTransactionCandidate> = all(ownerHash).filter {
        it.state == NativeTransactionCandidate.STATE_PENDING ||
            it.state == NativeTransactionCandidate.STATE_SYNC_QUEUED ||
            it.state == NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC ||
            (it.state == NativeTransactionCandidate.STATE_NEEDS_REVIEW &&
                it.confidence != NativeTransactionCandidate.CONFIDENCE_LOW &&
                it.serverTransactionId == null) ||
            (it.state == NativeTransactionCandidate.STATE_ACTION_QUEUED &&
                it.serverTransactionId == null)
    }

    fun update(
        candidateId: String,
        ownerHash: String,
        transform: (NativeTransactionCandidate) -> NativeTransactionCandidate,
    ): NativeTransactionCandidate? {
        val db = database.writableDatabase
        db.beginTransaction()
        try {
            val current = findById(db, candidateId, ownerHash) ?: return null
            val updated = transform(current)
            val values = ContentValues().apply {
                put("payload", cipher.encrypt(updated.toJson().toString()))
            }
            db.update(
                "candidates",
                values,
                "candidate_id = ? AND owner_hash = ?",
                arrayOf(candidateId, ownerHash),
            )
            db.setTransactionSuccessful()
            return updated
        } finally {
            db.endTransaction()
        }
    }

    fun pendingReminders(ownerHash: String): List<NativeTransactionCandidate> = all(ownerHash).filter {
        it.state != NativeTransactionCandidate.STATE_ACTION_SYNCED &&
            it.state != NativeTransactionCandidate.STATE_AUTO_CONFIRMED_PENDING_SYNC &&
            it.state != NativeTransactionCandidate.STATE_AUTO_CONFIRMED_LOCAL &&
            (it.action == null ||
            (NativeCaptureOwner.isLocalOnlyForHash(appContext, ownerHash) &&
                    it.action == "review_later")) &&
            it.reminderCount < MAX_REMINDERS
    }

    fun localFinanceRecords(ownerHash: String, recordKind: String): List<String> {
        requireOwnerHash(ownerHash)
        require(recordKind in LOCAL_FINANCE_RECORD_KINDS)
        return database.readableDatabase.query(
            "local_finance_records",
            arrayOf("payload"),
            "owner_hash = ? AND record_kind = ?",
            arrayOf(ownerHash, recordKind),
            null,
            null,
            "rowid ASC",
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(cipher.decrypt(cursor.getBlob(0)))
            }
        }
    }

    fun saveLocalFinanceRecord(
        ownerHash: String,
        recordKind: String,
        recordId: String,
        payload: String,
    ) {
        requireOwnerHash(ownerHash)
        require(recordKind in LOCAL_FINANCE_RECORD_KINDS)
        require(recordId.length in 1..160)
        require(payload.length <= MAX_LOCAL_FINANCE_RECORD_LENGTH)
        require(JSONObject(payload).getString("id") == recordId)
        val values = ContentValues().apply {
            put("record_id", recordId)
            put("owner_hash", ownerHash)
            put("record_kind", recordKind)
            put("payload", cipher.encrypt(payload))
        }
        database.writableDatabase.insertWithOnConflict(
            "local_finance_records",
            null,
            values,
            SQLiteDatabase.CONFLICT_REPLACE,
        )
    }

    fun deleteLocalFinanceRecord(
        ownerHash: String,
        recordKind: String,
        recordId: String,
    ): Boolean {
        requireOwnerHash(ownerHash)
        require(recordKind in LOCAL_FINANCE_RECORD_KINDS)
        return database.writableDatabase.delete(
            "local_finance_records",
            "owner_hash = ? AND record_kind = ? AND record_id = ?",
            arrayOf(ownerHash, recordKind, recordId),
        ) == 1
    }

    fun archiveResolved(candidateId: String, ownerHash: String): Boolean {
        val db = database.writableDatabase
        db.beginTransaction()
        try {
            val candidate = findById(db, candidateId, ownerHash) ?: return false
            if (candidate.state != NativeTransactionCandidate.STATE_ACTION_SYNCED) return false
            val deleted = db.delete(
                "candidates",
                "candidate_id = ? AND owner_hash = ?",
                arrayOf(candidateId, ownerHash),
            ) == 1
            db.setTransactionSuccessful()
            return deleted
        } finally {
            db.endTransaction()
        }
    }

    private fun findById(
        db: SQLiteDatabase,
        candidateId: String,
        ownerHash: String,
    ): NativeTransactionCandidate? = db.query(
        "candidates",
        arrayOf("payload"),
        "candidate_id = ? AND owner_hash = ?",
        arrayOf(candidateId, ownerHash),
        null,
        null,
        null,
    ).use { cursor ->
        if (!cursor.moveToFirst()) null else decode(cursor.getBlob(0))
    }

    private fun decode(payload: ByteArray): NativeTransactionCandidate =
        NativeTransactionCandidate.fromJson(JSONObject(cipher.decrypt(payload)))

    private fun findPossibleDuplicate(
        db: SQLiteDatabase,
        candidateCoarseFingerprint: String?,
        candidateReferenceFingerprint: String?,
        candidate: NativeTransactionCandidate,
        ownerHash: String,
    ): Boolean {
        if (candidateCoarseFingerprint == null &&
            candidateReferenceFingerprint == null
        ) return false
        val candidateMerchant = candidate.merchant?.let(::normalizeMerchant)
        val candidateTime = candidate.duplicateComparisonTime()
        if (candidateReferenceFingerprint != null) {
            val matchingReference = db.query(
                "candidates",
                arrayOf("payload"),
                "reference_fingerprint = ? AND owner_hash = ?",
                arrayOf(candidateReferenceFingerprint, ownerHash),
                null,
                null,
                null,
            ).use { cursor ->
                var match = false
                while (cursor.moveToNext()) {
                    val existing = decode(cursor.getBlob(0))
                    val existingTime = existing.duplicateComparisonTime() ?: continue
                    if (candidateTime == null ||
                        kotlin.math.abs(candidateTime - existingTime) > 24 * 60 * 60 * 1000L
                    ) continue
                    if (candidate.amount != null &&
                        candidate.type == existing.type &&
                        candidate.classification == existing.classification &&
                        candidate.amount == existing.amount
                    ) {
                        match = true
                        break
                    }
                }
                match
            }
            if (matchingReference) return true
        }
        if (candidateCoarseFingerprint == null ||
            candidateMerchant == null ||
            candidateTime == null
        ) return false

        return db.query(
            "candidates",
            arrayOf("payload"),
            "coarse_fingerprint = ? AND owner_hash = ?",
            arrayOf(candidateCoarseFingerprint, ownerHash),
            null,
            null,
            null,
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val existing = decode(cursor.getBlob(0))
                if (candidate.classification != existing.classification) continue
                if (!candidate.referenceId.isNullOrBlank() &&
                    !existing.referenceId.isNullOrBlank() &&
                    !candidate.referenceId.equals(existing.referenceId, ignoreCase = true)
                ) continue
                val existingMerchant = existing.merchant?.let(::normalizeMerchant) ?: continue
                if (candidateMerchant != existingMerchant) continue
                val existingTime = existing.duplicateComparisonTime() ?: continue
                if (kotlin.math.abs(candidateTime - existingTime) <=
                    TransactionConfidenceEngine.DUPLICATE_REVIEW_WINDOW_MILLIS
                ) return@use true
            }
            false
        }
    }

    private fun NativeTransactionCandidate.duplicateComparisonTime(): Long? =
        try {
            Instant.parse(sourceTransactionAt ?: detectedAt).toEpochMilli()
        } catch (_: Exception) {
            null
        }

    private fun normalizeMerchant(value: String): String =
        java.text.Normalizer.normalize(value, java.text.Normalizer.Form.NFKC)
            .trim()
            .lowercase(Locale.ROOT)
            .replace(Regex("""[^\p{L}\p{N}]+"""), " ")
            .trim()
            .replace(Regex("""\s+"""), " ")

    private class CandidateDatabase(context: Context) :
        SQLiteOpenHelper(context, DATABASE_NAME, null, DATABASE_VERSION) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL(
                """CREATE TABLE candidates (
                    candidate_id TEXT NOT NULL,
                    owner_hash TEXT NOT NULL,
                    fingerprint TEXT NOT NULL,
                    coarse_fingerprint TEXT,
                    reference_fingerprint TEXT,
                    payload BLOB NOT NULL,
                    PRIMARY KEY(candidate_id, owner_hash)
                )""".trimIndent(),
            )
            createLocalFinanceTable(db)
            createIndexes(db)
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            if (oldVersion < 2) {
                db.execSQL("ALTER TABLE candidates ADD COLUMN coarse_fingerprint TEXT")
            }
            if (oldVersion < 3) {
                db.execSQL("ALTER TABLE candidates ADD COLUMN reference_fingerprint TEXT")
            }
            if (oldVersion < 5) createLocalFinanceTable(db)
            createIndexes(db)
            if (oldVersion < 4) backfillFingerprints(db)
        }

        private fun createLocalFinanceTable(db: SQLiteDatabase) {
            db.execSQL(
                """CREATE TABLE IF NOT EXISTS local_finance_records (
                    record_id TEXT NOT NULL,
                    owner_hash TEXT NOT NULL,
                    record_kind TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    PRIMARY KEY(record_id, owner_hash, record_kind)
                )""".trimIndent(),
            )
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS local_finance_owner_kind_idx " +
                    "ON local_finance_records(owner_hash, record_kind)",
            )
        }

        private fun createIndexes(db: SQLiteDatabase) {
            db.execSQL("CREATE INDEX IF NOT EXISTS candidates_owner_idx ON candidates(owner_hash)")
            db.execSQL("CREATE INDEX IF NOT EXISTS candidates_fingerprint_idx ON candidates(fingerprint)")
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS candidates_coarse_fingerprint_idx " +
                    "ON candidates(coarse_fingerprint, owner_hash)",
            )
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS candidates_reference_fingerprint_idx " +
                    "ON candidates(reference_fingerprint, owner_hash)",
            )
        }

        private fun backfillFingerprints(db: SQLiteDatabase) {
            val cipher = CandidateCipher()
            val candidates = db.query(
                "candidates",
                arrayOf("candidate_id", "owner_hash", "payload"),
                null,
                null,
                null,
                null,
                null,
            ).use { cursor ->
                buildList {
                    while (cursor.moveToNext()) {
                        add(
                            Triple(
                                cursor.getString(0),
                                cursor.getString(1),
                                NativeTransactionCandidate.fromJson(
                                    JSONObject(cipher.decrypt(cursor.getBlob(2))),
                                ),
                            ),
                        )
                    }
                }
            }
            candidates.forEach { (candidateId, ownerHash, candidate) ->
                val values = ContentValues().apply {
                    putNullable(
                        "coarse_fingerprint",
                        coarseFingerprint(candidate)?.let(NativeTransactionCandidate::sha256),
                    )
                    putNullable("reference_fingerprint", referenceFingerprint(candidate))
                }
                db.update(
                    "candidates",
                    values,
                    "candidate_id = ? AND owner_hash = ?",
                    arrayOf(candidateId, ownerHash),
                )
            }
        }

        companion object {
            private const val DATABASE_NAME = "spendwise_candidates.db"
            private const val DATABASE_VERSION = 5
        }
    }

    private class CandidateCipher {
        private val key: SecretKey by lazy { loadOrCreateKey() }

        fun encrypt(value: String): ByteArray {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            return cipher.iv + encrypted
        }

        fun decrypt(value: ByteArray): String {
            require(value.size > IV_LENGTH) { "Encrypted candidate record is malformed." }
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                key,
                GCMParameterSpec(TAG_LENGTH_BITS, value.copyOfRange(0, IV_LENGTH)),
            )
            return cipher.doFinal(value.copyOfRange(IV_LENGTH, value.size))
                .toString(Charsets.UTF_8)
        }

        private fun loadOrCreateKey(): SecretKey {
            val store = KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }
            (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEY_STORE)
            generator.init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setRandomizedEncryptionRequired(true)
                    .build(),
            )
            return generator.generateKey()
        }

        companion object {
            private const val ANDROID_KEY_STORE = "AndroidKeyStore"
            private const val KEY_ALIAS = "spendwise.native-candidate.v1"
            private const val TRANSFORMATION = "AES/GCM/NoPadding"
            private const val IV_LENGTH = 12
            private const val TAG_LENGTH_BITS = 128
        }
    }

    companion object {
        const val MAX_REMINDERS = 3
        const val MAX_LOCAL_FINANCE_RECORD_LENGTH = 32_000
        val LOCAL_FINANCE_RECORD_KINDS = setOf(
            "transaction",
            "budget",
            "category",
            "account",
            "recurring",
        )
    }
}

private fun referenceFingerprint(candidate: NativeTransactionCandidate): String? =
    candidate.referenceId
        ?.takeIf(String::isNotBlank)
        ?.trim()
        ?.uppercase(Locale.ROOT)
        ?.let(NativeTransactionCandidate::sha256)

    private fun requireOwnerHash(ownerHash: String) {
        require(ownerHash.matches(Regex("^[a-f0-9]{64}$")))
    }

private fun coarseFingerprint(candidate: NativeTransactionCandidate): String? {
    val amount = candidate.amount ?: return null
    val type = candidate.type ?: return null
    return listOf("INR", (amount * 100).toLong(), type).joinToString("|")
}

private fun ContentValues.putNullable(key: String, value: String?) {
    if (value == null) putNull(key) else put(key, value)
}

data class NativeStoreInsert(
    val candidate: NativeTransactionCandidate,
    val inserted: Boolean,
) {
    val confidence: String get() = candidate.confidence
}
