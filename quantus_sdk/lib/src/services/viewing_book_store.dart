import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:quantus_sdk/src/models/zk_message.dart';
import 'package:quantus_sdk/src/rust/api/offline.dart';
import 'package:quantus_sdk/src/services/wormhole_utxo_service.dart';
import 'package:quantus_sdk/src/utils/print.dart';
import 'package:path_provider/path_provider.dart';

typedef ViewingSecretReader = Future<String?> Function(String key);
typedef ViewingSecretWriter = Future<void> Function(String key, String value);
typedef ViewingSecretDeleter = Future<void> Function(String key);
typedef ViewingCipher = Uint8List Function({required List<int> key, required List<int> aad, required List<int> data});

/// Persists cold-backed viewing books encrypted at rest on disk (ChaCha20-Poly1305)
/// with a fixed 32-byte symmetric key in secure storage, while caching the
/// decrypted book and key in memory for the session so periodic chain polling
/// incurs zero secure-storage or disk I/O.
class ViewingBookStore {
  static const _filePrefix = 'zk_view_';
  static const _keyPrefix = 'zk_view_key_';

  final ViewingSecretReader _readSecret;
  final ViewingSecretWriter _writeSecret;
  final ViewingSecretDeleter _deleteSecret;
  final Future<Directory> Function() _supportDir;
  final ViewingCipher _seal;
  final ViewingCipher _open;

  final Map<String, ({Uint8List key, ZkBook book})> _cache = {};

  ViewingBookStore({
    required ViewingSecretReader readSecret,
    required ViewingSecretWriter writeSecret,
    required ViewingSecretDeleter deleteSecret,
    Future<Directory> Function()? supportDir,
    ViewingCipher? seal,
    ViewingCipher? open,
  }) : _readSecret = readSecret,
       _writeSecret = writeSecret,
       _deleteSecret = deleteSecret,
       _supportDir = supportDir ?? getApplicationSupportDirectory,
       _seal =
           seal ??
           (({required key, required aad, required data}) => sealViewingBytes(key: key, aad: aad, plaintext: data)),
       _open =
           open ??
           (({required key, required aad, required data}) => openViewingBytes(key: key, aad: aad, ciphertext: data));

  static String _id(String genesis, String account) => '${genesis}_$account';
  static String _secretKey(String genesis, String account) => '$_keyPrefix${_id(genesis, account)}';
  static Uint8List _aad(String genesis, String account) => Uint8List.fromList(utf8.encode('$genesis:$account'));

  Future<File> _fileFor(String genesis, String account) async {
    final dir = await _supportDir();
    return File('${dir.path}/$_filePrefix${_id(genesis, account)}.bin');
  }

  /// Returns the cached viewing book, decrypting from disk once per session.
  Future<ZkBook?> load(String genesis, String account) async {
    final id = _id(genesis, account);
    final cached = _cache[id];
    if (cached != null) return cached.book;

    final encodedKey = await _readSecret(_secretKey(genesis, account));
    final file = await _fileFor(genesis, account);
    if (encodedKey == null || !await file.exists()) return null;

    final key = base64Decode(encodedKey);
    zkCheck(key.length == 32, 'Corrupted viewing key');
    final ciphertext = await file.readAsBytes();
    final plaintext = _open(key: key, aad: _aad(genesis, account), data: ciphertext);
    final book = ZkBook.fromJson(jsonDecode(utf8.decode(plaintext)) as Map<String, dynamic>);
    zkCheck(
      book.genesis == genesis &&
          book.account == account &&
          book.branches.length == 2 &&
          book.branches.first.isNotEmpty &&
          book.branches.first.first == account,
      'Wrong viewing package',
    );
    _cache[id] = (key: key, book: book);
    return book;
  }

  /// Encrypts [book] and atomically writes it to disk, updating the session cache.
  Future<void> save(ZkBook book) async {
    final id = _id(book.genesis, book.account);
    var key = _cache[id]?.key;
    if (key == null) {
      final existing = await _readSecret(_secretKey(book.genesis, book.account));
      if (existing != null) {
        key = base64Decode(existing);
      } else {
        final random = Random.secure();
        key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
        await _writeSecret(_secretKey(book.genesis, book.account), base64Encode(key));
      }
    }
    final plaintext = utf8.encode(jsonEncode(book.toJson()));
    final ciphertext = _seal(key: key, aad: _aad(book.genesis, book.account), data: plaintext);
    final file = await _fileFor(book.genesis, book.account);
    if (!await file.parent.exists()) await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(ciphertext, flush: true);
    await tmp.rename(file.path);
    _cache[id] = (key: key, book: book);
  }

  /// Removes the encrypted viewing file, its secure-storage key, in-memory cache,
  /// and associated UTXO caches.
  ///
  /// Deletes the secure-storage key before touching the encrypted file or
  /// memory cache so a refused keystore deletion leaves the viewing book
  /// intact; if file removal fails afterward, the key is written back before
  /// rethrowing.
  Future<void> delete(String genesis, String account, {Iterable<String>? cachedAddresses}) async {
    final id = _id(genesis, account);
    final secretKey = _secretKey(genesis, account);
    final cached = _cache[id];
    final previousEncodedKey = cached != null ? base64Encode(cached.key) : await _readSecret(secretKey);

    await _deleteSecret(secretKey);
    try {
      final file = await _fileFor(genesis, account);
      for (final target in [file, File('${file.path}.tmp')]) {
        if (await target.exists()) await target.delete();
      }
    } catch (_) {
      if (previousEncodedKey != null) {
        try {
          await _writeSecret(secretKey, previousEncodedKey);
        } catch (e) {
          quantusPrint('[ViewingBookStore] Failed to restore viewing key after delete failure (${e.runtimeType})');
        }
      }
      rethrow;
    }

    final addresses = cachedAddresses?.toList() ?? cached?.book.values.keys.toList();
    if (cached != null) {
      cached.key.fillRange(0, cached.key.length, 0);
      _cache.remove(id);
    }
    if (addresses != null && addresses.isNotEmpty) {
      await WormholeUtxoService.clearCachesForAddresses(addresses);
    }
  }

  /// Drops in-memory keys and books (called on logout).
  void clearMemoryCache() {
    for (final entry in _cache.values) {
      entry.key.fillRange(0, entry.key.length, 0);
    }
    _cache.clear();
  }

  /// Deletes every encrypted viewing file on disk. Call on logout alongside
  /// secure-storage wipe so no encrypted viewing blobs remain on disk.
  static Future<void> clearAllFiles({Future<Directory> Function()? supportDir}) async {
    try {
      final dir = await (supportDir ?? getApplicationSupportDirectory)();
      if (!await dir.exists()) return;
      var deleted = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty ? entity.path : entity.uri.pathSegments.last;
        if (name.startsWith(_filePrefix) && (name.endsWith('.bin') || name.endsWith('.bin.tmp'))) {
          await entity.delete();
          deleted++;
        }
      }
      quantusPrint('[ViewingBookStore] clearAllFiles: deleted $deleted file(s)');
    } catch (e) {
      quantusPrint('[ViewingBookStore] clearAllFiles failed (non-fatal): ${e.runtimeType}');
    }
  }
}
