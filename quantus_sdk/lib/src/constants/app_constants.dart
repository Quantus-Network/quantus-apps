class AppConstants {
  static const globalDebug = false;

  static const String appName = 'Quantus Wallet';
  static const String tokenSymbol = 'QTC'; // fetch this from chain eventually
  static const String shareUrl = 'https://linktr.ee/quantusnetwork';
  static const String websiteBaseUrl = 'https://www.quantus.com';
  static const String discordSupportUrl = 'https://discord.gg/Ba9nTGUdgF';
  static const String telegramHandle = '@quantusnetwork';

  // static const List<String> rpcEndpoints = ['http://127.0.0.1:9944']; // local testing
  // static const List<String> graphQlEndpoints = ['http://127.0.0.1:4350/v1/graphql']; // local testing

  // Points the wallet at the Planck testnet instead of mainnet, for local
  // testing only: `flutter run --dart-define=RUN_ON_TESTNET=true`, or flip the
  // default while testing. Never check in `true`.
  static const bool runOnTestnet = bool.fromEnvironment('RUN_ON_TESTNET');

  static const List<String> mainnetRpcEndpoints = [
    'https://rpc1-mainnet.quantus.com',
    'https://rpc2-mainnet.quantus.com',
  ];
  static const List<String> mainnetGraphQlEndpoints = ['https://sqm.quantus.com/v1/graphql'];
  static const List<String> testnetRpcEndpoints = ['https://a1-planck.quantus.cat', 'https://a2-planck.quantus.cat'];
  static const List<String> testnetGraphQlEndpoints = ['https://sub2.quantus.com/v1/graphql'];

  static const List<String> rpcEndpoints = runOnTestnet ? testnetRpcEndpoints : mainnetRpcEndpoints;
  static const List<String> graphQlEndpoints = runOnTestnet ? testnetGraphQlEndpoints : mainnetGraphQlEndpoints;

  static const String quersiEndpoint = 'https://qrc-1.quantus.com/api';

  /// The push notification service. A build made with
  /// `--dart-define=SENOTI_ENDPOINT=http://localhost:…` registers with a
  /// Senoti run by hand instead, to test a change to it.
  static const String senotiEndpoint = String.fromEnvironment(
    'SENOTI_ENDPOINT',
    defaultValue: 'https://snt.quantus.com/api',
  );

  static const String explorerEndpoint = 'https://explorer.quantus.com';

  // Our proxy in front of the NEAR Intents 1Click swap API (1click.chaindefuser.com); it adds the partner key and the app fee.
  static const String oneClickEndpoint = 'https://oneclick.quantus.com';

  /// Official NEAR Intents / 1Click support form and transaction explorer.
  static const String oneClickSupportUrl = 'https://near.com/support';
  static const String nearIntentsExplorerBaseUrl = 'https://explorer.near-intents.org';

  /// NEAR JSON-RPC, for reading swap token logos off the token contracts.
  static const String nearRpcEndpoint = 'https://free.rpc.fastnear.com';

  /// CoinGecko's public API, for ranking swap tokens by market cap and the
  /// logos of tokens and chains.
  static const String coingeckoEndpoint = 'https://api.coingecko.com/api/v3';

  // Distribution channel id 1Click records on every quote.
  static const String oneClickReferral = 'quantus';

  // Key 1Click signs quotes with; from @defuse-protocol/one-click-sdk-typescript.
  static const String oneClickManagerPublicKey = 'ed25519:reYaWhvwu8Jzo3WUM3zhn6VrhuMEF4eADL17qtRVifc';

  // Swap preflight: another listed 1Click asset stands in for QTC so the whole
  // swap flow can be exercised with small real amounts before QTC is listed.
  // Debug builds only; the app refuses to start otherwise. Example:
  //   flutter run --dart-define=SWAP_PREFLIGHT_ASSET=nep141:wrap.near \
  //     --dart-define=SWAP_PREFLIGHT_ADDRESS=tester.near
  static const String swapPreflightAssetId = String.fromEnvironment('SWAP_PREFLIGHT_ASSET');
  static const String swapPreflightAddress = String.fromEnvironment('SWAP_PREFLIGHT_ADDRESS');
  static const bool swapPreflight = swapPreflightAssetId != '';

  // internal group URL is this (note the /c)
  // https://t.me/c/quantusnetwork/2457
  // removing the c, we get a better preview page though so we use it without c...
  static const String techSupportUrl = 'https://t.me/quantusnetwork/2457';
  static const String termsOfServiceUrl = 'https://www.quantus.com/terms-and-privacy';
  static const String tutorialsAndGuidesUrl = 'https://github.com/Quantus-Network/chain';
  static const String shillQuestsPageUrl = 'https://www.quantus.com/quests/shill';
  static const String raidQuestsPageUrl = 'https://www.quantus.com/quests/raid';
  static const String communityUrl = 'https://t.me/quantusnetwork';

  // Development accounts
  static const String crystalAlice = '//Crystal Alice';
  static const String crystalBob = '//Crystal Bob';
  static const String crystalCharlie = '//Crystal Charlie';

  // Shared Preferences keys
  static const String hasWalletKey = 'has_wallet';
  static const String accountIdKey = 'account_id';

  // Reversible time settings
  static const int defaultReversibleTimeSeconds = 600; // 10 minutes

  /// Average Quantus block time in seconds (~12s). Used for mortal-era TTL and block↔time estimates.
  static const int avgBlockTimeSeconds = 12;

  /// Mortal era length for transactions signed on this device, in blocks. Must
  /// be a power of two (the era encoding rounds up); 16 blocks ≈ 3.2 minutes at
  /// 12s blocks.
  static const int txMortalEraPeriodBlocks = 16;

  /// Mortal era length for a transaction a cold wallet signs: it is scanned,
  /// checked and approved there and its signature scanned back, all inside the
  /// era. A power of two; 64 blocks ≈ 12.8 minutes at 12s blocks.
  static const int coldWalletTxMortalEraPeriodBlocks = 64;

  /// The longest mortal era a wallet asks a cold wallet to sign (quantus-cli's);
  /// the cold wallet warns about a longer one.
  static const int coldWalletLongestExpectedEraPeriodBlocks = 256;

  // Digits of precision
  static const int decimals = 12;

  // The chain runtime caps issuance at MAX_SUPPLY = 21_000_000 QTC
  // (runtime/src/lib.rs), so no legitimate amount has more whole digits.
  static const int maxWholeDigits = 8;
  static const int ss58prefix = 189;

  // Runtime the bundled polkadart metadata (lib/generated/bell) was generated
  // from. Pallet and call indices are never reassigned, so a payload for
  // another spec version still decodes; signers only note that the wallet is
  // due an update. Bump both when regenerating.
  static const int bundledSpecVersion = 153;
  static const int bundledTransactionVersion = 6;

  // Runtimes this build's metadata decodes correctly, beyond the one it was
  // generated from. A pair belongs here only once the calls the wallet displays
  // are known to carry identical pallet and call indices — a matching decode is
  // not something to assume across a transaction-version bump.
  static const Set<({int spec, int tx})> compatibleRuntimes = {
    (spec: bundledSpecVersion, tx: bundledTransactionVersion),
  };

  // Reserved account index for the per-wallet encrypted (wormhole) account.
  // Kept high so it never collides with sequential transparent (BIP44) indices;
  // the wormhole keypair derives independently of this value.
  static const int encryptedAccountIndex = 1024;

  // Default sheet height in percentage of screen height
  static const double sendingSheetHeightFraction = 0.72;

  // This starts the hardware wallet flow using a soft wallet - quite useful for debugging
  // hardware wallet flow without using a hardware wallet.
  static const debugHardwareWallet = false;

  // Debug the timing of subsquid and rpc queries
  static const bool debugQueryTiming = false;

  // Always show the home backup nudge regardless of viewed state and balance
  static const bool debugAlwaysShowBackupNudge = false;

  // Valid SS58 address returned/filled by debug buttons so address-entry flows
  // (send, swap, add hardware account) can be exercised in the simulator where
  // the camera is unavailable.
  static const String debugTestAddress = 'qznQKhufTDfU3szAzfgCny7wMhxUN3qjEqneiRUNgC7MjSDyG';

  static const String accountSettingsRouteName = 'account-settings';
  static const int highSecurityStepsCount = 3;
}
