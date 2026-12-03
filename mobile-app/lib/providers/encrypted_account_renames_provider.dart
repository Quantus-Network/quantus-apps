import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wallet_core/utils/serial_queue.dart';

/// The Encrypted accounts' renames to the chosen language, one at a time: the
/// one at start and the one after a language is chosen. A rename reads the
/// accounts and the name once, then writes the accounts one by one, so a
/// rename for an older language must not still be writing when a newer one
/// has finished.
final encryptedAccountRenamesProvider = Provider<SerialQueue>((ref) => SerialQueue());
