import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/provider_reader.dart';

/// What an amount of QTC, in the chain's smallest unit, is worth in the
/// chosen fiat currency, as said beside it: "≈ $104.70", or "< $0.01" for an
/// amount too small to reach the currency's smallest unit.
typedef FiatWorth = String Function(BigInt amount);

/// The worths at QTC's price as [read] has it now, in the fiat currency
/// chosen; null while QTC has no price. The worths keep that price: read
/// again for a newer one.
FiatWorth? fiatWorthWith(ProviderReader read, AppLocalizations l10n) {
  final rates = read(exchangeRateServiceProvider);
  if (!rates.hasTokenPrice) return null;
  final fiat = read(selectedFiatCurrencyProvider);
  final locale = read(localeNumberConfigProvider);
  String money(String canonical) => fiat.format(locale.localize(canonical));
  final smallest = money(fiat.decimals == 0 ? '1' : '0.${'0' * (fiat.decimals - 1)}1');

  return (amount) {
    final canonical = rates.tokenToFiat(amount, fiat, AppConstants.decimals).toStringAsFixed(fiat.decimals);
    final roundsToNothing = !canonical.contains(RegExp('[1-9]'));
    return amount > BigInt.zero && roundsToNothing
        ? l10n.desktopSendWorthBelow(smallest)
        : l10n.desktopSendWorth(money(canonical));
  };
}
