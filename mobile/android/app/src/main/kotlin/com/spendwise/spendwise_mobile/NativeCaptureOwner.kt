package com.spendwise.spendwise_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.util.Locale
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

object NativeCaptureOwner {
    private const val PREFERENCES = "native_review_preferences"
    private const val OWNER_HASH = "captureOwnerHash"
    private const val OWNER_MODE = "captureOwnerMode"
    private const val SERVER_OWNER = "server"
    private const val LOCAL_GUEST_OWNER = "local-guest:local-account-v1"
    private const val LOCAL_TEST_OWNER = "debug-local:local-test-account-v1"
    private const val ANDROID_KEY_STORE = "AndroidKeyStore"
    private const val KEY_ALIAS = "spendwise.capture-owner.v1"

    fun currentHash(context: Context): String? {
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        if (!BuildConfig.DEBUG &&
            preferences.getString(OWNER_MODE, null) == "debug_local"
        ) {
            return null
        }
        return preferences.getString(OWNER_HASH, null)
            ?.takeIf { it.matches(Regex("^[a-f0-9]{64}$")) }
    }

    fun set(context: Context, email: String): String {
        require(email.length in 3..254)
        val hash = ownerDigest(email.trim().lowercase(Locale.ROOT))
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        val previous = currentHash(context)
        preferences.edit()
            .putString(OWNER_HASH, hash)
            .putString(OWNER_MODE, SERVER_OWNER)
            .commit()
        if (previous != null && previous != hash) {
            NativeReviewNotifications.cancelOwnerNotifications(context, previous)
        }
        NativeReviewNotifications.restoreForOwner(context, hash)
        return hash
    }

    fun setDebugLocalOwner(context: Context): String {
        check(BuildConfig.DEBUG) { "Local test account is available only in debug builds." }
        return setLocalOwner(context, LOCAL_TEST_OWNER, "debug_local")
    }

    fun setLocalGuestOwner(context: Context): String =
        setLocalOwner(context, LOCAL_GUEST_OWNER, "local_guest")

    private fun setLocalOwner(
        context: Context,
        identity: String,
        mode: String,
    ): String {
        val hash = ownerDigest(identity)
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        val previous = currentHash(context)
        check(
            preferences.edit()
                .putString(OWNER_HASH, hash)
                .putString(OWNER_MODE, mode)
                .commit(),
        ) { "Could not persist the local account." }
        if (previous != null && previous != hash) {
            NativeReviewNotifications.cancelOwnerNotifications(context, previous)
        }
        NativeReviewNotifications.restoreForOwner(context, hash)
        return hash
    }

    fun isLocalOnly(context: Context): Boolean {
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        val mode = preferences.getString(OWNER_MODE, null)
        return currentHash(context) != null &&
            (mode == "local_guest" || (mode == "debug_local" && BuildConfig.DEBUG))
    }

    fun isLocalOnlyForHash(context: Context, ownerHash: String): Boolean =
        currentHash(context) == ownerHash && isLocalOnly(context)

    private fun ownerDigest(email: String): String {
        val store = KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }
        val key = (store.getKey(KEY_ALIAS, null) as? SecretKey) ?: run {
            val generator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_HMAC_SHA256,
                ANDROID_KEY_STORE,
            )
            generator.init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_SIGN,
                )
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build(),
            )
            generator.generateKey()
        }
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(key)
        return mac.doFinal(email.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
    }

    fun clear(context: Context) {
        val previous = currentHash(context)
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit()
            .remove(OWNER_HASH)
            .remove(OWNER_MODE)
            .commit()
        if (previous != null) {
            NativeReviewNotifications.cancelOwnerNotifications(context, previous)
        }
    }
}
