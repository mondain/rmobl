import 'dart:typed_data';

/// Something a [PttNode] reports.
sealed class PttEvent {
  const PttEvent();
}

/// A packet to write to the network.
class PttSend extends PttEvent {
  const PttSend(this.packet);
  final Uint8List packet;
}

/// A push-to-talk peer announced itself.
class PttPeer extends PttEvent {
  const PttPeer(this.destination);
  final Uint8List destination;
}

/// A link opened by [PttNode.call] is usable.
class PttLinked extends PttEvent {
  const PttLinked(this.destination);
  final Uint8List destination;
}

/// A peer called, and the link is usable.
class PttIncoming extends PttEvent {
  const PttIncoming(this.destination);
  final Uint8List destination;
}

/// The link, or the attempt to open one, ended.
class PttUnlinked extends PttEvent {
  const PttUnlinked();
}

/// Bytes the peer sent over the link.
class PttPayload extends PttEvent {
  const PttPayload(this.data);
  final Uint8List data;
}

/// The Reticulum side of push-to-talk: an identity, and one link at a time.
/// After calling any method, drain [next] until it returns null.
abstract interface class PttNode {
  /// The local destination hash.
  Uint8List get destination;

  void announce();

  /// Opens a link. Returns false while there is no path to [destination].
  bool call(Uint8List destination);

  void hangUp();

  /// Returns false if there is no usable link.
  bool send(Uint8List payload);

  void input(Uint8List packet);

  void tick();

  PttEvent? next();

  void close();
}
