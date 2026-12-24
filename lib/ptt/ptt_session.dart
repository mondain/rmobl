import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../audio/voice_audio.dart';
import '../audio/radio_codec.dart';
import '../audio/voice_codec.dart';
import '../network/network_session.dart';
import '../network/packet_transport.dart';
import 'identity_file.dart';
import 'identity_text.dart';
import '../radio/radio_voice.dart';
import 'ptt_connection.dart';
import 'ptt_identity.dart';
import 'ptt_node.dart';
import 'ptt_stamp.dart';

enum PttState { disconnected, connecting, connected, disconnecting }

/// Where the link stands: this side called and waits, or the peer called and
/// waits for an answer, or both may talk.
enum _Link { none, waiting, ringing, refused, departed, open }

/// The first byte of a link payload. Audio is followed by one Opus packet. The
/// called side sends accept; a caller still waiting for it sends ask, because
/// link packets can be lost.
const pttAudio = 1;
const pttEnd = 2;
const pttAccept = 3;
const pttAsk = 4;

/// Voice over a radio: the mode, the press, the packet's number within it and
/// then coded frames. [pttEnd] over a radio is followed by the press.
const pttBundle = 5;

/// Packets the radio has yet to take beyond which voice is dropped.
const _mostWaiting = 2;

/// Live half-duplex voice with one peer, through a Reticulum node on TCP, or over
/// a radio, where several frames share a packet. The microphone runs only between [startTalking] and [stopTalking]. No audio goes
/// either way until the called side accepts the caller. Trusted destinations are
/// accepted at once. So is a chosen peer, and choices made while connected last
/// until the connection ends.
class PttSession extends ChangeNotifier {
  PttSession({
    required this._identity,
    required this._identityFiles,
    required this._stamp,
    required this._messagingAddress,
    required this._createNode,
    required this._connect,
    required this._audio,
    required this._createCodec,
    required this._createRadioCodec,
  });

  static const maxPeers = 20;
  static const _tickInterval = Duration(milliseconds: 250);

  /// How long without audio ends a transmission whose end marker was lost.
  static const _silence = Duration(milliseconds: 500);

  /// A node does not replay old announces to newcomers, so a joining peer is
  /// answered, and not again for this long.
  static const _ticksPerAnswer = 40;

  final PttIdentity _identity;
  final IdentityFiles _identityFiles;
  final PttStamp _stamp;
  final Uint8List Function(Uint8List identity) _messagingAddress;
  final PttNode Function(Uint8List identity, int bitrate) _createNode;
  final Connect _connect;
  final VoiceAudio _audio;
  final VoiceCodec Function() _createCodec;
  final RadioCodec Function(RadioVoice) _createRadioCodec;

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
  _Link _stage = _Link.none;
  bool _calling = false;
  bool _preparing = false;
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
  int _talk = 0;

  StreamSubscription<Int16List>? _capture;
  VoiceCodec? _encoder;
  VoiceCodec? _decoder;
  Timer? _silenceTimer;

  // The press being sent over radio: its number, the frames gathered for the
  // next packet and that packet's number.
  RadioCodec? _radioEncoder;
  bool _fallingBehind = false;
  final _frames = <Uint8List>[];
  int _press = 0;
  int _sequence = 0;

  // The press heard over radio, how far it got, and the last one that ended.
  RadioCodec? _radioDecoder;
  int? _heardPress;
  int _heardSequence = 0;
  int? _endedPress;
  bool _disposed = false;

  PttState get state => _state;
  String get message => _message;

  /// Whether the stamp that lets others hear this device is being searched for.
  bool get preparing => _preparing;

  /// The local destination, known once a connection has been attempted.
  String? get destination => _destination;

  /// The peer that can be talked with, if there is one.
  String? get linkedPeer => _stage == _Link.open ? _link : null;

  /// A caller that has not been accepted or declined yet.
  String? get caller => _stage == _Link.ringing ? _link : null;

  /// Whether there is a call, answered or not, that this side can end.
  bool get inCall =>
      _calling || _stage == _Link.waiting || _stage == _Link.open;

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

  bool get _noVoice => _via.radio && _via.voice == null;

  bool get talking => _capture != null;

  /// Whether voice being spoken is dropped because the radio is behind.
  bool get fallingBehind => talking && _fallingBehind;
  bool get receiving => _decoder != null || _radioDecoder != null;

