import 'dart:async';

import 'package:flutter/foundation.dart';

import '../messaging/messaging.dart';
import '../network/network_session.dart';
import '../network/packet_transport.dart';
import '../ptt/identity_file.dart';
import '../ptt/identity_text.dart';
import '../ptt/ptt_connection.dart';
import '../ptt/ptt_identity.dart';
import '../ptt/ptt_node.dart';
import '../ptt/ptt_stamp.dart';
import '../radio/radio_voice.dart';
import 'link_feature.dart';

enum PttState { disconnected, connecting, connected, disconnecting }

/// Where the link stands: this side called and waits, or the peer called and
/// waits for an answer, or both may talk.
enum LinkStage { none, waiting, ringing, refused, departed, open }

/// Link payloads of the link itself, by first byte: the called side sends
/// accept, and a caller still waiting for it sends ask, because link packets can
/// be lost. Features use other first bytes.
const pttAccept = 3;
const pttAsk = 4;

/// One connection, its peers and its one link, through a Reticulum node on TCP
/// or over a radio. No audio goes either way until the called side accepts the
/// caller. Trusted destinations are accepted at once. So is a chosen peer, and
/// choices made while connected last until the connection ends.
class LinkSession extends ChangeNotifier {
  LinkSession({
    required this._identity,
    required this._identityFiles,
    required this._stamp,
    required this._messagingAddress,
    required this._createNode,
    required this._connect,
    this.messaging,
  });

  /// Private messages, carried by the node where it can.
  final Messaging? messaging;

  static const maxPeers = 20;
  static const _tickInterval = Duration(milliseconds: 250);

  /// A node does not replay old announces to newcomers, so a joining peer is
  /// answered, and not again for this long.
  static const _ticksPerAnswer = 40;

  final PttIdentity _identity;
  final IdentityFiles _identityFiles;
  final PttStamp _stamp;
  final Uint8List Function(Uint8List identity) _messagingAddress;
  final PttNode Function(Uint8List identity, int bitrate) _createNode;
  final Connect _connect;
  final _features = <LinkFeature>[];

  PttState _state = PttState.disconnected;
  // The connection in use, or last used.
  PttConnection _via = PttConnection(open: () => throw StateError('Unused'));
  // Completes once the last radio has been let go.
  Future<void>? _released;
  String _message = '';
  String? _destination;
  String? _target;
  // The peer at the other end of the link, accepted or not.
  String? _link;
  LinkStage _stage = LinkStage.none;
  bool _calling = false;
  bool _preparing = false;
  // Set while a feature other than push-to-talk has the link.
  bool _claimed = false;
  final _approved = <String>{};
  Set<String> _trusted = {};
  final _declined = <String>{};
  Timer? _answerTimer;
  int _ticks = 0;
  final _peers = <String>[];
  // The tick at which each peer was last answered.
  final _answered = <String, int>{};
  // The tick at which each listed peer was last heard.
  final _heardAt = <String, int>{};
  // The peer of the last link, and why the present one is being ended.
  String? _lastLink;
  String _departure = '';

  /// Contact names by destination, for messages about them.
  Map<String, String> contactNames = {};

  PttNode? _node;
  PacketTransport? _transport;
  Timer? _ticker;
  // Raised to abandon a connection attempt, or an attempt to talk.
  int _connection = 0;

  bool _disposed = false;

  PttState get state => _state;
  // ignore: unnecessary_getters_setters
  String get message => _message;

  set message(String value) => _message = value;

  LinkStage get stage => _stage;

  /// Whoever is at the other end of the link, accepted or not.
  String? get linkPeer => _link;

  /// The connection in use, or last used.
  PttConnection get via => _via;

  /// Packets the connection has yet to take.
  int get waitingPackets => _transport?.waiting ?? 0;

  void attach(LinkFeature feature) => _features.add(feature);

  /// The link, or the one being made, is [owner]'s: there is no push-to-talk
  /// prompt, talk or asking to be let in, and the others stop what they do.
  void claimLink(LinkFeature owner) {
    _claimed = true;
    _answerTimer?.cancel();
    for (final feature in _features) {
      if (feature != owner) feature.disconnecting();
    }
  }

