@Tags(['native'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:base_x/base_x.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_sdk/src/rust/frb_generated.dart';

/// `borsh(Payload)` of NEP-413 as near-api-js signs it in NEAR Signer's
/// tests: "Login to app" for app.near, nonce 0x01 * 32, callback
/// https://app.near/cb.
const messageVector =
    'DAAAAExvZ2luIHRvIGFwcAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBCAAAAGFwcC5uZWFyARMAAABodHRwczovL2FwcC5uZWFyL2Ni';

/// The NEP-366 tag and `borsh(DelegateAction)` from the same tests.
const delegateVector =
    'bgEAQA0AAABhbGljZS50ZXN0bmV0CwAAAGFwcC50ZXN0bmV0AgAAAAMFAAAAAAAAAAAAAAAAAAAAAgQAAABwaW5nAgAAAHt9AKByThgJAAAAAAAA'
    'AAAAAAAAAAAAAAAACQAAAAAAAADoAwAAAAAAAADFceM+LjbCxyjWF+p3qI4jIMhpfqyLRjrfwBKLloJcvw==';

const messageTag = [0x9d, 0x01, 0x00, 0x80];
const delegateTag = [0x6e, 0x01, 0x00, 0x40];

/// Just enough borsh to name [key] in a transaction and a delegate action.
class _Borsh {
  final _out = BytesBuilder();

  void u32(int v) => _out.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());

  void u64(int v) => _out.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());

  void string(String s) {
    final bytes = utf8.encode(s);
    u32(bytes.length);
    _out.add(bytes);
  }

  void mlDsa65Key(Uint8List key) {
    _out.addByte(2);
    _out.add(key);
  }

  /// One action: a transfer of 5 yoctoNEAR.
  void actions() {
    u32(1);
    _out.addByte(3);
    _out.add(Uint8List(16)..[0] = 5);
  }

  Uint8List take() => _out.takeBytes();
}

Uint8List transactionFor(Uint8List key) =>
    (_Borsh()
          ..string('alice.testnet')
          ..mlDsa65Key(key)
          ..u64(9)
          ..string('app.testnet')
          .._out.add(Uint8List(32))
          ..actions())
        .take();

