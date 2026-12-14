import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/debug/debug_near_payloads.dart';
import 'package:quantus_cold_wallet/services/near_display.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

NearTransaction _tx({
  String signer = 'alice.testnet',
  String receiver = 'bob.testnet',
  List<NearAction> actions = const [],
}) => NearTransaction(
  signerId: signer,
  publicKey: 'ml-dsa-65:abc',
  publicKeyBytes: Uint8List(1952),
  signsWithMlDsa65: true,
  nonce: BigInt.from(42),
  receiverId: receiver,
  blockHash: '3KLgJ',
  hash: Uint8List(32),
  actions: actions,
);

NearAction _action(NearActionKind kind, {bool fullAccess = false}) =>
    NearAction(kind: kind, fullAccess: fullAccess, methodNames: const []);

void main() {
  final near = BigInt.from(10).pow(24);

  group('NearDisplay.formatNear', () {
    test('keeps every significant decimal and drops trailing zeros', () {
      expect(NearDisplay.formatNear(near), '1');
      expect(NearDisplay.formatNear(near * BigInt.from(15) ~/ BigInt.from(10)), '1.5');
      expect(NearDisplay.formatNear(BigInt.one), '0.000000000000000000000001');
      expect(NearDisplay.formatNear(BigInt.zero), '0');
      expect(NearDisplay.formatNear(near * BigInt.from(1000000) + BigInt.from(10).pow(23)), '1000000.1');
    });
  });

  test('formatGas shows whole Tgas, otherwise raw gas', () {
    expect(NearDisplay.formatGas(BigInt.from(30) * BigInt.from(10).pow(12)), '30 Tgas');
    expect(NearDisplay.formatGas(BigInt.from(1234)), '1234 gas');
  });

  test('argsText pretty-prints JSON and falls back to hex', () {
    expect(NearDisplay.argsText(Uint8List.fromList(utf8.encode('{"a":1}'))), '{\n  "a": 1\n}');
    expect(NearDisplay.argsText(Uint8List.fromList([0xff, 0x01])), '0xff01');
    expect(NearDisplay.argsText(Uint8List(0)), '(none)');
  });

  test('text that could reorder or hide what is shown falls back to hex', () {
    expect(NearDisplay.safeText('ft_transfer'), 'ft_transfer');
    expect(NearDisplay.safeText('a\u202Eb'), '0x61e280ae62');
    expect(NearDisplay.safeText('a\u200Bb'), '0x61e2808b62');
    expect(NearDisplay.safeText('a\x1bb'), '0x611b62');
    // JSON strings carrying a bidi override are shown as the raw bytes.
    final args = Uint8List.fromList(utf8.encode('{"to":"bob\u202Eten.tset"}'));
    expect(NearDisplay.argsText(args), '0x${args.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');
    // Pretty-printed JSON keeps its newlines; escaped controls inside strings stay escaped.
    expect(NearDisplay.argsText(Uint8List.fromList(utf8.encode('{"a":"x\\ny"}'))), '{\n  "a": "x\\ny"\n}');
  });

  test('argsText keeps every numeric token exactly as the contract will read it', () {
    String shown(String json) => NearDisplay.argsText(Uint8List.fromList(utf8.encode(json)));
    // Beyond 2^53 and beyond double precision: a decode/encode round trip
    // would show 18446744073709552000.0 and 0.12345678901234568.
    expect(shown('{"amount":18446744073709551617}'), '{\n  "amount": 18446744073709551617\n}');
    expect(shown('{"limit":0.123456789012345678901234}'), '{\n  "limit": 0.123456789012345678901234\n}');
    expect(
      shown('{"e":1E+400,"n":-0,"s":"18446744073709551617"}'),
      contains('"e": 1E+400,\n  "n": -0,\n  "s": "18446744073709551617"'),
    );
    // Nesting, empty containers, and escapes inside strings survive untouched.
    expect(
      shown('{"a":[1,{"b":[]},{}],"c":"x{y}\\"z,:[]"}'),
      '{\n  "a": [\n    1,\n    {\n      "b": []\n    },\n    {}\n  ],\n  "c": "x{y}\\"z,:[]"\n}',
    );
    expect(shown(' [ 1 , 2 ] '), '[\n  1,\n  2\n]');
    expect(shown('"just a string"'), '"just a string"');
    expect(shown('{"a":1'), startsWith('0x'));
  });

  test('headline names a single action and counts several', () {
    expect(NearDisplay.headline(_tx(actions: [_action(NearActionKind.transfer)])), 'SEND');
    expect(
      NearDisplay.headline(_tx(actions: [_action(NearActionKind.addKey, fullAccess: true)])),
      'ADD FULL ACCESS KEY',
    );
    expect(NearDisplay.headline(_tx(actions: [_action(NearActionKind.addKey)])), 'ADD FUNCTION CALL KEY');
    expect(
      NearDisplay.headline(_tx(actions: [_action(NearActionKind.functionCall), _action(NearActionKind.transfer)])),
      '2 ACTIONS',
    );
  });

  test('account, key and code changes are dangerous; sends and calls are not', () {
    for (final kind in [
      NearActionKind.createAccount,
      NearActionKind.addKey,
      NearActionKind.deleteKey,
      NearActionKind.deleteAccount,
      NearActionKind.deployContract,
      NearActionKind.stake,
      NearActionKind.universalStateInit,
    ]) {
      expect(NearDisplay.isDangerous(_action(kind)), isTrue, reason: '$kind');
    }
    for (final kind in [NearActionKind.transfer, NearActionKind.functionCall]) {
      expect(NearDisplay.isDangerous(_action(kind)), isFalse, reason: '$kind');
    }
  });

  test('the account-change title names creation apart from control changes', () {
    expect(NearDisplay.accountChangeTitle(_tx()), isNull);
    expect(
      NearDisplay.accountChangeTitle(
        _tx(
          receiver: 'vault.alice.testnet',
          actions: [_action(NearActionKind.createAccount), _action(NearActionKind.transfer)],
        ),
      ),
      'This creates vault.alice.testnet',
    );
    expect(
      NearDisplay.accountChangeTitle(_tx(receiver: '0uabc', actions: [_action(NearActionKind.universalStateInit)])),
      'This creates 0uabc',
    );
    expect(
      NearDisplay.accountChangeTitle(
        _tx(
          receiver: 'vault.alice.testnet',
          actions: [_action(NearActionKind.createAccount), _action(NearActionKind.addKey)],
        ),
      ),
      'This changes control of vault.alice.testnet',
    );
    expect(
      NearDisplay.accountChangeTitle(_tx(actions: [_action(NearActionKind.deleteKey)])),
      'This changes control of bob.testnet',
    );
  });

  test('the network disclaimer attributes the label and names the network to confirm', () {
    final text = NearDisplay.networkDisclaimer('mainnet');
    expect(text, startsWith('Network as stated by the requesting wallet.'));
    expect(text, contains('do not name a network'));
    expect(text, endsWith('Confirm your hot wallet is on mainnet before signing.'));
  });

  group('NearDisplay.networkMismatch', () {
    test('is silent when names use the labelled network\'s suffix', () {
      expect(NearDisplay.networkMismatch(_tx(), 'testnet'), isNull);
      expect(NearDisplay.networkMismatch(_tx(signer: 'alice.near', receiver: 'bob.near'), 'mainnet'), isNull);
    });

    test('never flags accounts whose names carry no network convention', () {
      // Top-level accounts exist on every network and are created by the registrar.
      expect(NearDisplay.networkMismatch(_tx(signer: 'near', receiver: 'alice.near'), 'mainnet'), isNull);
      expect(NearDisplay.networkMismatch(_tx(signer: 'registrar', receiver: 'com'), 'testnet'), isNull);
      // NEAR-implicit, ETH-implicit and NEAR-deterministic account IDs.
      expect(NearDisplay.networkMismatch(_tx(signer: 'a' * 64, receiver: '0x${'b' * 40}'), 'mainnet'), isNull);
      expect(NearDisplay.networkMismatch(_tx(signer: '0s${'c' * 40}', receiver: 'a' * 64), 'testnet'), isNull);
      // Other sub-account hierarchies (e.g. .com, .aurora, .tg) say nothing about the network.
      expect(NearDisplay.networkMismatch(_tx(signer: 'alice.aurora', receiver: 'bob.tg'), 'mainnet'), isNull);
      expect(NearDisplay.networkMismatch(_tx(signer: 'alice.aurora', receiver: 'bob.tg'), 'testnet'), isNull);
    });

    test('rejects a label the request envelope should never have let through', () {
      expect(() => NearDisplay.networkMismatch(_tx(), 'localnet'), throwsArgumentError);
      expect(() => NearDisplay.networkMismatch(_tx(), 'testnet '), throwsArgumentError);
    });

    test('names each account that uses the other network\'s suffix, as a hint', () {
      final both = NearDisplay.networkMismatch(_tx(), 'mainnet')!;
      expect(both, contains('The requesting wallet labelled this mainnet'));
      expect(both, contains('alice.testnet and bob.testnet end in .testnet, the name usually used on testnet'));
      expect(both, contains('Account names do not prove a network'));
      expect(
        NearDisplay.networkMismatch(_tx(signer: 'alice.near'), 'mainnet'),
        contains('bob.testnet ends in .testnet'),
      );
      expect(
        NearDisplay.networkMismatch(_tx(signer: 'alice.near', receiver: 'bob.testnet'), 'testnet'),
        contains('alice.near ends in .near, the name usually used on mainnet'),
      );
    });
  });

  test('debug borsh writer reproduces the near-cli-rs transfer vector byte for byte', () {
    // near-cli-rs 0.30.1 `sign-later` for alice.testnet -> bob.testnet, 1 NEAR,
    // ed25519 key 0x11*32, nonce 42, block hash 0x22*32.
    const golden =
        'DQAAAGFsaWNlLnRlc3RuZXQAEREREREREREREREREREREREREREREREREREREREREREqAAAAAAAAAAsAAABib2IudGVzdG5ldCIiIiIiIiIi'
        'IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiAQAAAAMAAACh7czOG8LTAAAAAAAA';
    final sample = DebugNearPayloads.samples(null).singleWhere((c) => c.label.startsWith('signed by an ed25519'));
    expect(base64Encode(sample.request.transaction), golden);
  });

  group('NEAR Signer debug samples', () {
    Uint8List sample(String label) =>
        DebugNearPayloads.nearSignerSamples(null).singleWhere((c) => c.label.contains(label)).scan.message;

    Future<String> hashOf(List<int> tag, List<int> payload) async =>
        NearDisplay.base58(Uint8List.fromList((await Sha256().hash([...tag, ...payload])).bytes));

    test('the login message is the NEP-413 payload near-api-js signs, byte for byte', () async {
      // "Login to app" for app.near, nonce 0x01 * 32, callback https://app.near/cb.
      const golden =
          'DAAAAExvZ2luIHRvIGFwcAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBCAAAAGFwcC5uZWFyARMAAABodHRwczovL2FwcC5uZWFyL2Ni';
      final message = sample('login message');
      expect(message.sublist(0, 21), [0x47, ...hex.decode('8000002c8000018d800000008000000080000001')]);
      expect(base64Encode(message.sublist(21)), golden);
      expect(
        await hashOf([0x9d, 0x01, 0x00, 0x80], message.sublist(21)),
        'BfcnB2cxyP8wZCuVKxb2LosCTijeexZJxREwbYvdf6L5',
        reason: 'the hash near-api-js signs, as the review prints it under Advanced',
      );
    });

    test('the ed25519 delegate action is the one near-api-js signs, byte for byte', () async {
      // alice.testnet to app.testnet: 5 yocto and ping({}), nonce 9, valid until block 1000. The NEP-366 tag is
      // hashed in front of it and is not part of the request.
      const golden =
          'bgEAQA0AAABhbGljZS50ZXN0bmV0CwAAAGFwcC50ZXN0bmV0AgAAAAMFAAAAAAAAAAAAAAAAAAAAAgQAAABwaW5nAgAAAHt9AKByThgJAAAAAAAA'
          'AAAAAAAAAAAAAAAACQAAAAAAAADoAwAAAAAAAADFceM+LjbCxyjWF+p3qI4jIMhpfqyLRjrfwBKLloJcvw==';
      final message = sample('signed by an ed25519 key');
      expect(message[0], 0x48);
      expect(base64Encode([0x6e, 0x01, 0x00, 0x40, ...message.sublist(21)]), golden);
      expect(
        await hashOf([0x6e, 0x01, 0x00, 0x40], message.sublist(21)),
        '9GDrVvJHGh8uPDTaYiUyQEHqKEv37iDaVHNdkaezaQ13',
      );
    });

    test('each is the request its label says', () {
      String kindOf(DebugNearSignerCall call) {
        try {
          return NearSignerRequest.parse(call.scan.message, sessionId: call.scan.sessionId).kind.name;
        } on NearSignerRefused catch (refused) {
          return refused.status.name;
        }
      }

      expect(DebugNearPayloads.nearSignerSamples(null).map(kindOf), [
        'message',
        'message',
        'delegateAction',
        'transaction',
        'publicKey',
        'delegateAction',
        'unknownInstruction',
        'message',
      ]);
    });
  });

  group('a value too long for the screen', () {
    NearAction call(int length) => NearAction(
      kind: NearActionKind.functionCall,
      args: Uint8List(length),
      fullAccess: false,
      methodNames: const [],
    );

    test('is shown whole up to the limit, with no note', () {
      expect(NearDisplay.maxShownBytes, 16000);
      expect(NearDisplay.cutNote(16000), isNull);
      expect(NearDisplay.hexText(Uint8List.fromList([1, 0xAB])), '0x01ab');
      expect(NearDisplay.showsAllOf(_tx(actions: [call(16000), _action(NearActionKind.transfer)])), isTrue);
    });

    test('is cut at the limit and says that the signature covers the rest', () {
      final note = NearDisplay.cutNote(16001)!;
      expect(note, startsWith('Only the first 16000 of 16001 bytes are shown.'));
      expect(note, contains('The signature covers all of them'));
      expect(note, contains('hash under Advanced'));

      final shown = NearDisplay.hexText(Uint8List(16001));
      expect(shown.length, 2 + 2 * 16000 + 1);
      expect(shown, endsWith('00…'));
      expect(NearDisplay.showsAllOf(_tx(actions: [call(16000), call(16001)])), isFalse);
    });

    test('starts as the text it starts with, or as hex', () {
      final json = Uint8List.fromList(utf8.encode('{"memo":"${'a' * 20000}"}'));
      final shown = NearDisplay.argsText(json);
      expect(shown, startsWith('{"memo":"aaa'));
      expect(shown, endsWith('a…'));
      expect(shown.length, 16001);

      final binary = Uint8List(20000)..fillRange(0, 20000, 0xFF);
      expect(NearDisplay.argsText(binary), startsWith('0xffff'));
      expect(NearDisplay.argsText(binary), endsWith('ff…'));
      expect(NearDisplay.argsText(binary).length, 2 + 2 * 16000 + 1);
    });

    test('is never cut inside a character', () {
      // "é" takes two bytes, and the limit falls between them.
      expect(NearDisplay.messageText('${'a' * 15999}é${'b' * 100}'), '${'a' * 15999}…');
    });

    test('is shown as hex when the part shown could reorder or hide itself', () {
      final shown = NearDisplay.messageText('\u202E${'a' * 20000}');
      expect(shown, startsWith('0xe280ae6161'));
      expect(shown, endsWith('…'));
    });
  });

  group('NearDisplay.messageText', () {
    test('shows plain text as written and lays JSON out', () {
      expect(NearDisplay.messageText('Login to app'), 'Login to app');
      expect(NearDisplay.messageText('two\nlines'), 'two\nlines');
      expect(
        NearDisplay.messageText('{"amount":"1000000","to":"bob.near"}'),
        '{\n  "amount": "1000000",\n  "to": "bob.near"\n}',
      );
    });

    test('keeps every JSON number exactly as it was written', () {
      expect(
        NearDisplay.messageText('{"amount":100000000000000000000000001}'),
        '{\n  "amount": 100000000000000000000000001\n}',
      );
    });

    test('shows text that could reorder or hide what is shown as hex', () {
      expect(NearDisplay.messageText('a\u0000b'), '0x610062');
      expect(NearDisplay.messageText('pay bob\u202Ebob yap'), startsWith('0x70617920626f62e280ae'));
      expect(NearDisplay.messageText('{"to":"bob​.near"}'), startsWith('0x7b22746f223a22626f62e2808b'));
    });
  });

  test('a hash is printed the way NEAR tools print it', () {
    expect(NearDisplay.base58(Uint8List.fromList(utf8.encode('hello world'))), 'StV1DL6CwTryKyV');
    expect(NearDisplay.base58(Uint8List(32)), '1' * 32);
  });

  test('the network disclaimer says so when the request names no network', () {
    final text = NearDisplay.networkDisclaimer(null);
    expect(text, startsWith('The request names no network'));
    expect(text, endsWith('Confirm which network your computer is on before signing.'));
  });
}
