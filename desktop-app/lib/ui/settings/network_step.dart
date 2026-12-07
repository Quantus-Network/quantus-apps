import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/services/app_relaunch.dart';
import 'package:quantus_desktop_wallet/services/background_mode.dart';
import 'package:quantus_desktop_wallet/services/network_probe.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/components/segmented_control.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/send/send_form_parts.dart';
import 'package:quantus_desktop_wallet/ui/send/send_styles.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_caution.dart';
import 'package:quantus_desktop_wallet/utils/network_urls.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// The name [kind] goes by in the segments, the Settings row and the footer.
String networkKindName(AppLocalizations l10n, NetworkKind kind) => switch (kind) {
  NetworkKind.mainnet => l10n.desktopFooterMainnet,
  NetworkKind.testnet => l10n.desktopFooterTestnet,
  NetworkKind.custom => l10n.desktopNetworkCustom,
};

/// The Network step of Settings: the network the app runs on, and the others
/// it can be relaunched on. Mainnet and Testnet list their nodes and indexer;
/// Custom takes one node and one indexer, which are asked before the app
/// relaunches on them; when the app runs on a custom network, its node and
/// indexer are asked as the step opens.
///
/// Nothing changes until Relaunch is pressed: the choice is then stored and
/// the app starts again on it. It is not offered for the network in use, nor
/// while something is under way that a relaunch would cut short.
class NetworkStep extends ConsumerStatefulWidget {
  const NetworkStep({super.key, required this.onCancel});

  final VoidCallback onCancel;

  static const segmentsKey = Key('network-segments');
  static const linesKey = Key('network-lines');
  static const rpcFieldKey = Key('network-rpc-url');
  static const indexerFieldKey = Key('network-indexer-url');
  static const cancelKey = Key('network-cancel');
  static const relaunchKey = Key('network-relaunch');

  /// A custom network's fields show these until one is typed.
  static const rpcHint = 'http://127.0.0.1:9944';
  static const indexerHint = 'http://127.0.0.1:4350/v1/graphql';

  @override
  ConsumerState<NetworkStep> createState() => _NetworkStepState();
}

class _NetworkStepState extends ConsumerState<NetworkStep> {
  late NetworkKind _shown;

  late final TextEditingController _rpc;
  late final TextEditingController _indexer;
  final _rpcFocus = FocusNode();
  final _indexerFocus = FocusNode();

  bool _isRpcRefused = false;
  bool _isIndexerRefused = false;

  /// How asking the typed network went, with the network that was asked;
  /// null until it is, and again once a URL is changed.
  ({CustomNetwork network, NetworkCheck check})? _checked;

  /// Whether the custom network in use is being asked, as the step opened.
  bool _isCheckingInUse = false;

  /// Counts the checks begun and the URL changes made, so that an answer
  /// for URLs no longer typed is not shown.
  int _round = 0;

