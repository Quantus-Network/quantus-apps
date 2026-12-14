import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_cold_wallet/components/address_with_checkphrase.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/zk_providers.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

const _offline = 'Disconnect from the network to use your encrypted account.';

class ZkExportScreen extends ConsumerWidget {
  const ZkExportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.themeTextV3;
    final network = ref.watch(zkNetworkProvider);
    final start = ref.watch(zkStartProvider);
    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Encrypted account'),
      mainContent: ref.watch(isOnlineProvider)
          ? Text(_offline, style: text.body)
          : ListView(
              children: [
                Text('Share a viewing package', style: text.titleScreen),
                const SizedBox(height: 12),
                Text(
                  'Anyone with this QR can link deposits to this account and check covered spends. Share it only with your own phone.',
                  style: text.body,
                ),
                const SizedBox(height: 24),
                DropdownButton<String>(
                  value: network,
                  isExpanded: true,
                  items: [
                    for (final e in knownNetworks.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, style: text.body),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) ref.read(zkNetworkProvider.notifier).state = value;
                  },
                ),
                const SizedBox(height: 24),
                Text('First index on both branches', style: text.bodyEmphasis),
                Text(
                  'Start at 0 for a new pairing. To extend coverage, use the next index shown on your phone.',
                  style: text.caption,
                ),
                QuantusTextField(controller: start, keyboardType: TextInputType.number),
                for (final size in [20, 200]) ...[
                  const SizedBox(height: 16),
                  QuantusButton.simple(
                    label: 'Share $size receive + $size change',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _Output(action: (genesis: network, start: start.text, size: size)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class ZkReviewScreen extends ConsumerWidget {
  final ZkMessage request;
  const ZkReviewScreen({super.key, required this.request});

  String _tokens(int amount) => '${amount ~/ 100}.${(amount % 100).toString().padLeft(2, '0')} QTC';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.themeTextV3;
    final payment = request.kind == ZkKind.payment;
    final review = payment ? ref.watch(zkReviewProvider(request)) : null;
    final online = ref.watch(isOnlineProvider);
    final data = review?.value;
    return ScaffoldBase(
      appBar: V2AppBar(title: payment ? 'Review payment' : 'Share viewing data'),
      mainContent: ListView(
        children: [
          if (online) Text(_offline, style: text.body),
          Text(knownNetworks[request.genesis]!, style: text.headingRow),
          if (!payment) ...[
            Text(
              'This lets your phone identify spent deposits, including future payouts in these ranges. It cannot authorize a payment.',
              style: text.body,
            ),
            for (final range in request.ranges())
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  '${range.branch == 0 ? 'Receive' : 'Change'} #${range.index} · counts ${range.first}–${range.first + BigInt.from(range.count - 1)}',
                  style: text.bodyEmphasis,
                ),
              ),
          ] else if (review!.hasError)
            Text('Invalid payment or Merkle proof. Start a new request on your phone.', style: text.body)
          else if (data == null)
            const Center(child: Loader(size: 24))
          else ...[
            Text('Batch ${data.batch} of ${data.batches} · ${data.inputs} deposits', style: text.body),
            Text(_tokens(data.amount), style: text.titleHero),
            AddressWithCheckphrase(label: 'Recipient', address: AddressExtension.ss58AddressFromBytes(data.recipient)),
            Text('Volume fee  ${_tokens(data.fee.toInt())}', style: text.body),
            Text(
              'Change  ${_tokens(data.change)} ${data.changeIndex == null ? '' : '· change #${data.changeIndex}'}',
              style: text.body,
            ),
            Text('Rounding remainder reported by phone  ${data.remainder} base units', style: text.caption),
            Text(
              'Block #${data.height} supplied by phone. This device cannot check chain freshness. Anyone who copies the proof can submit this payment.',
              style: text.body,
            ),
          ],
          const SizedBox(height: 16),
          AddressWithCheckphrase(label: 'Encrypted account', address: request.account),
          Text('Request  ${request.fingerprint}', style: text.dataAddress),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: payment ? 'Approve and prove' : 'Share nullifiers',
          onTap: online || (payment && data == null)
              ? null
              : () => Navigator.push(context, MaterialPageRoute(builder: (_) => _Output(action: request))),
        ),
      ),
    );
  }
}

class _Output extends ConsumerWidget {
  final Object action;
  const _Output({required this.action});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.themeTextV3;
    final index = ref.watch(zkPageProvider(action));
    final online = ref.watch(isOnlineProvider);
    final output = ref.watch(zkOutputProvider(action));
    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Scan with your phone'),
      mainContent: online
          ? Text(_offline, style: text.body)
          : output.when(
              loading: () => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Center(child: Loader(size: 24)),
                  const SizedBox(height: 24),
                  Text(
                    'Preparing QR. Keep this screen open. Generating a payment proof can take several minutes.',
                    style: text.body,
                  ),
                ],
              ),
              error: (_, _) => Text(
                'Could not complete the request. Check the account, address range and device authentication.',
                style: text.body,
              ),
              data: (pages) {
                final page = pages[index];
                final parts = ref.watch(zkFramesProvider(page));
                return ListView(
                  children: [
                    Text('${knownNetworks[page.genesis]} · ${parts.length} frames', style: text.bodyEmphasis),
                    const SizedBox(height: 12),
                    Center(
                      child: AnimatedUrQr(parts: parts, fps: 10, size: MediaQuery.sizeOf(context).width * 0.86),
                    ),
                    const SizedBox(height: 16),
                    Text('Compare on your phone  ${page.fingerprint}', style: text.dataAddress),
                    if (pages.length > 1) ...[
                      Text('Page ${index + 1} of ${pages.length}', style: text.body),
                      Row(
                        children: [
                          TextButton(
                            onPressed: index == 0 ? null : () => ref.read(zkPageProvider(action).notifier).state--,
                            child: const Text('Previous'),
                          ),
                          TextButton(
                            onPressed: index + 1 == pages.length
                                ? null
                                : () => ref.read(zkPageProvider(action).notifier).state++,
                            child: const Text('Next'),
                          ),
                        ],
                      ),
                    ],
                    AddressWithCheckphrase(label: 'Encrypted account', address: page.account),
                    QuantusButton.simple(
                      label: 'Done',
                      onTap: () => Navigator.popUntil(context, (route) => route.isFirst),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
