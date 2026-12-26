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

/// How a received message is laid out.
enum MessageKind {
  /// A whole LXMF message.
  lxmf,

  /// An `rmobl.pm` message from one packet: the sender's messaging address,
  /// their signature and the body.
  compactSigned,

  /// The sender's messaging address and the body of an `rmobl.pm` message from
  /// a link, which has shown who they are.
  compactIdentified,
}

/// A private message arrived.
class PttMessage extends PttEvent {
  const PttMessage(this.data, [this.kind = MessageKind.lxmf]);
  final Uint8List data;
  final MessageKind kind;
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

/// Private messages to and from the node's LXMF delivery destination, and its
/// `rmobl.pm` one. Events come from [PttNode.next].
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

  /// The `rmobl.pm` destination, and what [messageDestination] and the members
  /// above do for it.
  Uint8List get compactDestination;

  void announceCompact();

  Uint8List get compactStampMaterial;

  bool setCompactStamp(Uint8List stamp);

  /// The `rmobl.pm` destination of whoever has the messaging [address], or
  /// null until they have been heard.
  Uint8List? compactAddressOf(Uint8List address);

  /// As [sendMessage]. [message] is the recipient's `rmobl.pm` destination, the
  /// sender's messaging address, their signature and the body.
  int? sendCompact(Uint8List message);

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
