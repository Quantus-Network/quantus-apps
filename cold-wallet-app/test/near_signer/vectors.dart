import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';

Uint8List hexBytes(String text) => Uint8List.fromList(hex.decode(text));

/// The same bytes for the same [seed], so a failing transfer can be replayed.
Uint8List randomBytes(int count, {int seed = 7}) {
  final out = Uint8List(count);
  var x = seed;
  for (var i = 0; i < count; i++) {
    x = (x * 1103515245 + 12345) & 0xFFFFFFFF;
    out[i] = x >> 24;
  }
  return out;
}

/// Shows [sender]'s frames from sequence [from] to a new receiver, dropping
/// the share [loss] of them, until the message is whole. Returns it with the
/// number of frames that got through.
(Uint8List, int) transfer(NearSignerSender sender, {int from = 0, double loss = 0}) {
  final receiver = NearSignerReceiver();
  var x = 99;
  var frames = 0;
  for (var sequence = from; ; sequence++) {
    x = (x * 1103515245 + 12345) & 0xFFFFFFFF;
    if (x / 0x100000000 < loss) continue;
    frames++;
    final outcome = receiver.receive(sender.frame(sequence).text);
    if (outcome is ReceiveInvalid) throw StateError(outcome.reason);
    if (outcome is ReceiveComplete) return (outcome.message, frames);
    if (frames > 20 * sender.fragmentCount + 100) throw StateError('The transfer did not complete');
  }
}

/// The path NEAR's Ledger app uses first, m/44'/397'/0'/0'/1', as a request
/// carries it.
final ledgerPath = hexBytes('8000002c8000018d800000008000000080000001');

/// Raw DEFLATE of "hello hello hello hello hello!" (Python zlib, level 9).
final helloDeflated = hexBytes('cb48cdc9c957c8c04e2a0200');
const helloText = 'hello hello hello hello hello!';

/// One stored block holding the bytes 0 to 99.
final storedDeflated = hexBytes(
  '0164009bff000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f3031'
  '32333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f60616263',
);

