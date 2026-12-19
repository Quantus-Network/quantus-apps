import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_entry.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_panel.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_row_view.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/swap/swap_row_view.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// What of the open account is still under way, in the phone's order, the
/// swaps from it first, as the phone pins them: a panel as tall as its rows,
/// up to [maxHeight], then scrolling. Scrolled
/// near its end, it asks for the next page, as Activity does: what is
/// scheduled comes a page at a time with what is settled.
class InProgressPanel extends ConsumerStatefulWidget {
  const InProgressPanel({
    super.key,
    required this.transactions,
    required this.maxHeight,
    this.swaps = const [],
    this.isFocused = false,
    this.rowsHaveKeys = true,
  });

  final List<TransactionEvent> transactions;
  final double maxHeight;

  /// The swaps followed from this account, newest first.
  final List<ActiveSwap> swaps;

  /// Whether the keys are in this panel, and whether they are in the lists.
  final bool isFocused;
  final bool rowsHaveKeys;

  @override
  ConsumerState<InProgressPanel> createState() => _InProgressPanelState();
}

class _InProgressPanelState extends ConsumerState<InProgressPanel> {
  late final _scroll = ScrollController()..addListener(_fetchNearEnd);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _fetchNearEnd() => fetchMoreActivityNear(ref, _scroll.position);

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: ref.watch(l10nProvider).desktopActivityInProgress,
      fillsHeight: false,
      isFocused: widget.isFocused,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight - Panel.headerHeight - 1),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final form = ActivityRowForm.of(constraints.maxWidth - 28);
            return ScrollEdgeFade(
              child: ListView(
                controller: _scroll,
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                children: [
                  for (final swap in widget.swaps)
                    SwapEntry(key: ValueKey(swap.id), swap: swap, form: form, hasFocus: widget.rowsHaveKeys),
                  for (final tx in widget.transactions)
                    ActivityEntry(key: ValueKey(tx.id), tx: tx, form: form, hasFocus: widget.rowsHaveKeys),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