  /// Takes the claimed link as usable, once its owner has accepted it.
  void openClaimed() {
    if (_claimed && _stage == LinkStage.ringing) _stage = LinkStage.open;
  }

  /// Ends the link, or the attempt at one. The peer is not called again until
  /// it is chosen again.
  void endLink() {
    _target = null;
    _calling = false;
    _claimed = false;
    run((node) => node.hangUp());
    // So that its leaving later is not reported as news.
    _lastLink = null;
  }

  /// Whether the stamp that lets others hear this device is being searched for.
  bool get preparing => _preparing;

  /// The local destination, known once a connection has been attempted.
  String? get destination => _destination;

  /// The peer that can be talked with, if there is one.
  String? get linkedPeer =>
      !_claimed && _stage == LinkStage.open ? _link : null;

  /// A caller that has not been accepted or declined yet.
  String? get caller => !_claimed && _stage == LinkStage.ringing ? _link : null;

  /// Whether there is a call, answered or not, that this side can end.
  bool get inCall =>
      !_claimed &&
      (_calling || _stage == LinkStage.waiting || _stage == LinkStage.open);

  /// Announced peers, in the order first heard.
  List<String> get peers => List.unmodifiable(_peers);

  /// Whether a radio is in use.
  bool get overRadio => _state != PttState.disconnected && _via.radio;

  /// How voice is coded on the radio in use, or null.
  VoicePlan? get radioVoice => overRadio ? _via.voice : null;

  /// About how far behind voice over the radio is heard.
  Duration get radioDelay => _via.voiceDelay;

  /// Whether the radio in use was given an airtime limit.
  bool get airtimeLimited => _via.airtimeLimited;

  bool get noVoice => _via.radio && _via.voice == null;

  /// Connects to a Reticulum node on TCP.
  Future<void> connect(String host, String port) async {
    if (_state != PttState.disconnected) return;
    final number = int.tryParse(port.trim());
    if (host.trim().isEmpty || number == null || number < 1 || number > 65535) {
      _message = 'Enter a host and a port from 1 to 65535.';
      notify();
      return;
    }
    await open(PttConnection(open: () => _connect(host.trim(), number)));
  }

  Future<void> open(PttConnection via) async {
    if (_state != PttState.disconnected) return;
    final connection = ++_connection;
    _via = via;
    _state = PttState.connecting;
    _message = 'Connecting';
    notify();
    final released = _released;
    final done = Completer<void>();
    // So that two radios are never open at once.
    if (via.radio) _released = done.future;
    try {
      // A server need not wait for a radio.
      if (via.radio && released != null) await released;
      if (connection == _connection) await _start(via, connection);
    } finally {
      done.complete();
    }
  }

  Future<void> _start(PttConnection via, int connection) async {
    final Uint8List identity;
    try {
      identity = await _identity.load();
    } catch (_) {
      if (connection == _connection) {
        _drop("Could not load this device's identity.");
      }
      return;
    }
    final saved = await _stamp.saved();
    if (connection != _connection) return;
    try {
      final node = _node = _createNode(identity, via.bitrate);
      _destination = hexString(node.destination);
      final stamped = saved != null && node.setStamp(saved);
      final transport = await via.open();
      if (connection != _connection) {
        await transport.close();
        return;
      }
      _transport = transport;
      transport.packets.listen(
        (packet) {
          if (connection == _connection) run((node) => node.input(packet));
        },
        onDone: () {
          if (connection == _connection) _drop(via.lostMessage);
        },
      );
      _state = PttState.connected;
      _message = 'Connected. Choose a peer.';
      _ticker = Timer.periodic(_tickInterval, (_) => run(_tick));
      run((node) => node.announce());
      if (node case final MessageNode messages) {
        messaging?.connected(messages, (action) => run((_) => action()));
      }
      notify();
      // Some nodes pass the unstamped announce on, so it is sent regardless.
      if (!stamped) unawaited(_prepare(node, connection));
    } on ConnectionException catch (error) {
      if (connection == _connection) _drop('${error.message}.');
    } catch (_) {
      if (connection == _connection) _drop('Could not connect.');
    }
  }

