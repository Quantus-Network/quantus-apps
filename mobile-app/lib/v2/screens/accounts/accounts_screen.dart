import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/utils/account_menu.dart';
import 'package:wallet_core/utils/accounts_grouping.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/route_intent_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/account_list_row.dart';
import 'package:resonance_network_wallet/v2/components/multisig_tag.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/account_menu_screen.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/multisig_account_menu_screen.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/wallet_name_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/add_account_menu_screen.dart';

class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key, this.highlightAccountId});

  final String? highlightAccountId;

  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  final GlobalKey _scrollTargetKey = GlobalKey();
  bool _scrolledToTarget = false;
  String? _highlightAccountId;
  static const double _menuWidth = 236;

  final Set<int> _expandedWallets = {};

  @override
  void initState() {
    super.initState();
    _highlightAccountId = widget.highlightAccountId;
    _ensureEncryptedAccounts();
  }

  /// Backfills the per-wallet encrypted (wormhole) account for every software
  /// wallet so it shows alongside transparent accounts. Gated by the feature
  /// flag; persists once, then no-ops on subsequent opens.
  Future<void> _ensureEncryptedAccounts() async {
    try {
      final created = await ensureEncryptedAccounts(ref);
      if (created && mounted) ref.invalidate(accountsProvider);
    } catch (e, st) {
      quantusPrint('[AccountsScreen] ensure encrypted accounts failed: $e\n$st');
    }
  }

  /// Reacts to an add/import flow popping back to this already-open screen:
  /// highlight the new account and re-run the scroll-into-view.
  void _applyOpenAccountsIntent(OpenAccountsIntent? intent) {
    if (intent == null) return;
    ref.read(openAccountsIntentProvider.notifier).state = null;
    setState(() {
      _highlightAccountId = intent.highlightAccountId;
      _scrolledToTarget = false;
    });
  }

  void _maybeScrollToTarget() {
    if (_scrolledToTarget) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _scrollTargetKey.currentContext;
      if (ctx == null) return;
      _scrolledToTarget = true;
      Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), curve: Curves.easeOut, alignment: 0.5);
    });
  }

  void _openAddAccountMenu() {
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const AddAccountMenuScreen()));
  }

  Future<void> _switchAccount(DisplayAccount display) async {
    await ref.read(activeAccountProvider.notifier).setActiveAccount(display);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _openAccountMenu(BuildContext anchor, Account account) {
    final l10n = ref.read(l10nProvider);
    AnchoredMenuItem itemOf(AccountMenuItem item) => switch (item) {
      AccountMenuItem.innerHash => AnchoredMenuItem(
        label: l10n.accountMenuInnerHash,
        onTap: () => AccountMenuScreen.openInnerHash(context, account),
      ),
      AccountMenuItem.showAddress => AnchoredMenuItem(
        label: account.coldBacked ? l10n.zkSync : l10n.accountMenuShowAddress,
        onTap: () => AccountMenuScreen.openAddressDetails(context, account),
      ),
      AccountMenuItem.rename => AnchoredMenuItem(
        label: l10n.accountMenuRename,
        onTap: () => AccountMenuScreen.openNameEditor(context, ref, account),
      ),
      AccountMenuItem.recoveryPhrase => AnchoredMenuItem(
        label: l10n.accountMenuShowRecoveryPhrase,
        onTap: () => AccountMenuScreen.openRecoveryPhrase(context, account),
      ),
      AccountMenuItem.disconnect => AnchoredMenuItem(
        label: l10n.accountMenuDisconnectAccount,
        isDestructive: true,
        onTap: () => AccountMenuScreen.disconnect(context, ref, account),
      ),
      AccountMenuItem.multisigDetails => throw StateError('An account has no multisig details'),
    };
    _showMenu(anchor, accountMenuOf(account, ref.read(accountsProvider).requireValue), itemOf);
  }

  void _openMultisigAccountMenu(BuildContext anchor, MultisigAccount account) {
    final l10n = ref.read(l10nProvider);
    AnchoredMenuItem itemOf(AccountMenuItem item) => switch (item) {
      AccountMenuItem.showAddress => AnchoredMenuItem(
        label: l10n.accountMenuShowAddress,
        onTap: () => MultisigAccountMenuScreen.openAddressDetails(context, account),
      ),
      AccountMenuItem.rename => AnchoredMenuItem(
        label: l10n.accountMenuRename,
        onTap: () => MultisigAccountMenuScreen.openNameEditor(context, ref, account),
      ),
      AccountMenuItem.multisigDetails => AnchoredMenuItem(
        label: l10n.multisigAccountMenuDetails,
        onTap: () => MultisigAccountMenuScreen.openDetails(context, account),
      ),
      AccountMenuItem.disconnect => AnchoredMenuItem(
        label: l10n.accountMenuDisconnectAccount,
        isDestructive: true,
        onTap: () => MultisigAccountMenuScreen.disconnect(context, ref, account),
      ),
      AccountMenuItem.innerHash || AccountMenuItem.recoveryPhrase => throw StateError('A multisig has no $item'),
    };
    _showMenu(anchor, multisigMenu, itemOf);
  }

  /// Shows [items] with Disconnect in a group of its own at the end.
  void _showMenu(BuildContext anchor, List<AccountMenuItem> items, AnchoredMenuItem Function(AccountMenuItem) itemOf) {
    final main = items.where((i) => i != AccountMenuItem.disconnect).map(itemOf).toList();
    showAnchoredMenu(
      context,
      anchor: anchor,
      width: _menuWidth,
      groups: [
        main,
        if (items.contains(AccountMenuItem.disconnect)) [itemOf(AccountMenuItem.disconnect)],
      ],
    );
  }

  void _openWalletMenu(BuildContext anchor, WalletGroup wallet) {
    final l10n = ref.read(l10nProvider);
    showAnchoredMenu(
      context,
      anchor: anchor,
      width: _menuWidth,
      groups: [
        [AnchoredMenuItem(label: l10n.accountMenuRename, onTap: () => _openWalletNameEditor(wallet.walletIndex))],
      ],
    );
  }

  void _openWalletNameEditor(int walletIndex) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => WalletNameScreen(walletIndex: walletIndex)));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<OpenAccountsIntent?>(openAccountsIntentProvider, (_, next) => _applyOpenAccountsIntent(next));

    final l10n = ref.watch(l10nProvider);
    final accountsAsync = ref.watch(accountsProvider);
    final multisigAsync = ref.watch(multisigAccountsProvider);
    final activeDisplayAccountAsync = ref.watch(activeAccountProvider);

    final activeAccountId = activeDisplayAccountAsync.value?.account.accountId;

    return ScaffoldBase(
      appBar: V2AppBar(
        title: l10n.accountsSheetTitle,
        leading: const AppBackButton(icon: QuantusIcons.caretDown, size: 44, iconSize: 20),
      ),
      mainContent: _buildContent(
        l10n: l10n,
        accountsAsync: accountsAsync,
        multisigAsync: multisigAsync,
        activeDisplayAccountAsync: activeDisplayAccountAsync,
        activeAccountId: activeAccountId,
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l10n.accountsSheetAddAccount,
          onTap: _openAddAccountMenu,
          variant: ButtonVariant.primary,
          icon: QuantusIcon(QuantusIcons.plus, size: 16, color: context.colorsV3.textVoid),
          iconPlacement: IconPlacement.leading,
        ),
      ),
    );
  }

  Widget _buildContent({
    required AppLocalizations l10n,
    required AsyncValue<List<Account>> accountsAsync,
    required AsyncValue<List<MultisigAccount>> multisigAsync,
    required AsyncValue<DisplayAccount?> activeDisplayAccountAsync,
    required String? activeAccountId,
  }) {
    if (accountsAsync.isLoading || activeDisplayAccountAsync.isLoading || multisigAsync.isLoading) {
      return const Center(child: Loader());
    }

    if (accountsAsync.hasError || multisigAsync.hasError) {
      return _centeredMessage(l10n.accountsSheetFailedLoadAccounts);
    }

    if (activeDisplayAccountAsync.hasError) {
      return _centeredMessage(l10n.accountsSheetFailedLoadActiveAccount);
    }

    final grouping = groupWallets(
      accounts: accountsAsync.value ?? [],
      multisigs: multisigAsync.value ?? [],
      activeAccountId: activeAccountId,
    );

    if (grouping.wallets.isEmpty && grouping.standaloneMultisigs.isEmpty) {
      return _centeredMessage(l10n.accountsSheetNoAccountsFound);
    }

    return _buildWalletsListView(l10n, grouping, activeAccountId);
  }

  Widget _centeredMessage(String message) {
    return Center(
      child: Text(message, style: context.themeTextV3.body.copyWith(color: context.colorsV3.textMuted)),
    );
  }

  bool _containsAccount(WalletGroup group, String? accountId) => accountId != null && group.contains(accountId);

  Widget _buildWalletsListView(AppLocalizations l10n, WalletsGrouping grouping, String? activeAccountId) {
    final scrollTargetId = _highlightAccountId ?? activeAccountId;

    // A pending highlight (new account from an add/import flow) must expand
    // its wallet to be scrolled to.
    if (!_scrolledToTarget && scrollTargetId != null) {
      final targetGroup = grouping.wallets.skip(1).firstWhereOrNull((g) => _containsAccount(g, scrollTargetId));
      if (targetGroup != null) _expandedWallets.add(targetGroup.walletIndex);
    }
    _maybeScrollToTarget();

    final mainWallet = grouping.wallets.first;
    final otherWallets = grouping.wallets.skip(1).toList();

    return ListView(
      children: [
        const SizedBox(height: 8),
        _buildWalletHeader(l10n, mainWallet, activeAccountId),
        const SizedBox(height: 14),
        ..._withGaps(_walletRows(l10n, mainWallet, activeAccountId, scrollTargetId), 14),
        if (otherWallets.isNotEmpty || grouping.standaloneMultisigs.isNotEmpty) ...[
          const SizedBox(height: 16),
          const MenuDivider(),
          const SizedBox(height: 16),
        ],
        ..._withGaps([
          for (final wallet in otherWallets) _buildCollapsibleWallet(l10n, wallet, activeAccountId, scrollTargetId),
          for (final multisig in grouping.standaloneMultisigs)
            _buildMultisigRow(l10n, multisig, multisig.accountId == activeAccountId, scrollTargetId),
        ], 14),
        const SizedBox(height: 16),
      ],
    );
  }

  List<Widget> _withGaps(List<Widget> children, double gap) => [
    for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
  ];

  String _walletDisplayName(AppLocalizations l10n, WalletGroup wallet) {
    final custom = ref.watch(walletNameProvider(wallet.walletIndex));
    if (custom != null && custom.isNotEmpty) return custom;
    if (wallet.encryptedAccount?.coldBacked == true) return l10n.zkTitle;
    return switch (wallet.kind) {
      WalletKind.software => l10n.accountsSheetWallet(wallet.number),
      WalletKind.keystone => l10n.accountsSheetKeystoneWallet(wallet.number),
    };
  }

  List<Widget> _walletRows(
    AppLocalizations l10n,
    WalletGroup wallet,
    String? activeAccountId,
    String? scrollTargetId, {
    bool embedded = false,
  }) {
    return [
      for (final account in wallet.accounts)
        _buildRegularRow(l10n, account, activeAccountId, scrollTargetId, embedded: embedded),
      if (wallet.encryptedAccount != null)
        _buildEncryptedRow(l10n, wallet.encryptedAccount!, activeAccountId, scrollTargetId, embedded: embedded),
      for (final multisig in wallet.multisigs)
        _buildMultisigRow(l10n, multisig, multisig.accountId == activeAccountId, scrollTargetId, embedded: embedded),
    ];
  }

  List<Widget> _embeddedWalletRows(
    AppLocalizations l10n,
    WalletGroup wallet,
    String? activeAccountId,
    String? scrollTargetId,
  ) {
    return _withDividers(_walletRows(l10n, wallet, activeAccountId, scrollTargetId, embedded: true));
  }

  List<Widget> _withDividers(List<Widget> children) => [
    for (var i = 0; i < children.length; i++) ...[if (i > 0) const MenuDivider(), children[i]],
  ];

  Widget _buildWalletHeader(AppLocalizations l10n, WalletGroup wallet, String? activeAccountId) {
    return Row(
      children: [
        Expanded(child: _buildWalletNameAndMenu(l10n, wallet)),
        if (_containsAccount(wallet, activeAccountId)) _ActiveWalletTag(label: l10n.accountsScreenActiveWallet),
      ],
    );
  }

  Widget _buildWalletNameAndMenu(AppLocalizations l10n, WalletGroup wallet) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Builder(
        builder: (anchor) => GestureDetector(
          onTap: () => _openWalletMenu(anchor, wallet),
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _walletDisplayName(l10n, wallet),
                    style: context.themeTextV3.bodyLarge.copyWith(color: context.colorsV3.textContent),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                QuantusIcon(QuantusIcons.caretDown, color: context.colorsV3.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsibleWallet(
    AppLocalizations l10n,
    WalletGroup wallet,
    String? activeAccountId,
    String? scrollTargetId,
  ) {
    final colors = context.colorsV3;
    final expanded = _expandedWallets.contains(wallet.walletIndex);
    final displayName = _walletDisplayName(l10n, wallet);
    final headerDimmed = !_containsAccount(wallet, activeAccountId);

    Widget header = GestureDetector(
      onTap: () => setState(() {
        expanded ? _expandedWallets.remove(wallet.walletIndex) : _expandedWallets.add(wallet.walletIndex);
      }),
      behavior: HitTestBehavior.opaque,
      child: expanded
          ? _buildExpandedWalletHeader(l10n, wallet, activeAccountId)
          : _buildCollapsedWalletHeader(l10n, wallet, displayName),
    );
    if (headerDimmed) {
      header = Opacity(opacity: AccountListRow.unselectedOpacity, child: header);
    }

    return Container(
      decoration: BoxDecoration(color: colors.bgSurface, borderRadius: context.radiusV3.mdBorder),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        children: [
          header,
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    children: [
                      const SizedBox(height: 16),
                      const MenuDivider(),
                      ..._embeddedWalletRows(l10n, wallet, activeAccountId, scrollTargetId),
                    ],
                  )
                : const SizedBox(height: 16),
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedWalletHeader(AppLocalizations l10n, WalletGroup wallet, String displayName) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return Row(
      children: [
        AccountBadge(name: displayName, isActive: true),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                displayName,
                style: text.amountRow.copyWith(color: colors.textContent),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(_walletBalanceText(l10n, wallet), style: text.caption.copyWith(color: colors.textMuted)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(l10n.accountsScreenAccountCount(wallet.accountCount), style: text.body.copyWith(color: colors.textMuted)),
        const SizedBox(width: 4),
        QuantusIcon(QuantusIcons.caretDown, color: colors.textMuted),
      ],
    );
  }

  Widget _buildExpandedWalletHeader(AppLocalizations l10n, WalletGroup wallet, String? activeAccountId) {
    return Row(
      children: [
        Expanded(child: _buildWalletNameAndMenu(l10n, wallet)),
        if (_containsAccount(wallet, activeAccountId)) ...[
          _ActiveWalletTag(label: l10n.accountsScreenActiveWallet),
          const SizedBox(width: 8),
        ],
        RotatedBox(quarterTurns: 2, child: QuantusIcon(QuantusIcons.caretDown, color: context.colorsV3.textMuted)),
      ],
    );
  }

  String _walletBalanceText(AppLocalizations l10n, WalletGroup wallet) {
    final balances = <AsyncValue<BigInt>>[
      for (final account in wallet.accounts) ref.watch(balanceProviderFamily(account.accountId)),
      if (wallet.encryptedAccount != null) ref.watch(encryptedBalanceProvider(wallet.walletIndex)),
      for (final multisig in wallet.multisigs) ref.watch(balanceProviderFamily(multisig.accountId)),
    ];
    if (balances.any((b) => b.isLoading)) return l10n.commonLoading;
    if (balances.any((b) => b.hasError)) return l10n.accountsSheetBalanceUnavailable;
    final total = balances.fold(BigInt.zero, (sum, b) => sum + (b.value ?? BigInt.zero));
    final formattingService = ref.watch(numberFormattingServiceProvider);
    return l10n.accountsSheetBalance(formattingService.formatBalance(total), AppConstants.tokenSymbol);
  }

  String _balanceText(AppLocalizations l10n, BaseAccount account) {
    final balanceAsync = isEncryptedAccount(account)
        ? ref.watch(encryptedBalanceProvider((account as Account).walletIndex))
        : ref.watch(balanceProviderFamily(account.accountId));
    final formattingService = ref.watch(numberFormattingServiceProvider);
    return balanceAsync.when(
      loading: () => l10n.commonLoading,
      error: (_, _) => l10n.accountsSheetBalanceUnavailable,
      data: (balance) => l10n.accountsSheetBalance(formattingService.formatBalance(balance), AppConstants.tokenSymbol),
    );
  }

  Widget _buildRegularRow(
    AppLocalizations l10n,
    Account account,
    String? activeAccountId,
    String? scrollTargetId, {
    bool embedded = false,
  }) {
    final isActive = account.accountId == activeAccountId;
    return AccountListRow(
      key: account.accountId == scrollTargetId ? _scrollTargetKey : null,
      isSelected: isActive,
      isHighlighted: account.accountId == _highlightAccountId,
      embedded: embedded,
      onTap: () => _switchAccount(RegularAccount(account)),
      leading: AccountBadge.account(account: account, isActive: true),
      title: account.name,
      subtitle: _balanceText(l10n, account),
      trailing: Builder(builder: (anchor) => KebabButton(onTap: () => _openAccountMenu(anchor, account))),
    );
  }

  Widget _buildEncryptedRow(
    AppLocalizations l10n,
    Account account,
    String? activeAccountId,
    String? scrollTargetId, {
    bool embedded = false,
  }) {
    return AccountListRow(
      key: account.accountId == scrollTargetId ? _scrollTargetKey : null,
      isSelected: account.accountId == activeAccountId,
      isHighlighted: account.accountId == _highlightAccountId,
      embedded: embedded,
      onTap: () => _switchAccount(RegularAccount(account)),
      leading: const EncryptedLockBadge(),
      title: account.name,
      subtitle: _balanceText(l10n, account),
      trailing: Builder(builder: (anchor) => KebabButton(onTap: () => _openAccountMenu(anchor, account))),
    );
  }

  Widget _buildMultisigRow(
    AppLocalizations l10n,
    MultisigAccount account,
    bool isActive,
    String? scrollTargetId, {
    bool embedded = false,
  }) {
    return AccountListRow(
      key: account.accountId == scrollTargetId ? _scrollTargetKey : null,
      isSelected: isActive,
      isHighlighted: account.accountId == _highlightAccountId,
      embedded: embedded,
      onTap: () => _switchAccount(MultisigDisplayAccount(account)),
      leading: AccountBadge(name: account.name, isActive: true),
      title: account.name,
      subtitle: _balanceText(l10n, account),
      tag: MultisigTag(label: l10n.multisigTag),
      trailing: Builder(builder: (anchor) => KebabButton(onTap: () => _openMultisigAccountMenu(anchor, account))),
    );
  }
}

class _ActiveWalletTag extends StatelessWidget {
  final String label;

  const _ActiveWalletTag({required this.label});

  @override
  Widget build(BuildContext context) {
    return QuantusBadge(label: label, tone: BadgeTone.flare);
  }
}
