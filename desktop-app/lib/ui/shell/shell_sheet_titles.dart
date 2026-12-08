import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/utils/account_actions.dart';

/// The sheet an account action opens. Receive opens none: it is on Home,
/// beside the balance, and is never offered as an action.
ShellSheet sheetForAction(AccountActionKind kind) => switch (kind) {
  AccountActionKind.receive => throw ArgumentError.value(kind, 'kind', 'Receive is on Home, not a sheet'),
  AccountActionKind.send => ShellSheet.send,
  AccountActionKind.propose => ShellSheet.propose,
  AccountActionKind.swap => ShellSheet.swap,
};

/// A sheet's title, which is also the label of the control that opens it.
String sheetTitle(AppLocalizations l10n, ShellSheet sheet) => switch (sheet) {
  ShellSheet.send => l10n.homeSend,
  ShellSheet.propose => l10n.multisigProposeTitle,
  ShellSheet.swap => l10n.homeSwap,
  ShellSheet.settings => l10n.settingsTitle,
  ShellSheet.accountInfo => l10n.desktopAccountInfoTitle,
  ShellSheet.importWallet => l10n.importWalletAppBarTitle,
  ShellSheet.connectColdWallet => l10n.addKeystoneConnectTitle,
  ShellSheet.createMultisig => l10n.multisigAddTitle,
  ShellSheet.manageMultisigs => l10n.desktopManageMultisigsTitle,
  ShellSheet.disconnectWallet => l10n.desktopDisconnectTitle,
  // The sheet heads itself by the action it does.
  ShellSheet.proposalAction => l10n.multisigProposalTitle,
  ShellSheet.helpSupport => l10n.settingsHelpScreenTitle,
  ShellSheet.about => l10n.settingsAboutScreenTitle,
};
