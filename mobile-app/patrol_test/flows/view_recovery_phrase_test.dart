import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_checkbox.dart';

import '../support/app_launcher.dart';
import '../support/patrol_timeouts.dart';
import '../support/selectors.dart';
import '../support/wallet_flows.dart';

void main() {
  patrolTest('create wallet and view seed phrase from settings', ($) async {
    await AppLauncher.launchFresh($);
    await WalletFlows.createFromWelcome($);

    await $(Selectors.homeSettingsButton).tap();
    await $(Selectors.settingsScreen).waitUntilVisible(timeout: PatrolTimeouts.visible);

    await $(Selectors.settingsWalletMenuRow).tap();
    await $(Selectors.walletSettingsScreen).waitUntilVisible(timeout: PatrolTimeouts.visible);

    await $(Selectors.walletSettingsRecoveryPhraseRow).tap();
    await $(Selectors.recoveryPhraseConfirmScreen).waitUntilVisible(timeout: PatrolTimeouts.visible);

    await $(SettingsCheckbox).tap();
    await $(Selectors.recoveryPhraseConfirmContinueButton).tap();
    await $(Selectors.recoveryPhraseScreen).waitUntilVisible(timeout: PatrolTimeouts.visible);

    await $(Selectors.recoveryPhraseRevealArea).waitUntilVisible(timeout: PatrolTimeouts.network);
    await $(Selectors.recoveryPhraseRevealArea).tap();

    expect($.tester.widget<MnemonicRevealGrid>($(MnemonicRevealGrid)).isRevealed, isTrue);
  });
}
