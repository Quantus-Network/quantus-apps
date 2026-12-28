package com.example.resonance_network_wallet

import android.os.Bundle
import com.quantus.sealedsecret.SealedSecretStore
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        SealedSecretStore.bind(this)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SwapLiveNotifications.bind(flutterEngine.dartExecutor.binaryMessenger, this)
        TelemetryIdentityChannel.bind(flutterEngine.dartExecutor.binaryMessenger)
    }
}