  /// Connects to a Reticulum node on TCP.
  Future<void> connect(String host, String port) async {
    if (_state != PttState.disconnected) return;
    final number = int.tryParse(port.trim());
    if (host.trim().isEmpty || number == null || number < 1 || number > 65535) {
      _message = 'Enter a host and a port from 1 to 65535.';
      _notify();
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
    _notify();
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
          if (connection == _connection) _use((node) => node.input(packet));
        },
        onDone: () {
          if (connection == _connection) _drop(via.lostMessage);
        },
      );
      _state = PttState.connected;
      _message = 'Connected. Choose a peer.';
      _ticker = Timer.periodic(_tickInterval, (_) => _use(_tick));
      _use((node) => node.announce());
      _notify();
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
    _notify();
    try {
      final stamp = await _stamp.search(material);
      if (connection != _connection) return;
      _preparing = false;
      _use((node) {
        if (node.setStamp(stamp)) node.announce();
      });
    } catch (_) {
      if (connection != _connection) return;
      _preparing = false;
      _message = 'Could not prepare to be discoverable.';
    }
    _notify();
  }

  /// Announces again, for when the first one may have been lost.
  void announce() {
    if (_state == PttState.connected) _use((node) => node.announce());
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
    _notify();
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
        (_calling || (target == _link && _stage != _Link.none))) {
      return;
    }
    _target = target;
    _lastLink = null;
    _call();
    _notify();
  }

  /// Lets [destination] be heard, if it is the caller still waiting.
  void accept(String destination) {
    if (destination != caller) return;
    _answerTimer?.cancel();
    _approved.add(destination);
    _target = destination;
    _use(_open);
    _notify();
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
    stopTalking();
    _target = null;
    _calling = false;
    _hangUp('Disconnected from the peer.');
    // So that its leaving later is not reported as news about this call.
    _lastLink = null;
  }

  void _hangUp(String message) {
    _use((node) => node.hangUp());
    _message = message;
    _notify();
  }

  String get _linkedMessage => _noVoice
      ? 'Linked. Voice is not available at these settings.'
      : 'Ready to talk';

  static int _ticksIn(Duration duration) =>
      duration.inMilliseconds ~/ _tickInterval.inMilliseconds;

  /// Starts talking terms with a caller that is allowed.
  void _open(PttNode node) {
    _stage = _Link.open;
    _message = _linkedMessage;
    node.send(Uint8List.fromList([pttAccept]));
  }

  void _tick(PttNode node) {
    node.tick();
    _ticks++;
    final timing = _via.timing;
    if (_stage == _Link.waiting && _ticks % _ticksIn(timing.askAgain) == 0) {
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
    if (changed) _notify();
  }

  /// Messages every listed peer, and the one on the link.
  void _tellPeers(PttNode node, PttPresence presence) {
    for (final peer in {..._peers, if (_stage != _Link.none) ?_link}) {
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
        (_link == peer && _stage != _Link.none) ||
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
      _stage = _Link.departed;
      _calling = false;
      node.hangUp();
    }
    return listed || related;
  }

  void _call() {
    final bytes = _bytes(_target!);
    var opening = false;
    // Replacing a link reports the old one as closed while this drains.
    _use((node) => opening = node.call(bytes));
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
  void _use(void Function(PttNode node) action) {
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
      if (changed) _notify();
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
        _stage = _Link.waiting;
        _calling = false;
        _message = 'Waiting for the peer to accept.';
        return true;
      case PttIncoming(:final destination):
        _incoming(node, hexString(destination));
        return true;
      case PttUnlinked():
        _unlinked();
        return true;
      case PttPayload(:final data):
        return data.isNotEmpty && _payload(node, data);
    }
  }

  void _incoming(PttNode node, String peer) {
    _link = peer;
    _lastLink = null;
    _calling = false;
    if (_approved.contains(peer) || _trusted.contains(peer)) {
      _target = peer;
      _open(node);
      return;
    }
    if (_declined.contains(peer)) {
      // This event loop picks up the end of the link.
      _stage = _Link.refused;
      node.hangUp();
      return;
    }
    _stage = _Link.ringing;
    _message = 'Accept or decline the caller.';
    _answerTimer = Timer(_via.timing.answer, () {
      if (caller == peer) _hangUp('Missed a caller.');
    });
  }

  void _unlinked() {
    _stopCapture();
    _stopPlayback();
    _answerTimer?.cancel();
    // Another link numbers its presses afresh.
    _heardPress = _endedPress = null;
    _message = switch (_stage) {
      _Link.ringing => 'The caller hung up.',
      _Link.waiting => 'The peer did not accept.',
      _Link.refused => 'Declined the caller.',
      _Link.departed => _departure,
      _ => 'The link to the peer closed.',
    };
    // A link that existed is not reopened by itself, though an attempt that
    // never got one is tried again. Another peer may have been chosen since.
    if (_stage != _Link.none && _target == _link) _target = null;
    if (_stage != _Link.departed) _lastLink = _link;
    _link = null;
    _stage = _Link.none;
    _calling = false;
  }

  /// Returns true if what listeners see changed.
  bool _payload(PttNode node, Uint8List data) {
    if (_heardAt.containsKey(_link)) _heardAt[_link!] = _ticks;
    switch (data[0]) {
      case pttAccept:
        // Only the side that called can be let in this way.
        if (_stage != _Link.waiting) return false;
        _stage = _Link.open;
        _message = _linkedMessage;
        return true;
      case pttAsk:
        if (_stage == _Link.open) node.send(Uint8List.fromList([pttAccept]));
        return false;
      default:
        if (_stage != _Link.open) return false;
        return _via.radio ? _receivedBundle(data) : _received(data);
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
        !(_link == peer && _stage != _Link.none)) {
      // Not _call(): this is already inside the node's event loop.
      _calling = node.call(_bytes(peer));
      if (_calling) _message = 'Connecting to peer';
      return true;
    }
    return added;
  }

  Future<void> startTalking() async {
    if (overRadio && _noVoice) {
      _message = 'Voice is not available at these settings.';
      _notify();
      return;
    }
    if (!_canTalk) return;
    final talk = ++_talk;
    try {
      if (!await _audio.hasMicrophonePermission()) {
        final granted = await _audio.requestMicrophonePermission();
        // The prompt interrupts the press, so wait for another one.
        _message = granted
            ? 'Microphone allowed. Hold to talk again.'
            : 'Microphone permission denied.';
        _notify();
        return;
      }
      if (talk != _talk || !_canTalk) return;
      if (_via.voice case final plan? when _via.radio) {
        _radioEncoder = _createRadioCodec(plan.voice);
        _press = (_press + 1) & 0xff;
        _sequence = 0;
        _frames.clear();
        _fallingBehind = false;
      } else {
        _encoder = _createCodec();
      }
      _capture = _audio.capture().listen(
        _sendFrame,
        onError: (Object _) {
          stopTalking();
          _message = 'Could not record.';
          _notify();
        },
        onDone: stopTalking,
      );
      _message = 'Ready to talk';
      _notify();
    } catch (_) {
      _stopCapture();
      _message = 'Could not record.';
      _notify();
    }
  }

  bool get _canTalk => linkedPeer != null && !talking && !receiving;

  void _sendFrame(Int16List frame) {
    if (_radioEncoder case final radio?) {
      final coded = radio.encode(frame);
      if (coded == null) return;
      _frames.add(coded);
      if (_frames.length >= _via.voice!.frames) _use(_sendBundle);
      return;
    }
    final encoder = _encoder;
    if (encoder == null) return;
    _use((node) {
      node.send(Uint8List.fromList([pttAudio, ...encoder.encode(frame)]));
    });
  }

  void stopTalking() {
    _talk++;
    if (!talking) return;
    final radio = _radioEncoder != null;
    if (radio && _frames.isNotEmpty) _use(_sendBundle);
    _stopCapture();
    _use((node) => node.send(Uint8List.fromList([pttEnd, if (radio) _press])));
    _notify();
  }

  /// Sends the frames gathered, unless the radio has fallen behind: late voice
  /// is worse than a gap.
  void _sendBundle(PttNode node) {
    final voice = _via.voice!.voice;
    final sequence = _sequence;
    _sequence = (_sequence + 1) & 0xff;
    if (_transport!.waiting >= _mostWaiting) {
      _frames.clear();
      _message = 'The radio cannot keep up.';
      _fallingBehind = true;
      _notify();
      return;
    }
    if (_fallingBehind) {
      _fallingBehind = false;
      _message = 'Ready to talk';
      _notify();
    }
    node.send(
      Uint8List.fromList([
        pttBundle,
        voice.id,
        _press,
        sequence,
        for (final frame in _frames) ...frame,
      ]),
    );
    _frames.clear();
  }

  void _stopCapture() {
    final capture = _capture;
    if (capture == null) return;
    _capture = null;
    unawaited(capture.cancel().catchError((Object _) {}));
    _encoder?.close();
    _encoder = null;
    _radioEncoder?.close();
    _radioEncoder = null;
    _frames.clear();
  }

  /// Returns true if receiving started or ended.
  bool _received(Uint8List data) {
    if (data[0] == pttEnd) return _finishPlayback();
    if (data[0] != pttAudio || data.length < 2 || talking) return false;
    final started = !receiving;
    if (started) {
      _decoder = _createCodec();
      _ignoreErrors(_audio.startPlayback());
    }
    _silenceTimer?.cancel();
    _silenceTimer = Timer(_silence, () {
      if (_finishPlayback()) _notify();
    });
    try {
      _ignoreErrors(_audio.write(_decoder!.decode(data.sublist(1))));
    } catch (_) {
      // A packet that does not decode is dropped.
    }
    return started;
  }

  /// Returns true if receiving started or ended.
  bool _receivedBundle(Uint8List data) {
    if (data[0] == pttEnd) {
      if (data.length < 2) return false;
      _endedPress = data[1];
      return data[1] == _heardPress && _finishPlayback();
    }
    if (data[0] != pttBundle || data.length < 5 || talking) return false;
    final voice = RadioVoice.of(data[1]);
    final size = data.length - 4;
    if (voice == null || size % voice.frameBytes != 0) return false;
    final press = data[2];
    final sequence = data[3];
    if (press == _endedPress) return false;
    // Numbers wrap, so the nearer way round tells which came first.
    int ahead(int from, int to) => (to - from) & 0xff;
    final heard = _heardPress;
    if (heard != null && press != heard) {
      if (ahead(heard, press) >= 128) return false;
      _releaseDecoder();
    } else if (heard != null) {
      final step = ahead(_heardSequence, sequence);
      if (step == 0 || step >= 128) return false;
    }
    final started = !receiving;
    final count = size ~/ voice.frameBytes;
    try {
      final decoder = _radioDecoder ??= _createRadioCodec(voice);
      if (started) _ignoreErrors(_audio.startPlayback());
      // Silence for what was lost, so that speech keeps its time.
      final lost = started || press != heard
          ? 0
          : ahead(_heardSequence, sequence) - 1;
      for (var i = 0; i < min(lost, 3) * count; i++) {
        decoder.silence().forEach(_play);
      }
      for (var at = 4; at < data.length; at += voice.frameBytes) {
        decoder
            .decode(Uint8List.sublistView(data, at, at + voice.frameBytes))
            .forEach(_play);
      }
    } catch (_) {
      // A packet that does not decode is dropped.
    }
    _heardPress = press;
    _heardSequence = sequence;
    if (_radioDecoder == null) return false;
    var length = Duration(milliseconds: count * voice.frameMs);
    if (_via.voice case final plan? when bundleLength(plan) > length) {
      length = bundleLength(plan);
    }
    _silenceTimer?.cancel();
    _silenceTimer = Timer(length * 2 + const Duration(seconds: 1), () {
      if (_finishPlayback()) _notify();
    });
    return started;
  }

  void _play(Int16List frame) => _ignoreErrors(_audio.write(frame));

  bool _finishPlayback() {
    if (!receiving) return false;
    _releaseDecoder();
    _ignoreErrors(_audio.finishPlayback());
    return true;
  }

  void _stopPlayback() {
    if (!receiving) return;
    _releaseDecoder();
    _ignoreErrors(_audio.stopPlayback());
  }

  void _releaseDecoder() {
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _decoder?.close();
    _decoder = null;
    _radioDecoder?.close();
    _radioDecoder = null;
  }

  // Playback fails when the app is not in the foreground.
  void _ignoreErrors(Future<Object?> future) =>
      unawaited(future.then<void>((_) {}, onError: (Object _) {}));

  void disconnect() {
    if (_state == PttState.disconnected || _state == PttState.disconnecting) {
      return;
    }
    stopTalking();
    // Before hanging up, which forgets who was on the link.
    _use((node) => _tellPeers(node, PttPresence.leaving));
    _use((node) => node.hangUp());
    _drop('Disconnected.');
  }

  /// Releases the connection without sending anything more. A radio is still
  /// sending what it was given, so it is waited for.
  void _drop(String message) {
    if (_state == PttState.connecting) _via.abandon?.call();
    final connection = ++_connection;
    _preparing = false;
    _talk++;
    _ticker?.cancel();
    _ticker = null;
    _stopCapture();
    _stopPlayback();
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
    _stage = _Link.none;
    _calling = false;
    _approved.clear();
    _declined.clear();
    _peers.clear();
    _answered.clear();
    _heardAt.clear();
    _lastLink = null;
    _heardPress = _endedPress = null;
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
          _notify();
        }),
      );
    } else {
      _state = PttState.disconnected;
      _message = message;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    _disposed = true;
    super.dispose();
  }
}
