import 'dart:convert';
import 'dart:typed_data';

import '../storage/app_storage.dart';

/// The network stamp this device's announces carry: proof of work that nodes
/// require of the announces they pass on. It takes seconds to find and depends
/// only on the identity, so it is kept. It is not secret.
class PttStamp {
  PttStamp(this._storage, this._find, {this.entry = StorageEntry.stamp});

  /// Where the stamp is kept: each destination has its own.
  final StorageEntry entry;

  final AppStorage _storage;
  final Future<Uint8List> Function(Uint8List material) _find;
  // Searches under way, so that a reconnection does not start another.
  final _searches = <String, Future<Uint8List>>{};

  /// The stamp last found, if it can be read. It may be another identity's.
  Future<Uint8List?> saved() async {
    try {
      final contents = await _storage.read(entry);
      return contents == null ? null : base64Decode(contents);
    } catch (_) {
      return null;
    }
  }

  /// Finds a stamp over [material] and saves it.
  Future<Uint8List> search(Uint8List material) =>
      _searches[base64Encode(material)] ??= _search(material);

  Future<Uint8List> _search(Uint8List material) async {
    try {
      final stamp = await _find(material);
      try {
        await _storage.write(entry, base64Encode(stamp));
      } catch (_) {
        // It is searched for again next time.
      }
      return stamp;
    } finally {
      _searches.remove(base64Encode(material));
    }
  }
}
