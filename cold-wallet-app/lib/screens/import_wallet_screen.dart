import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/derivation_field.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/unlock_method_screen.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

/// Import Key: a recovery phrase and the account it should derive. Never
/// shows the phrase back; a valid phrase goes straight to the unlock method.
///
/// When [restoring] is given, the wallet's existing accounts are restored from
/// their recovery phrase after the OS removed the sealed signing key.
class ImportWalletScreen extends ConsumerStatefulWidget {
  final List<ColdAccount>? restoring;

  const ImportWalletScreen({super.key, this.restoring});

  @override
  ConsumerState<ImportWalletScreen> createState() => _ImportWalletScreenState();
}

class _ImportWalletScreenState extends ConsumerState<ImportWalletScreen> {
  final _controller = ObscuringTextEditingController();
  final _buttonKey = GlobalKey();
  bool _isLoading = false;
  String? _phraseError;
  String? _derivationError;
  ColdAccount? _account = ColdAccount(label: 'Main key', index: 0, scheme: ColdAccount.newAccountScheme);

  bool get _hasInput => _controller.text.trim().isNotEmpty;
  bool get _isRestoring => widget.restoring != null;

  Future<void> _import() async {
    final mnemonic = _controller.text.trim();

    if (!mnemonic.startsWith('//')) {
      final words = mnemonic.split(' ').where((w) => w.isNotEmpty).toList();
      if (words.length != 12 && words.length != 24) {
        setState(() => _phraseError = 'Recovery phrase must be 12 or 24 words');
        return;
      }
    }

    final List<ColdAccount> accounts;
    if (_isRestoring) {
      accounts = widget.restoring!;
    } else {
      final account = _account;
      if (account == null) {
        setState(() => _derivationError = 'Enter a valid account index or derivation path');
        return;
      }
      accounts = [account.withLabel('Main key')];
    }

    setState(() {
      _isLoading = true;
      _phraseError = null;
      _derivationError = null;
    });

    try {
      await ref.read(walletControllerProvider.notifier).checkPhrase(mnemonic, accounts);

      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => UnlockMethodScreen(mnemonic: mnemonic, accounts: accounts, restoring: _isRestoring),
        ),
      );
    } on KeyRefused catch (e) {
      if (mounted) setState(() => _phraseError = e.message);
    } catch (e) {
      debugPrint('Import rejected: $e');
      if (mounted) setState(() => _phraseError = 'Not a valid recovery phrase');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return ScaffoldBase(
      appBar: V2AppBar(title: _isRestoring ? 'Restore Key' : 'Import Key'),
      mainContent: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isRestoring
                    ? 'Enter the recovery phrase for this wallet to put its signing key back.'
                    : 'Restore an existing key with its 12 or 24 word recovery phrase.',
                style: text.body.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 16),
              QuantusSeedPhraseField(
                controller: _controller,
                hint: 'Type in or paste your recovery phrase. Separate words with spaces.',
                error: _phraseError,
                onChanged: (_) => setState(() => _phraseError = null),
                scrollToOnFocus: _buttonKey,
              ),
              if (!_isRestoring) ...[
                const SizedBox(height: 20),
                DerivationField(
                  onChanged: (a) => setState(() {
                    _account = a;
                    _derivationError = null;
                  }),
                ),
                if (_derivationError != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _derivationError!,
                    style: text.caption.copyWith(color: colors.semanticEmber),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          key: _buttonKey,
          label: _isRestoring ? 'Restore Key' : 'Import Key',
          padding: coldButtonPadding,
          onTap: _import,
          isLoading: _isLoading,
          isDisabled: !_hasInput,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