  Future<void> _prepare(PttNode node, int connection) async {
    final material = node.stampMaterial;
    _preparing = true;
    notify();
    try {
      final stamp = await _stamp.search(material);
      if (connection != _connection) return;
      _preparing = false;
      run((node) {
        if (node.setStamp(stamp)) node.announce();
      });
    } catch (_) {
      if (connection != _connection) return;
      _preparing = false;
      _message = 'Could not prepare to be discoverable.';
    }
    notify();
  }

  /// Announces again, for when the first one may have been lost.
  void announce() {
    if (_state == PttState.connected) run((node) => node.announce());
  }

  /// The private identity as text. Anyone who has it can act as this device.
  Future<String> exportIdentity() async =>
      encodeIdentity(await _identity.load());

  Future<void> copyIdentity(String text) => _identity.copy(text);

  /// Lets the user choose a file holding an identity. Null if they do not;
  /// otherwise the identity is null when the file holds none.
  Future<({Uint8List? identity})?> pickIdentity() async {
    final file = await _identityFiles.pick();
    if (file == null) return null;
    return (identity: await identityFromFile(file, _identityFiles.gunzip));
  }

  /// The address Sideband shows for [identity], to check it before importing.
  String messagingAddress(Uint8List identity) =>
      hexString(_messagingAddress(identity));

  /// Replaces this device's identity, from the next connection on.
  Future<void> importIdentity(Uint8List identity) async {
    if (_state != PttState.disconnected) {
      throw StateError('Disconnect before importing an identity');
    }
    await _identity.replace(identity);
    _destination = null;
    _message = 'Identity imported.';
    notify();
  }

  /// Replaces the destinations whose calls are accepted without asking.
  void trust(Set<String> destinations) {
    _trusted = Set.of(destinations);
    _declined.removeAll(_trusted);
    final waiting = caller;
    if (waiting != null && _trusted.contains(waiting)) accept(waiting);
  }

  /// Chooses the peer to talk with, and links to it when it can be reached.
  void select(String destination) {
    final target = destination.toLowerCase();
    if (_state != PttState.connected || target == _destination) return;
    _declined.remove(target);
    _approved.add(target);
    // Calling the caller back would only replace the link it opened.
    if (target == caller) return accept(target);
    if (target == _target &&
        (_calling || (target == _link && _stage != LinkStage.none))) {
      return;
    }
    _target = target;
    _lastLink = null;
    _call();
    notify();
  }

  /// Lets [destination] be heard, if it is the caller still waiting.
  void accept(String destination) {
    if (destination != caller) return;
    _answerTimer?.cancel();
    _approved.add(destination);
    _target = destination;
    run(_open);
    notify();
  }

  /// Hangs up on [destination] and ignores its calls from now on.
  void decline(String destination) {
    if (destination != caller) return;
    _declined.add(destination);
    _hangUp('Declined the caller.');
  }

  /// Ends the call but stays connected. The peer is not called again until it
  /// is chosen again.
  void hangUp() {
    if (!inCall) return;
    for (final feature in _features) {
      feature.disconnecting();
    }
    _target = null;
    _calling = false;
    _hangUp('Disconnected from the peer.');
    // So that its leaving later is not reported as news about this call.
    _lastLink = null;
  }

  void _hangUp(String message) {
    run((node) => node.hangUp());
    _message = message;
    notify();
  }

  String get _linkedMessage => noVoice
      ? 'Linked. Voice is not available at these settings.'
      : 'Ready to talk';

  static int _ticksIn(Duration duration) =>
      duration.inMilliseconds ~/ _tickInterval.inMilliseconds;

  /// Starts talking terms with a caller that is allowed.
  void _open(PttNode node) {
    _stage = LinkStage.open;
    _message = _linkedMessage;
    node.send(Uint8List.fromList([pttAccept]));
  }

  void _tick(PttNode node) {
    node.tick();
    _ticks++;
    messaging?.tick();
    for (final feature in _features) {
      feature.tick();
    }
    final timing = _via.timing;
    if (!_claimed &&
        _stage == LinkStage.waiting &&
        _ticks % _ticksIn(timing.askAgain) == 0) {
      node.send(Uint8List.fromList([pttAsk]));
    }
    if (_ticks % _ticksIn(timing.heartbeat) == 0) {
      _tellPeers(node, PttPresence.here);
    }
    final silent = [
      for (final peer in _peers)
        if (_ticks - _heardAt[peer]! >= _ticksIn(timing.silent)) peer,
    ];
    var changed = false;
    for (final peer in silent) {
      changed = _forget(node, peer, 'is no longer reachable.') || changed;
    }
    if (changed) notify();
  }