  bool _isBusy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    final inUse = ref.read(networkInUseProvider);
    _shown = inUse.kind;
    // The custom network last entered, whichever network was then chosen.
    final custom = ref.read(networkSettingsProvider).custom;
    _rpc = TextEditingController(text: custom?.rpcUrl);
    _indexer = TextEditingController(text: custom?.indexerUrl);
    // Only when the fields show it: after a relaunch that failed they show
    // the custom network saved for the next launch instead.
    if (inUse.kind == NetworkKind.custom && custom == inUse.custom) _checkInUse(inUse.custom!);
  }

  /// Asks the custom network the app runs on, so its lines say how it
  /// answers rather than "not checked". Nothing is locked meanwhile.
  Future<void> _checkInUse(CustomNetwork network) async {
    final round = ++_round;
    _isCheckingInUse = true;
    final check = await ref.read(networkProbeProvider).check(network);
    if (!mounted || round != _round) return;
    setState(() {
      _isCheckingInUse = false;
      _checked = (network: network, check: check);
    });
  }

  /// A URL was changed: what was asked of the ones before no longer holds.
  void _forgetCheck() {
    _round++;
    _isCheckingInUse = false;
    _checked = null;
  }

  @override
  void dispose() {
    _rpc.dispose();
    _indexer.dispose();
    _rpcFocus.dispose();
    _indexerFocus.dispose();
    super.dispose();
  }

  /// The custom network as typed, without the spaces around its URLs.
  CustomNetwork get _typed => CustomNetwork(rpcUrl: _rpc.text.trim(), indexerUrl: _indexer.text.trim());

  /// Whether the app already runs on the network shown.
  bool get _isShownInUse {
    final inUse = ref.read(networkInUseProvider);
    return inUse.kind == _shown && (_shown != NetworkKind.custom || inUse.custom == _typed);
  }

  void _show(NetworkKind kind) => setState(() {
    _shown = kind;
    _failure = null;
  });

  Future<void> _relaunch() async {
    final l10n = ref.read(l10nProvider);
    final kind = _shown;
    final custom = kind == NetworkKind.custom ? _typed : null;
    if (custom != null) {
      final isRpcRefused = !isNetworkUrl(custom.rpcUrl);
      final isIndexerRefused = !isNetworkUrl(custom.indexerUrl);
      setState(() {
        _isRpcRefused = isRpcRefused;
        _isIndexerRefused = isIndexerRefused;
        _failure = null;
      });
      if (isRpcRefused || isIndexerRefused) return;
    }

    setState(() {
      _forgetCheck();
      _isBusy = true;
      _failure = null;
    });
    if (custom != null) {
      final check = await ref.read(networkProbeProvider).check(custom);
      if (!mounted) return;
      setState(() {
        _checked = (network: custom, check: check);
        _isBusy = check.passed;
      });
      if (!check.passed) return;
    }

    try {
      await ref.read(networkSettingsProvider.notifier).choose(kind, custom: custom);
    } catch (e) {
      quantusPrint('Storing the chosen network failed: $e');
      if (mounted) {
        setState(() {
          _isBusy = false;
          _failure = l10n.desktopNetworkSaveFailed('$e');
        });
      }
      return;
    }
    try {
      await ref.read(appRelaunchProvider)();
    } catch (e) {
      quantusPrint('The app could not relaunch itself: $e');
      if (mounted) {
        setState(() {
          _isBusy = false;
          _failure = l10n.desktopNetworkRelaunchFailed(networkKindName(l10n, kind));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final inUse = ref.watch(networkInUseProvider);
    final workUnderWay = ref.watch(pendingWorkProvider);
    final isShownInUse = _isShownInUse;
    final stateLine = _Line(
      l10n.desktopNetworkLineState,
      isShownInUse ? l10n.desktopNetworkInUse : l10n.desktopNetworkNotInUse(networkKindName(l10n, inUse.kind)),
      color: isShownInUse ? context.colorsV3.semanticSage : context.colorsV3.textMuted,
    );

    return ScrollEdgeFade(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedControl<NetworkKind>(
              key: NetworkStep.segmentsKey,
              label: l10n.desktopNetworkTitle,
              segments: [for (final kind in NetworkKind.values) (kind, networkKindName(l10n, kind))],
              value: _shown,
              onChanged: _isBusy ? null : _show,
            ),
            if (_shown == NetworkKind.custom) ...[
              const SizedBox(height: 6),
              SendFieldLabel(label: l10n.desktopNetworkRpcUrl),
              SendField(
                key: NetworkStep.rpcFieldKey,
                controller: _rpc,
                focusNode: _rpcFocus,
                hint: NetworkStep.rpcHint,
                style: context.sendMono(context.colorsV3.textContent),
                enabled: !_isBusy,
                error: _isRpcRefused ? l10n.desktopNetworkRpcUrlInvalid : null,
                onChanged: (_) => setState(() {
                  _isRpcRefused = false;
                  _forgetCheck();
                }),
              ),
              const SizedBox(height: 10),
              SendFieldLabel(label: l10n.desktopNetworkIndexerUrl),
              SendField(
                key: NetworkStep.indexerFieldKey,
                controller: _indexer,
                focusNode: _indexerFocus,
                hint: NetworkStep.indexerHint,
                style: context.sendMono(context.colorsV3.textContent),
                enabled: !_isBusy,
                error: _isIndexerRefused ? l10n.desktopNetworkIndexerUrlInvalid : null,
                onChanged: (_) => setState(() {
                  _isIndexerRefused = false;
                  _forgetCheck();
                }),
              ),
            ],
            const SizedBox(height: 12),
            _Lines(
              key: NetworkStep.linesKey,
              lines: switch (_shown) {
                NetworkKind.mainnet => [
                  _Line(l10n.desktopNetworkLineNetwork, l10n.desktopFooterMainnet),
                  ..._endpointLines(l10n, AppConstants.mainnetRpcEndpoints, AppConstants.mainnetGraphQlEndpoints),
                  stateLine,
                ],
                NetworkKind.testnet => [
                  _Line(l10n.desktopNetworkLineNetwork, l10n.desktopNetworkTestnetName),
                  ..._endpointLines(l10n, AppConstants.testnetRpcEndpoints, AppConstants.testnetGraphQlEndpoints),
                  stateLine,
                ],
                NetworkKind.custom => [..._checkLines(context, l10n), stateLine],
              },
            ),
            const SizedBox(height: 14),
            Text(l10n.desktopNetworkRelaunchNote, style: context.sendBody()),
            if (workUnderWay) ...[
              const SizedBox(height: 12),
              NoticeBox(
                tone: context.colorsV3.semanticSand,
                child: Text(l10n.desktopNetworkBusy, style: context.sendBody(color: context.colorsV3.textContent)),
              ),
            ],
            const SizedBox(height: 22),
            SettingsStepFooter(
              error: _failure,
              buttons: [
                SheetButton(
                  key: NetworkStep.cancelKey,
                  label: l10n.commonCancel,
                  kind: SheetButtonKind.secondary,
                  onTap: widget.onCancel,
                ),
                SheetButton(
                  key: NetworkStep.relaunchKey,
                  label: isShownInUse
                      ? l10n.desktopNetworkRelaunch
                      : l10n.desktopNetworkRelaunchOn(networkKindName(l10n, _shown)),
                  isDisabled: isShownInUse || workUnderWay,
                  isLoading: _isBusy,
                  onTap: _relaunch,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// A built-in network's nodes, the first one labelled, then its indexers.
  List<_Line> _endpointLines(AppLocalizations l10n, List<String> rpc, List<String> indexers) => [
    for (final (index, url) in rpc.indexed) _Line(index == 0 ? l10n.desktopNetworkLineRpc : '', url),
    for (final (index, url) in indexers.indexed) _Line(index == 0 ? l10n.desktopNetworkLineIndexer : '', url),
  ];

  /// How the typed network's node and indexer answered, or that they have
  /// not been asked.
  List<_Line> _checkLines(BuildContext context, AppLocalizations l10n) {
    final colors = context.colorsV3;
    final notChecked = (l10n.desktopNetworkNotChecked, colors.textMuted);
    final failed = colors.semanticEmber;
    final passed = colors.semanticSage;

    final ((rpcText, rpcColor), (indexerText, indexerColor)) = switch (_checked) {
      _ when (_isBusy || _isCheckingInUse) && _checked == null => (
        (l10n.desktopNetworkChecking, colors.textMuted),
        (l10n.desktopNetworkChecking, colors.textMuted),
      ),
      null => (notChecked, notChecked),
      (:final network, :final check) => (
        switch (check.node) {
          null => (l10n.desktopNetworkCheckNoAnswer(networkHostAndPort(network.rpcUrl)), failed),
          final node => (
            l10n.desktopNetworkCheckNode(
              node.chain,
              ref.read(numberFormattingServiceProvider).formatInteger(node.block),
            ),
            passed,
          ),
        },
        switch (check.indexerAnswers) {
          null => notChecked,
          true => (l10n.desktopNetworkCheckIndexer, passed),
          false => (l10n.desktopNetworkCheckNoAnswer(networkHostAndPort(network.indexerUrl)), failed),
        },
      ),
    };
    return [
      _Line(l10n.desktopNetworkLineRpc, rpcText, color: rpcColor),
      _Line(l10n.desktopNetworkLineIndexer, indexerText, color: indexerColor),
    ];
  }
}

/// One line of [_Lines]: a label in capitals, then what it names.
class _Line {
  const _Line(this.label, this.value, {this.color});

  final String label;
  final String value;

  /// The value's colour; the content colour unless given.
  final Color? color;
}

/// A dark box of terminal-style lines, each a label and its value.
class _Lines extends StatelessWidget {
  const _Lines({super.key, required this.lines});

  final List<_Line> lines;

  static const double _labelWidth = 84;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.bgVoid,
        borderRadius: context.radiusV3.smBorder,
        border: Border.all(color: colors.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          for (final line in lines)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _labelWidth,
                  child: Text(line.label, style: context.sendMono(colors.textMuted2)),
                ),
                Expanded(child: Text(line.value, style: context.sendMono(line.color ?? colors.textContent))),
              ],
            ),
        ],
      ),
    );
  }
}
