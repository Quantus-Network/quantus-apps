package com.example.resonance_network_wallet

import java.security.MessageDigest

/**
 * The user TelemetryDeck's Android SDK sends a signal as: SHA-256 of the
 * identity and the salt, in lowercase hex. The SDK's own hashString is
 * private, so this follows kotlin-sdk 7.0.0; a test pins it.
 */
fun telemetryClientUser(identity: String, salt: String?): String =
    MessageDigest.getInstance("SHA-256")
        .digest((identity + (salt ?: "")).toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }
