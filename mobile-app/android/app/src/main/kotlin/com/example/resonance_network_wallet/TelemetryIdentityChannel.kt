package com.example.resonance_network_wallet

import com.telemetrydeck.sdk.TelemetryDeck
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Tells Dart the user TelemetryDeck sends the app's signals as, which the
 * Flutter plugin does not expose, so Senoti can report how a swap ended as
 * the same user.
 */
object TelemetryIdentityChannel {
    private const val CHANNEL = "app.quantus/telemetry_identity"

    fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "clientUser") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val deck = TelemetryDeck.getInstance()
            if (deck == null) {
                result.error("not_started", "TelemetryDeck has not started", null)
                return@setMethodCallHandler
            }
            val configuration = deck.configuration
            val identity = deck.identityProvider.calculateIdentity(null, configuration.defaultUser)
            result.success(telemetryClientUser(identity, configuration.salt))
        }
    }
}
