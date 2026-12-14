import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_cold_wallet/components/address_with_checkphrase.dart';
import 'package:quantus_cold_wallet/components/review_card.dart';
import 'package:quantus_cold_wallet/components/signing_refusal_view.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/components/ur_qr_panel.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/providers/zk_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _offlineNotice = 'Disconnect from the network to use your encrypted account.';
const _proofMinQrBytes = 800;

final _numberFormat = NumberFormattingService();

String _formatWormholeAmount(int scaledAmount) {
  final formatted = _numberFormat.formatBalance(
    wormholeTokenFromScaled(scaledAmount),
    smartDecimals: AppConstants.decimals,
  );
  return '$formatted ${AppConstants.tokenSymbol}';
}

/// Exports a viewing package (public addresses + N(0) nullifiers) for pairing
/// or extending an encrypted account on mobile.
class ZkExportScreen extends ConsumerStatefulWidget {
  const ZkExportScreen({super.key});

  @override
  ConsumerState<ZkExportScreen> createState() => _ZkExportScreenState();
}

class _ZkExportScreenState extends ConsumerState<ZkExportScreen> {
  final _startController = TextEditingController(text: '0');
  String _network = knownNetworks.keys.first;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _startController.dispose();
    super.dispose();
  }

  Future<void> _pickNetwork() async {
    final text = context.themeTextV3;
    final colors = context.colorsV3;
    final selected = await BottomSheetContainer.show<String>(
      context,
      builder: (ctx) => BottomSheetContainer(
        title: 'Network',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in knownNetworks.entries)
              InkWell(
                onTap: () => Navigator.pop(ctx, entry.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(entry.value, style: text.bodyEmphasis),
                      if (entry.key == _network) Icon(Icons.check, size: 18, color: colors.accentFlare),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) setState(() => _network = selected);
  }

  Future<void> _export(int size) async {
    if (_busy) return;
    if (ref.read(isOnlineProvider)) {
      setState(() => _error = _offlineNotice);
      return;
    }
    final start = int.tryParse(_startController.text.trim());
    if (start == null || start < 0 || start + size > (1 << 31)) {
      setState(() => _error = 'Enter a valid non-negative starting index.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(walletControllerProvider.notifier)
          .exportZkViewingPage(startReceive: start, receive: size, startChange: start, change: size);
      if (!mounted) return;
      final account = AddressExtension.ss58AddressFromBytes(data.sublist(0, 32));
      final body =
          (ZkWriter()
                ..u32(start)
                ..u16(size)
                ..u32(start)
                ..u16(size)
                ..bytes(data.sublist(32)))
              .takeBytes();
      final page = ZkMessage(ZkKind.view, _network, account, body);
      setState(() => _busy = false);
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ZkOutputScreen(pages: [page])));
    } on VaultAccessCancelled {
      if (mounted) setState(() => _error = 'Cancelled. Nothing was shared.');
    } on KeyRefused catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      quantusPrint('Viewing export failed (${e.runtimeType})');
      if (mounted) setState(() => _error = 'Could not prepare the viewing package. Try again.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final online = ref.watch(isOnlineProvider);

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Encrypted account'),
      mainContent: online
          ? const Center(
              child: QuantusBanner(tone: BannerTone.ember, message: _offlineNotice),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Share a viewing package', style: text.titleScreen),
                  const SizedBox(height: 12),
                  Text(
                    'Anyone with this QR can link deposits to this account and check covered spends. '
                    'Share it only with your own phone.',
                    style: text.body.copyWith(color: colors.textMuted),
                  ),
                  const SizedBox(height: 24),
                  ReviewCard(
                    child: InkWell(
                      onTap: _busy ? null : _pickNetwork,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Network', style: text.caption.copyWith(color: colors.textMuted)),
                              const SizedBox(height: 4),
                              Text(zkNetworkLabel(_network), style: text.bodyEmphasis),
                            ],
                          ),
                          Icon(Icons.chevron_right, color: colors.textMuted),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text('First index on both branches', style: text.bodyEmphasis),
                  const SizedBox(height: 4),
                  Text(
                    'Start at 0 for a new pairing. To extend coverage, enter the next index shown on your phone.',
                    style: text.caption.copyWith(color: colors.textMuted),
                  ),
                  const SizedBox(height: 8),
                  QuantusTextField(controller: _startController, keyboardType: TextInputType.number),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: text.caption.copyWith(color: colors.semanticEmber)),
                  ],
                  const SizedBox(height: 24),
                  for (final size in [20, 200]) ...[
                    QuantusButton.simple(
                      label: 'Share $size receive + $size change',
                      padding: coldButtonPadding,
                      isLoading: _busy,
                      onTap: _busy ? null : () => _export(size),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
    );
  }
}

/// Reviews a scanned viewing-sync or offline-payment request and, on approval,
/// derives nullifiers or generates the aggregated ZK proof.
class ZkReviewScreen extends ConsumerStatefulWidget {
  final ZkMessage request;

  const ZkReviewScreen({super.key, required this.request});

  @override
  ConsumerState<ZkReviewScreen> createState() => _ZkReviewScreenState();
}

class _ZkReviewScreenState extends ConsumerState<ZkReviewScreen> {
  bool _working = false;
  bool _outputShown = false;
  String? _error;

  bool get _isPayment => widget.request.kind == ZkKind.payment;

  Future<void> _approve() async {
    if (_working) return;
    if (ref.read(isOnlineProvider)) {
      setState(() => _error = _offlineNotice);
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });

    try {
      final wallet = ref.read(walletControllerProvider.notifier);
      final accountBytes = Uint8List.fromList(AddressExtension.accountIdFromSs58(widget.request.account));
      final List<ZkMessage> pages;

      if (_isPayment) {
        final dir = await CircuitManager.getCircuitDirectory();
        await CircuitManager().ensureAt(dir);
        if (!mounted || ref.read(isOnlineProvider)) {
          throw StateError(_offlineNotice);
        }
        final proof = await wallet.proveOfflinePayment(account: accountBytes, body: widget.request.body, binsDir: dir);
        pages = [widget.request.reply(ZkKind.proof, proof)];
      } else {
        final raw = await wallet.exportZkNullifiers(account: accountBytes, ranges: widget.request.ranges());
        pages = widget.request.replies(raw);
      }

      if (!mounted) return;
      setState(() {
        _working = false;
        _outputShown = true;
      });
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ZkOutputScreen(pages: pages)));
    } on VaultAccessCancelled {
      if (mounted) {
        setState(() {
          _working = false;
          _error = _isPayment ? 'Cancelled. Nothing was proved.' : 'Cancelled. Nothing was shared.';
        });
      }
    } on KeyRefused catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.message;
        });
      }
    } catch (e) {
      quantusPrint('Offline ZK approval failed (${e.runtimeType})');
      if (mounted) {
        setState(() {
          _working = false;
          _error = 'Could not complete the request. Check the account and try again.';
        });
      }
    }
  }

  void _reject() => Navigator.pushReplacement(
    context,
    MaterialPageRoute(builder: (_) => RejectedScreen(signatureShown: _outputShown)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final online = ref.watch(isOnlineProvider);
    final status = ref.watch(walletControllerProvider.select((s) => s.status));

    if (status == WalletStatus.keyLost) {
      return SigningRefusalView(
        appBarTitle: _isPayment ? 'Review payment' : 'Share viewing data',
        title: 'Signing key removed',
        message: 'This $deviceName no longer holds the signing key. Go back and restore it from your recovery phrase.',
        detail: AddressWithCheckphrase(label: 'Encrypted account', address: widget.request.account),
      );
    }

    final review = _isPayment ? ref.watch(zkReviewProvider(widget.request)) : null;
    if (_isPayment && review!.hasError) {
      return SigningRefusalView(
        appBarTitle: 'Review payment',
        title: 'Invalid payment request',
        message: 'The payment or Merkle proof could not be verified. Start a new request on your phone.',
        detail: Text('Request ${widget.request.fingerprint}', style: text.dataAddress),
      );
    }

    final data = review?.value;
    final networkName = zkNetworkLabel(widget.request.genesis);

    return ScaffoldBase(
      appBar: V2AppBar(title: _isPayment ? 'Review payment' : 'Share viewing data'),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StepHeader(
              step: 2,
              total: 3,
              title: "Check your phone's screen",
              subtitle: _isPayment
                  ? 'Before approving here, make sure your phone shows the exact amount, recipient, and batch.'
                  : 'Verify the requested ranges and fingerprint match your phone.',
            ),
            if (online) ...[
              const SizedBox(height: 16),
              const QuantusBanner(tone: BannerTone.ember, message: _offlineNotice),
            ],
            const SizedBox(height: 20),
            if (!_isPayment)
              ReviewCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('SHARE VIEWING DATA · $networkName', style: text.headingRow),
                    const SizedBox(height: 8),
                    Text(
                      'This lets your phone identify spent deposits, including future payouts in these ranges. '
                      'It cannot authorize a payment.',
                      style: text.body.copyWith(color: colors.textMuted),
                    ),
                    const SizedBox(height: 12),
                    for (final range in widget.request.ranges())
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${range.branch == 0 ? 'Receive' : 'Change'} #${range.index} · '
                          'counts ${range.first}–${range.first + BigInt.from(range.count - 1)}',
                          style: text.bodyEmphasis,
                        ),
                      ),
                  ],
                ),
              )
            else if (data == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: Loader(size: 24)),
              )
            else ...[
              ReviewCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('ENCRYPTED SEND · $networkName', style: text.titleScreen.copyWith(color: colors.accentFlare)),
                    const SizedBox(height: 8),
                    Text('Batch ${data.batch} of ${data.batches} · ${data.inputs} deposits', style: text.body),
                    const SizedBox(height: 12),
                    Text(_formatWormholeAmount(data.amount), style: text.titleHero),
                    const SizedBox(height: 16),
                    AddressWithCheckphrase(
                      label: 'Recipient',
                      address: AddressExtension.ss58AddressFromBytes(data.recipient),
                    ),
                    const SizedBox(height: 12),
                    Text('Volume fee  ${_formatWormholeAmount(data.fee.toInt())}', style: text.body),
                    const SizedBox(height: 4),
                    Text(
                      'Change  ${_formatWormholeAmount(data.change)}'
                      '${data.changeIndex == null ? '' : ' · change #${data.changeIndex}'}',
                      style: text.body,
                    ),
                    if (data.remainder > BigInt.zero) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Sub-quantum remainder reported by phone: ${data.remainder} base units',
                        style: text.caption.copyWith(color: colors.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              QuantusBanner(
                tone: BannerTone.ember,
                message:
                    'Block #${data.height} supplied by phone. This device cannot check chain freshness. '
                    'Anyone who copies the proof can submit this payment.',
              ),
            ],
            const SizedBox(height: 16),
            AddressWithCheckphrase(label: 'Encrypted account', address: widget.request.account),
            const SizedBox(height: 8),
            Text('Request  ${widget.request.fingerprint}', style: text.dataAddress.copyWith(color: colors.textMuted)),
            if (_working && _isPayment) ...[
              const SizedBox(height: 16),
              Text(
                'Generating payment proof. Keep this screen open — this can take several minutes.',
                style: text.caption.copyWith(color: colors.textMuted),
                textAlign: TextAlign.center,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: text.caption.copyWith(color: colors.semanticEmber),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 16),
          ],
        ),
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuantusButton.simple(
              label: _isPayment ? 'Approve and prove' : 'Share nullifiers',
              padding: coldButtonPadding,
              isLoading: _working,
              onTap: _working || online || (_isPayment && data == null) ? null : _approve,
            ),
            const SizedBox(height: 8),
            QuantusButton.simple(
              label: "It doesn't match",
              variant: ButtonVariant.underline,
              padding: const EdgeInsets.symmetric(vertical: 12),
              textStyle: text.bodyEmphasis.copyWith(color: colors.semanticEmber),
              onTap: _working ? null : _reject,
            ),
          ],
        ),
      ),
    );
  }
}

