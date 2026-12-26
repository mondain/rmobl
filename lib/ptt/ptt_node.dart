import 'dart:typed_data';

/// What a peer says about itself. Joining is what its announce means, and asks
/// to be answered; the others are messages. Values mirror rmobl_ptt_presence.
enum PttPresence { joining, here, leaving }

/// Something a [PttNode] reports.
sealed class PttEvent {
  const PttEvent();
}

/// A packet to write to the network.
class PttSend extends PttEvent {
  const PttSend(this.packet);
  final Uint8List packet;
}

/// A push-to-talk peer was heard from.
class PttPeer extends PttEvent {
  const PttPeer(this.destination, this.presence);
  final Uint8List destination;
  final PttPresence presence;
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

/// A private message arrived: the whole of it, as its sender made it.
class PttMessage extends PttEvent {
  const PttMessage(this.data);
  final Uint8List data;
}

/// What became of a message [MessageNode.sendMessage] took.
class PttDelivery extends PttEvent {
  const PttDelivery(this.id, {required this.delivered});
  final int id;
  final bool delivered;
}

/// Whether a signature is the sender's, or cannot be told yet because the
/// sender's key has not been heard.
enum SenderCheck { genuine, forged, unknown }

/// Private messages to and from the node's LXMF delivery destination. Events
/// come from [PttNode.next].
abstract interface class MessageNode implements PttNode {
  /// Receives messages from now on. Announces for them carry [appData].
  bool startMessaging(Uint8List appData);

  Uint8List get messageDestination;

  void announceMessaging();

  /// As [PttNode.stampMaterial], for the messaging destination.
  Uint8List get messageStampMaterial;

  bool setMessageStamp(Uint8List stamp);

  /// Sends a whole message to the recipient it starts with. Returns the id its
  /// [PttDelivery] will carry, or null while it cannot be sent: there is no
  /// path yet, or too much is under way.
  int? sendMessage(Uint8List message);

  /// The messaging address of the peer heard at [destination], if it has been.
  Uint8List? messageAddressOf(Uint8List destination);

  Uint8List signMessage(Uint8List data);

  SenderCheck checkSender(
    Uint8List sender,
    Uint8List data,
    Uint8List signature,
  );
}

/// The Reticulum side of push-to-talk: an identity, and one link at a time.
/// After calling any method, drain [next] until it returns null.
abstract interface class PttNode {
  /// The local destination hash.
  Uint8List get destination;

  void announce();

  /// What a stamp for the local destination covers.
  Uint8List get stampMaterial;

  /// Announces carry [stamp] from now on. False if it is not this
  /// destination's, or too weak.
  bool setStamp(Uint8List stamp);

  /// Sends [destination] a message that this peer is here or leaving. Returns
  /// false while there is no path to it.
  bool tell(Uint8List destination, PttPresence presence);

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
