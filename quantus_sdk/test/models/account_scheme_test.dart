import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

void main() {
  group('Account scheme serialization', () {
    test('legacy JSON without a scheme reads as ML-DSA-87 at the legacy path', () {
      final account = Account.fromJson({'walletIndex': 0, 'index': 0, 'name': 'Account 1', 'accountId': 'id'});
      expect(account.scheme, DilithiumScheme.mlDsa87);
      expect(account.derivationPath, HdWalletService.pathForIndex(0, DilithiumScheme.mlDsa87));
    });

    test('a local account round-trips its scheme and path', () {
      final account = Account(
        walletIndex: 1,
        index: 2,
        name: 'Account 3',
        accountId: 'id',
        scheme: DilithiumScheme.mlDsa65,
        derivationPath: HdWalletService.pathForIndex(2, DilithiumScheme.mlDsa65),
      );
      final restored = Account.fromJson(account.toJson());
      expect(restored.scheme, DilithiumScheme.mlDsa65);
      expect(restored.derivationPath, account.derivationPath);
    });

    test('keystone and encrypted accounts carry no scheme', () {
      for (final type in [AccountType.keystone, AccountType.encrypted]) {
        final account = Account(walletIndex: 0, index: 0, name: 'x', accountId: 'id', accountType: type);
        final restored = Account.fromJson(account.toJson());
        expect(restored.scheme, isNull);
        expect(restored.derivationPath, isNull);
      }
    });

    test('accounts sort current-scheme first, then by index, keyless last', () {
      Account local(int i, DilithiumScheme s) => Account(
        walletIndex: 0,
        index: i,
        name: 'a',
        accountId: '${s.storageName}_$i',
        scheme: s,
        derivationPath: HdWalletService.pathForIndex(i, s),
      );
      const keystone = Account(walletIndex: 0, index: 3, name: 'k', accountId: 'k', accountType: AccountType.keystone);
      final sorted = [
        local(1, DilithiumScheme.mlDsa87),
        keystone,
        local(0, DilithiumScheme.mlDsa65),
        local(0, DilithiumScheme.mlDsa87),
      ]..sort(Account.compare);
      expect(sorted.map((a) => a.accountId), ['ml-dsa-87_0', 'ml-dsa-87_1', 'ml-dsa-65_0', 'k']);
    });
  });

  group('tryFromStorageName', () {
    test('null is ML-DSA-87, each known name is its scheme, an unknown name is null', () {
      expect(DilithiumSchemeExtension.tryFromStorageName(null), DilithiumScheme.mlDsa87);
      for (final scheme in DilithiumScheme.values) {
        expect(DilithiumSchemeExtension.tryFromStorageName(scheme.storageName), scheme);
      }
      expect(DilithiumSchemeExtension.tryFromStorageName(_futureScheme), isNull);
    });
  });

  group('Account with a scheme this build does not know', () {
    const path = "m/44'/189189'/4'/0'/7'";
    Map<String, dynamic> stored({bool withPath = true}) => {
      'walletIndex': 1,
      'index': 4,
      'name': 'Account 5',
      'accountId': 'future-id',
      'accountType': 'local',
      'scheme': _futureScheme,
      if (withPath) 'derivationPath': path,
    };

    test('loads as unsupported with its address, name, index and stored path', () {
      final account = Account.fromJson(stored());
      expect(account.scheme, isNull);
      expect(account.unsupportedScheme, _futureScheme);
      expect(account.isSupported, isFalse);
      expect(account.walletIndex, 1);
      expect(account.index, 4);
      expect(account.name, 'Account 5');
      expect(account.accountId, 'future-id');
      expect(account.accountType, AccountType.local);
      expect(account.derivationPath, path);
    });

    test('loads without a stored path, with a null path', () {
      final account = Account.fromJson(stored(withPath: false));
      expect(account.unsupportedScheme, _futureScheme);
      expect(account.derivationPath, isNull);
    });

    test('writes its scheme name and path back unchanged', () {
      expect(Account.fromJson(stored()).toJson(), stored());
    });

    test('feeSizingScheme throws UnsupportedSchemeException', () {
      expect(
        () => Account.fromJson(stored()).feeSizingScheme,
        throwsA(isA<UnsupportedSchemeException>().having((e) => e.scheme, 'scheme', _futureScheme)),
      );
    });

    test('getKeypair throws UnsupportedSchemeException naming the account and the scheme', () async {
      await expectLater(
        Account.fromJson(stored()).getKeypair(),
        throwsA(
          isA<UnsupportedSchemeException>()
              .having((e) => e.accountId, 'accountId', 'future-id')
              .having((e) => e.scheme, 'scheme', _futureScheme),
        ),
      );
    });
  });

  group('Account fields this build does not know', () {
    test('round-trip for local, keystone and encrypted accounts and survive a rename', () {
      final cases = <Map<String, dynamic>>[
        {
          'walletIndex': 0,
          'index': 0,
          'name': 'Local',
          'accountId': 'l',
          'accountType': 'local',
          'scheme': 'ml-dsa-87',
          'derivationPath': HdWalletService.pathForIndex(0, DilithiumScheme.mlDsa87),
          'futureField': {'nested': 1},
        },
        {
          'walletIndex': 1,
          'index': 0,
          'name': 'Keystone',
          'accountId': 'k',
          'accountType': 'keystone',
          'futureField': 'x',
        },
        {
          'walletIndex': 0,
          'index': -1,
          'name': 'Encrypted',
          'accountId': 'e',
          'accountType': 'encrypted',
          'futureField': [1, 2],
        },
      ];
      for (final json in cases) {
        final account = Account.fromJson(json);
        expect(account.toJson(), json, reason: json['name'] as String);
        final renamed = account.copyWith(name: 'Renamed').toJson();
        expect(renamed, {...json, 'name': 'Renamed'}, reason: json['name'] as String);
      }
    });

    test('a known field wins over an unknown field with the same key on write', () {
      const account = Account(
        walletIndex: 0,
        index: 0,
        name: 'Real name',
        accountId: 'id',
        accountType: AccountType.keystone,
        unknownFields: {'name': 'Stale name', 'futureField': true},
      );
      expect(account.toJson()['name'], 'Real name');
      expect(account.toJson()['futureField'], isTrue);
    });
  });

  group('A keyless account with a stored scheme', () {
    test('a known scheme is kept in storage and not used', () {
      final json = {
        'walletIndex': 1,
        'index': 0,
        'name': 'Cold',
        'accountId': 'k',
        'accountType': 'keystone',
        'scheme': 'ml-dsa-65',
      };
      final account = Account.fromJson(json);
      expect(account.scheme, isNull);
      expect(account.isSupported, isTrue);
      expect(account.feeSizingScheme, DilithiumScheme.mlDsa87);
      expect(account.toJson(), json);
    });

    test('an unknown scheme makes it unsupported and round-trips', () {
      final json = {
        'walletIndex': 1,
        'index': 0,
        'name': 'Cold',
        'accountId': 'k',
        'accountType': 'keystone',
        'scheme': _futureScheme,
      };
      final account = Account.fromJson(json);
      expect(account.isSupported, isFalse);
      expect(account.unsupportedScheme, _futureScheme);
      expect(account.toJson(), json);
      expect(() => account.feeSizingScheme, throwsA(isA<UnsupportedSchemeException>()));
    });
  });
}

/// A scheme name no build knows yet.
const _futureScheme = 'future-scheme-1';