  /// Messages every listed peer, and the one on the link.
  void _tellPeers(PttNode node, PttPresence presence) {
    for (final peer in {..._peers, if (_stage != LinkStage.none) ?_link}) {
      node.tell(_bytes(peer), presence);
    }
  }

  /// Drops a peer that has gone, ending any link to it. Returns true if what
  /// listeners see changed.
  bool _forget(PttNode node, String peer, String what) {
    final listed = _peers.remove(peer);
    _heardAt.remove(peer);
    // So that it is answered when it comes back.
    _answered.remove(peer);
    final engaged =
        (_link == peer && _stage != LinkStage.none) ||
        (_calling && _target == peer);
    final related = engaged || _lastLink == peer;
    // Whoever left is not called again until chosen again.
    if (_target == peer) _target = null;
    if (related) {
      // It is not called back by itself.
      _message =
          '${contactNames[peer] ?? 'The peer'} $what '
          'When it returns, choose it to call again.';
    }
    if (engaged) {
      // In case the link's own close was lost.
      _departure = _message;
      _stage = LinkStage.departed;
      _calling = false;
      node.hangUp();
    }
    return listed || related;
  }

  void _call() {
    final bytes = _bytes(_target!);
    var opening = false;
    // Replacing a link reports the old one as closed while this drains.
    run((node) => opening = node.call(bytes));
    _calling = opening;
    _message = opening
        ? 'Connecting to peer'
        : 'Waiting for the destination to announce.';
  }

