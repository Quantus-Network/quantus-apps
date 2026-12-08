package com.example.resonance_network_wallet

import org.junit.Assert.assertEquals
import org.junit.Test

class TelemetryClientUserTest {
    @Test
    fun isTheSha256OfTheIdentityAndTheSaltInLowercaseHex() {
        // Worked out apart from the app: sha256("ABCQDay"), as desktop hashes the same user.
        assertEquals(
            "002a9227fde180094730785f807f67edf69445d9fa0e86e5fbd7c4aa1f232ff0",
            telemetryClientUser("ABC", "QDay"),
        )
    }

    @Test
    fun noSaltHashesTheIdentityAlone() {
        assertEquals(
            "b5d4045c3f466fa91fe2cc6abe79232a1a57cdf104f7a26e716e0a1e2789df78",
            telemetryClientUser("ABC", null),
        )
    }
}