/// Step 3: displays one or more encoded [ZkMessage] pages through the shared
/// [UrQrPanel] (inheriting pause and FPS/density tuning controls).
class ZkOutputScreen extends ConsumerStatefulWidget {
  final List<ZkMessage> pages;

  const ZkOutputScreen({super.key, required this.pages});

  @override
  ConsumerState<ZkOutputScreen> createState() => _ZkOutputScreenState();
}

class _ZkOutputScreenState extends ConsumerState<ZkOutputScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final online = ref.watch(isOnlineProvider);
    final page = widget.pages[_index];
    final payload = UrPayload(page.encode(), minQrBytes: page.kind == ZkKind.proof ? _proofMinQrBytes : null);

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Scan with your phone'),
      mainContent: online
          ? const Center(
              child: QuantusBanner(tone: BannerTone.ember, message: _offlineNotice),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StepHeader(
                    step: 3,
                    total: 3,
                    title: page.kind == ZkKind.proof ? 'Show the payment proof' : 'Show the viewing QR',
                    subtitle: 'Hold your phone up to this screen. Compare the fingerprint below before confirming.',
                  ),
                  const SizedBox(height: 16),
                  Text(zkNetworkLabel(page.genesis), style: text.bodyEmphasis, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  UrQrPanel(payload: payload),
                  const SizedBox(height: 16),
                  Text('Fingerprint  ${page.fingerprint}', style: text.dataAddress, textAlign: TextAlign.center),
                  if (widget.pages.length > 1) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Page ${_index + 1} of ${widget.pages.length}',
                      style: text.bodyEmphasis,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: QuantusButton.simple(
                            label: 'Previous',
                            variant: ButtonVariant.underline,
                            onTap: _index == 0 ? null : () => setState(() => _index--),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: QuantusButton.simple(
                            label: 'Next',
                            variant: ButtonVariant.underline,
                            onTap: _index + 1 == widget.pages.length ? null : () => setState(() => _index++),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  AddressWithCheckphrase(label: 'Encrypted account', address: page.account),
                  if (page.kind == ZkKind.proof) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Anyone who copies this proof can submit the batch until the anchor expires.',
                      style: text.caption.copyWith(color: colors.textMuted),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: 'Done',
          padding: coldButtonPadding,
          onTap: () => Navigator.popUntil(context, (route) => route.isFirst),
        ),
      ),
    );
  }
}