  static Uint8List _bytes(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  /// Runs [action] on the node, then handles everything it reports.
  void run(void Function(PttNode node) action) {
    final node = _node;
    if (node == null || _transport == null) return;
    try {
      action(node);
      var changed = false;
      for (var event = node.next(); event != null; event = node.next()) {
        changed = _handle(node, event) || changed;
        // Handling an event can end the connection.
        if (_node != node) return;
      }
      if (changed) notify();
    } catch (_) {
      _drop('The connection failed.');
    }
  }

  /// Returns true if what listeners see changed.
  bool _handle(PttNode node, PttEvent event) {
    switch (event) {
      case PttSend(:final packet):
        _transport!.send(packet);
        return false;
      case PttPeer(:final destination, :final presence):
        final peer = hexString(destination);
        return presence == PttPresence.leaving
            ? _forget(node, peer, 'disconnected.')
            : _heard(node, peer, presence);
      case PttLinked(:final destination):
        _link = _target = hexString(destination);
        _lastLink = null;
        _stage = LinkStage.waiting;
        _calling = false;
        _message = 'Waiting for the peer to accept.';
        for (final feature in _features) {
          feature.linked();
        }
        return true;
      case PttIncoming(:final destination):
        _incoming(node, hexString(destination));
        return true;
      case PttUnlinked():
        _unlinked();
        return true;
      case PttPayload(:final data):
        return data.isNotEmpty && _payload(node, data);
      // Its listeners are its own.
      case PttMessage() || PttDelivery():
        messaging?.handle(event);
        return false;
    }
  }

  void _incoming(PttNode node, String peer) {
    _link = peer;
    _lastLink = null;
    _calling = false;
    if (_approved.contains(peer) || _trusted.contains(peer)) {
      _target = peer;
      _open(node);
      // The peer opened the link this side was after.
      for (final feature in _features) {
        feature.linked();
      }
      return;
    }
    if (_declined.contains(peer)) {
      // This event loop picks up the end of the link.
      _stage = LinkStage.refused;
      node.hangUp();
      return;
    }
    _stage = LinkStage.ringing;
    _message = 'Accept or decline the caller.';
    _answerTimer = Timer(_via.timing.answer, () {
      if (caller == peer) _hangUp('Missed a caller.');
    });
  }

  void _unlinked() {
    _answerTimer?.cancel();
    _message = switch (_stage) {
      LinkStage.ringing => 'The caller hung up.',
      LinkStage.waiting => 'The peer did not accept.',
      LinkStage.refused => 'Declined the caller.',
      LinkStage.departed => _departure,
      _ => 'The link to the peer closed.',
    };
    // A link that existed is not reopened by itself, though an attempt that
    // never got one is tried again. Another peer may have been chosen since.
    if (_stage != LinkStage.none && _target == _link) _target = null;
    if (_stage != LinkStage.departed) _lastLink = _link;
    _link = null;
    _stage = LinkStage.none;
    _calling = false;
    _claimed = false;
    for (final feature in _features) {
      feature.ended();
    }
  }

  /// Returns true if what listeners see changed.
  bool _payload(PttNode node, Uint8List data) {
    if (_heardAt.containsKey(_link)) _heardAt[_link!] = _ticks;
    for (final feature in _features) {
      final changed = feature.payload(data);
      if (changed != null) return changed;
    }
    switch (data[0]) {
      case pttAccept:
        // Only the side that called can be let in this way.
        if (_stage != LinkStage.waiting) return false;
        _stage = LinkStage.open;
        _message = _linkedMessage;
        return true;
      case pttAsk:
        if (_stage == LinkStage.open) {
          node.send(Uint8List.fromList([pttAccept]));
        }
        return false;
      default:
        return false;
    }
  }

  bool _heard(PttNode node, String peer, PttPresence presence) {
    final added = !_peers.contains(peer);
    if (added) {
      _peers.add(peer);
      if (_peers.length > maxPeers) _heardAt.remove(_peers.removeAt(0));
    }
    _heardAt[peer] = _ticks;
    final answered = _answered[peer];
    if (presence == PttPresence.joining &&
        (answered == null || _ticks - answered >= _ticksPerAnswer)) {
      _answered[peer] = _ticks;
      node.tell(_bytes(peer), PttPresence.here);
    }
    if (peer == _target &&
        !_calling &&
        !(_link == peer && _stage != LinkStage.none)) {
      // Not _call(): this is already inside the node's event loop.
      _calling = node.call(_bytes(peer));
      if (_calling) _message = 'Connecting to peer';
      return true;
    }
    return added;
  }

  void disconnect() {
    if (_state == PttState.disconnected || _state == PttState.disconnecting) {
      return;
    }
    for (final feature in _features) {
      feature.disconnecting();
    }
    // Before hanging up, which forgets who was on the link.
    run((node) => _tellPeers(node, PttPresence.leaving));
    run((node) => node.hangUp());
    _drop('Disconnected.');
  }

  /// Releases the connection without sending anything more. A radio is still
  /// sending what it was given, so it is waited for.
  void _drop(String message) {
    if (_state == PttState.connecting) _via.abandon?.call();
    final connection = ++_connection;
    _preparing = false;
    _ticker?.cancel();
    _ticker = null;
    for (final feature in _features) {
      feature.dropped();
    }
    _claimed = false;
    messaging?.disconnected();
    final transport = _transport;
    _transport = null;
    final closing = transport?.close().then<void>(
      (_) {},
      onError: (Object _) {},
    );
    if (_via.radio && closing != null) _released = closing;
    _node?.close();
    _node = null;
    _answerTimer?.cancel();
    _target = null;
    _link = null;
    _stage = LinkStage.none;
    _calling = false;
    _approved.clear();
    _declined.clear();
    _peers.clear();
    _answered.clear();
    _heardAt.clear();
    _lastLink = null;
    _ticks = 0;
    // A lost radio needs no waiting, and has said why.
    if (_via.radio && closing != null && message == 'Disconnected.') {
      _state = PttState.disconnecting;
      _message = 'Disconnecting';
      unawaited(
        closing.then((_) {
          if (connection != _connection) return;
          _state = PttState.disconnected;
          _message = message;
          notify();
        }),
      );
    } else {
      _state = PttState.disconnected;
      _message = message;
    }
    notify();
  }

  /// Sends bytes to the peer over the link. False if there is none.
  bool send(Uint8List payload) {
    var sent = false;
    run((node) => sent = node.send(payload));
    return sent;
  }

  void notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    _disposed = true;
    super.dispose();
  }
}
