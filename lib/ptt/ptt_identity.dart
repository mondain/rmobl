import 'dart:typed_data';

/// A Reticulum private identity: an encryption key and a signing key.
const identitySize = 64;

/// Keeps one secret, protected as well as the platform allows.
abstract interface class SecretStore {
  /// Null when nothing has been saved. Throws if it cannot be read.
  Future<Uint8List?> read();

  Future<void> write(Uint8List secret);

  /// Puts a secret on the clipboard, hidden from previews where possible.
  Future<void> copy(String text);
}

/// The identity kept in a [SecretStore], created and saved the first time. One
/// that cannot be read is left alone, since replacing it would silently change
/// the destination that others have saved.
class PttIdentity {
  PttIdentity(this._store, this._generate);

  final SecretStore _store;
  final Uint8List Function() _generate;
  // Shared, so that two requests cannot create two identities.
  Future<Uint8List>? _current;

  Future<Uint8List> load() => _current ?? _keep(_load());

  /// Saves [identity] in place of the present one, which is lost.
  Future<void> replace(Uint8List identity) async {
    // Let a first load finish, so that it cannot overwrite this.
    final previous = _current?.then<void>((_) {}, onError: (Object _) {});
    await _keep(() async {
      await previous;
      await _store.write(identity);
      return identity;
    }());
  }

  Future<void> copy(String text) => _store.copy(text);

  Future<Uint8List> _keep(Future<Uint8List> loading) =>
      _current = loading.onError<Object>((error, stack) {
        _current = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<Uint8List> _load() async {
    final saved = await _store.read();
    if (saved != null) {
      if (saved.length != identitySize) {
        throw const FormatException('Damaged identity');
      }
      return saved;
    }
    final created = _generate();
    await _store.write(created);
    return created;
  }
}