/// 1 261 bytes of dynamic Huffman codes and long matches that inflate to
/// [repetitiveData].
final dynamicDeflated = hexBytes(
  'eddcfd53137400c7f1c2158328d9060b1c205d5e070868ebe241252e1d4486440f1ec8d2e1b8054eb1a5f3044484d3dbc01b0881804b3de1f200dd021c02370c0df00866e010c6a1b0112128dc698283413cf483df3fa1dfbe9fbfe175ef5fdfc30cc9b5f55acf84878f353c2f1147967e68d979d5bd36d193a169f0b4db18997674cb8c45f46b13738ff159a8b321eafccd7b79beacd5371bc581966d0b1f2f7f51e2d3ed9029d0d9ed2b15e9a65235fd0139870fd48e4e28a32f3226fb82f6fa27764dbd4c9f535c992efe605ccc1e78dba03bee2a956e49d1173c9233232fcff6e81c6df747525a6ca2c50d337d4b6eca7fbf53ea1b42f8577fe6853967cea7994e8da5da5845be59c5e70decbb713d092ffab96e83eeb718c2ac0b921795253f76f869a435211dc73ab5fc10bbf56f6cf5bfb06e69dad5dc9ba21fcdbc65f22ae3a9dfbad45a96f4e0a7a55a4ba5aaecfd08f1f488bd44b61a9f27ed9def7e16eef174dc31e5b1b9383fe4e2c9df06850efd93631f09c277aa3a2a0a4dcdcdc3fb45c6029fd63def5c8be5c59e9506f94ec82cbb8feb8705a93b5a6a98ef9aeecc9d60ee970d0574b18f083764b58d3dacbfc1b8ec9d2d0f56ff50e83412b8ef88d521aa31de58f6b45d557ff8c1085b20e63bb954d5862f3a994d9c1e8ec21077e5b37161ab31a221682077a5efb54f6794f56b4f8be412bd4f24f76b4b6e2567e8f6f6e74dac9b66fb535de9fabfabe377d63c09a8de157b69a2fce0588dbaf7bde8effd540385ace0f2e4bc16edec57f91cadd5a3e2f5124ddd9943d6b356bf8c22ebecf54d0abe3e27c23bac3dd92537e358e11f499df6a35e6db2356ae3f02b7f21fca9f627fdb3e04fb53fe97f1dfca9f627fdbbc39f6a7fd2ff3cfca9f627fd0fc29f6a7fd2ff0df853ed4ffa6f853fd5fea4ff97f0a7da9ff41f037faafd49ff7fc19f6a7fd2bf04fe54fb93fe1de04fb53fe9bf13fe54fb93fec7e14fb53fe9df13fe54fb93fe37c29f6a7fd2ffb7f0a7da9ff4df0e7faafd49ff9be14fb53fe9ff73f853ed4ffacf873fd5fea4ffdfe14fb53fe9ff43f853ed4ffa8f813fd5fea4ff3fe14fb53fe93f0bfe54fb93feebe04fb53fe9bf0efe54fb93fef9f0a7da9ff47f1ffe54fb93fe3f813fd5fea4ff46f853ed4ffacf863fd5fea4ff15f853ed4ffa8f813fd5fea4ff7bf0c7ffcb5c7c1dfef87f0d0a03e18fff97205c0c7ffcbf4ccd45f0c7ffabc0a704fef87ff1622be08fff97cc920e7ffcbf527794c21fffaf3b73bbe18fff57405718fcf1ff6a1b9b823ffe5fded911f0c7ffcb69c403fef87f45351e843ffe5faafa04f8e3ff25e687c21fffaf45a727f0c7ff4b6148843ffe5fadc693f0c7ff6ba52f14fef87fad3d2d813ffe5f91dc03f0c7ff6be87616fcf1ff32db6f873ffe5fd5f172f8e3ffb52bb612fef87fd5a8cfc11fff2fd58011fef87fe5b53c873ffe5f5aab08fef87fd59df1813ffe5f194575f0c7ff8bafef843ffe5fc92ebdf0c7ff2ba9f34bf8e3ffb5465dfeca3f0efef83ff1bc5ce08fffd3b2b30efef83f31340bf0c7ff29eda81cfef83f3531b9f0c7ffc9107517fef83fb156e3e08fffd3b68564f8e3ffd4edb009fef83f958a26e18fff5340ce56f8e3ffa48cee863ffe4f7bfd83e18fffd39cc2067ffc9fc46c15fcf17f72956e863ffe4f8fe4dfc01fff279de32ff0c7ffc926aa823ffe4f6ecaabf0c7ff2984bf087ffc9f32e7dde08fff938df50ffcf17f32b0abe08fff533ff704fcff2fffff00',
);

/// 512 generator bytes repeated 100 times, one byte changed per repeat.
Uint8List repetitiveData() {
  var x = 12345;
  final base = Uint8List(512);
  for (var i = 0; i < 512; i++) {
    x = (x * 1103515245 + 12345) & 0x7FFFFFFF;
    base[i] = (x >> 16) & 0xFF;
  }
  final data = BytesBuilder();
  for (var round = 0; round < 100; round++) {
    data.add(Uint8List.fromList(base)..[(round * 7) % 512] ^= round & 0xFF);
  }
  return data.toBytes();
}

/// near-api-js 7.3.1: alice.testnet calls ft_transfer on usdc.testnet.
const functionCallTransaction =
    'DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAAwAAAB1c2RjLnRlc3RuZXQ5Sr6zXnB2Cd6Pc7Y9'
    'Q70aN2/+Z5NcqmiTfdKbwE5nPAEAAAACCwAAAGZ0X3RyYW5zZmVyMAAAAHsicmVjZWl2ZXJfaWQiOiJib2IudGVzdG5ldCIsImFtb3VudCI6IjEwMDAw'
    'MDAifQDgV+tIGwAAAQAAAAAAAAAAAAAAAAAAAA==';

/// Raw DEFLATE of [functionCallTransaction]'s 202 bytes.
final functionCallDeflated = hexBytes(
  'e365606048ccc94c4ed52b492d2ec94b2d61385af8d84ecfecd0718d6be2afca57f4292b9cc8ac5bd3ed6675ff8050f7b4a698fdec0c10c003'
  'c4a5c529c9308d965efb36c7159471deeb2fde66ebbc57ca3cff5ffae4985519936b2fcd3ee0976ec30854cfc40d24d24ae24b8a12f38ad352'
  '8b0c80dc6aa5a2d4e4d4ccb2d4a2f8cc14252ba5a4fc2498914a3a4a89b9f9a57925406143033050aa657810feda439a81819101150000',
);