Uint8List delegateFor(Uint8List key) =>
    (_Borsh()
          ..string('alice.testnet')
          ..string('app.testnet')
          ..actions()
          ..u64(9)
          ..u64(1000)
          ..mlDsa65Key(key))
        .take();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Keypair keypair;

  setUpAll(() async {
    await RustLib.init();
    keypair = HdWalletService().keyPairAtPath(
      'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
      "m/44'/397'/0'/0'/1'",
      DilithiumScheme.mlDsa65,
    );
  });

  bool verifies(Uint8List signed, List<int> signedBytes) => verifyNearSignature(
    publicKey: keypair.publicKey,
    transaction: signedBytes,
    signature: Uint8List.sublistView(signed, 0, 3309),
  );

  test('decodes the NEP-413 message near-api-js signs', () {
    final message = decodeNearMessage(payload: base64Decode(messageVector));

    expect(message.message, 'Login to app');
    expect(message.nonce, List.filled(32, 1));
    expect(message.recipient, 'app.near');
    expect(message.callbackUrl, 'https://app.near/cb');
    expect(hex.encode(message.hash), '9e796530c0abe0d425e1cec421c4dbab26b329272a5c8e91885e77a8432f8f16');
    expect(() => decodeNearMessage(payload: [1, 2, 3]), throwsA(isA<String>()));
  });

  test('decodes the NEP-366 delegate action near-api-js signs', () {
    final delegate = decodeNearDelegateAction(delegateAction: base64Decode(delegateVector).sublist(4));

    expect(delegate.signerId, 'alice.testnet');
    expect(delegate.receiverId, 'app.testnet');
    expect(delegate.nonce, BigInt.from(9));
    expect(delegate.maxBlockHeight, BigInt.from(1000));
    expect(delegate.blockHash, '');
    expect(delegate.publicKey, 'ed25519:EHk3HArKPRpX7564aTMD7VJdbQRoWA9JvJaEvbta2iSz');
    expect(delegate.signsWithMlDsa65, isFalse);
    expect(delegate.actions.map((a) => a.kind), [NearActionKind.transfer, NearActionKind.functionCall]);
    expect(hex.encode(delegate.hash), '7ac3bdaf8ddf66da749876087be8c82112e548d4796ede09d45ec9948ab75dd6');
    expect(decodeNearTransaction(transaction: transactionFor(keypair.publicKey)).maxBlockHeight, isNull);
  });

  test('signs a message under the NEP-413 tag, and as nothing else', () {
    final payload = base64Decode(messageVector);
    final signed = keypair.signNear(payload, kind: NearPayloadKind.message);

    expect(signed.length, 3309 + 1952);
    expect(signed.sublist(3309), keypair.publicKey);
    expect(verifies(signed, [...messageTag, ...payload]), isTrue);
    expect(verifies(signed, payload), isFalse, reason: 'never a signature over the bare bytes');
    expect(() => keypair.signNear(payload), throwsA(isA<String>()));
    expect(() => keypair.signNear(payload, kind: NearPayloadKind.delegateAction), throwsA(isA<String>()));
  });

  test('signs a delegate action under the NEP-366 tag, and only for the key it names', () {
    final delegate = delegateFor(keypair.publicKey);
    final signed = keypair.signNear(delegate, kind: NearPayloadKind.delegateAction);

    expect(verifies(signed, [...delegateTag, ...delegate]), isTrue);
    expect(verifies(signed, delegate), isFalse);
    expect(() => keypair.signNear(delegate), throwsA(isA<String>()));
    expect(
      () => keypair.signNear(base64Decode(delegateVector).sublist(4), kind: NearPayloadKind.delegateAction),
      throwsA(isA<String>()),
      reason: 'it names an ed25519 key',
    );
  });

  test('signs a transaction over its bare hash, as before', () {
    final transaction = transactionFor(keypair.publicKey);

    expect(verifies(keypair.signNear(transaction), transaction), isTrue);
    expect(verifies(signNearTransaction(keypair: keypair, transaction: transaction), transaction), isTrue);
    expect(() => keypair.signNear(transaction, kind: NearPayloadKind.delegateAction), throwsA(isA<String>()));
  });

  test('derives the universal account NEAR Signer derives for a key', () {
    // The pattern key of NEAR Signer's tests: byte i is i mod 251.
    final pattern = Uint8List.fromList([for (var i = 0; i < 1952; i++) i % 251]);
    expect(nearUniversalAccountId(publicKey: pattern), '0u5ywz5wh3sgdf205z3yw5x7fxb5bqessrs2d1431en7yz9w3r13g0');
    expect(() => nearUniversalAccountId(publicKey: Uint8List(32)), throwsA(isA<String>()));
  });

  test('decodes and signs the activation of the key\'s universal account', () {
    final account = nearUniversalAccountId(publicKey: keypair.publicKey);
    final handle = nearPublicKeyHandle(publicKey: keypair.publicKey);
    final stateInit = [
      0,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      3,
      ...BaseXCodec('123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz').decode(handle.split(':').last),
    ];
    final activation =
        (_Borsh()
              ..string(account)
              ..mlDsa65Key(keypair.publicKey)
              ..u64(1)
              ..string(account)
              .._out.add(Uint8List(32))
              ..u32(1)
              .._out.addByte(15)
              ..u32(stateInit.length)
              .._out.add(stateInit)
              .._out.add(Uint8List(16)))
            .take();

    final action = decodeNearTransaction(transaction: activation).actions.single;
    expect((action.kind, action.target, action.publicKey), (NearActionKind.universalStateInit, account, handle));
    expect(action.amount, BigInt.zero);
    expect(verifies(keypair.signNear(activation), activation), isTrue);
  });
}
