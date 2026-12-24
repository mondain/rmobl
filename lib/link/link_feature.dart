import 'dart:typed_data';

/// Something carried over a [LinkSession]'s one link.
abstract interface class LinkFeature {
  /// Null when the payload is not this feature's, otherwise whether what
  /// listeners see changed.
  bool? payload(Uint8List data);

  /// Every quarter second while connected.
  void tick();

  /// The link to whoever is in the session's link peer has come up.
  void linked();

  /// The user is disconnecting; the link can still be used.
  void disconnecting();

  /// The link, or the attempt to open one, ended.
  void ended();

  /// The connection is gone.
  void dropped();
}
