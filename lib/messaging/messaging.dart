import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../network/network_session.dart';
import '../ptt/ptt_node.dart';
import '../ptt/ptt_stamp.dart';
import '../storage/app_storage.dart';
import 'lxmf.dart';

enum MessageState { sending, delivered, failed, received }

/// One message of a conversation with [address].
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.address,
    required this.text,
    required this.time,
    required this.state,
    this.verified = true,
    this.read = true,
  });

  factory ChatMessage.fromJson(Map<String, Object?> json) => ChatMessage(
    id: json['id']! as String,
    address: json['address']! as String,
    text: json['text']! as String,
    time: DateTime.fromMillisecondsSinceEpoch(json['time']! as int),
    state: MessageState.values.byName(json['state']! as String),
    verified: json['unverified'] != true,
    read: json['unread'] != true,
  );

  final String id;

  /// The messaging address of the other end.
  final String address;
  final String text;

  /// When this device sent or got it; a sender's clock is not relied on.
  final DateTime time;
  MessageState state;

  /// Whether the sender's signature was checked.
  final bool verified;
  bool read;

  bool get outgoing => state != MessageState.received;

  Map<String, Object> toJson() => {
    'id': id,
    'address': address,
    'text': text,
    'time': time.millisecondsSinceEpoch,
    'state': state.name,
    if (!verified) 'unverified': true,
    if (!read) 'unread': true,
  };
}

/// A received message waiting for its sender's key.
class _Held {
  _Held(this.received, this.message);

  final ReceivedLxmf received;
  final ChatMessage message;
  int ticks = 0;
}

/// Private messages: what has been said, and sending and receiving it through
/// whichever node is connected. History is kept on this device.
class Messaging extends ChangeNotifier {
  Messaging({
    required this._storage,
    required this._sha256,
    this._stamp,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The most characters in one message.
  static const maxText = 4096;
  static const maxPerConversation = 500;

  // The name announces carry, in the form stock clients were seen to use:
  // name, nil, [0], nil.
  static final _appData = Uint8List.fromList([
    0x94,
    0xc4,
    5,
    ...utf8.encode('RMobl'),
    0xc0,
    0x91,
    0,
    0xc0,
  ]);

  // In ticks, which are a quarter second apart.
  static const _retryEvery = 20;
  static const _giveUpAfter = 120;
  static const _checkEvery = 4;
  static const _checkFor = 40;

  final AppStorage _storage;
  final Digest _sha256;
  final PttStamp? _stamp;
  final DateTime Function() _clock;

  final _messages = <ChatMessage>[];
  final _outbox = <ChatMessage>[];
  final _held = <_Held>[];
  String? _shown;
  // The history is read, then written by one write at a time.
  Future<void> _saved = Future.value();
  Future<void>? _loaded;

  MessageNode? _node;
  void Function(void Function())? _run;
  String? _ownAddress;
  // Raised for each connection, to drop what a past one started.
  int _connection = 0;

  // The message the node is sending, or is being tried.
  ChatMessage? _sending;
  // The node's id for it, once taken.
  int? _sendingId;
  int _trying = 0;

  /// Reads the history. Nothing is written until it has been.
  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    try {
      final contents = await _storage.read(StorageEntry.messages);
      if (contents == null) return;
      final loaded = [
        for (final item in jsonDecode(contents) as List)
          ChatMessage.fromJson(item as Map<String, Object?>),
      ];
      for (final message in loaded) {
        // It never got there.
        if (message.state == MessageState.sending) {
          message.state = MessageState.failed;
        }
      }
      // Anything that arrived while reading is newer.
      _messages.insertAll(0, loaded);
      notifyListeners();
    } catch (_) {
      // A damaged history is not worth losing new messages over.
    }
  }

  bool get connectedNow => _node != null;

  /// This device's messaging address, once it has connected.
  String? get ownAddress => _ownAddress;

  /// The messaging address of the peer called at [destination], if connected
  /// and it has been heard.
  String? addressOf(String destination) {
    final found = _node?.messageAddressOf(_bytes(destination));
    return found == null ? null : hexString(found);
  }

  /// Those written with, the latest first.
  List<String> get addresses =>
      {for (final message in _messages.reversed) message.address}.toList();

  List<ChatMessage> conversation(String address) => [
    for (final message in _messages)
      if (message.address == address) message,
  ];

  int unread(String address) => _messages
      .where((message) => message.address == address && !message.read)
      .length;

  int get totalUnread => _messages.where((message) => !message.read).length;

  /// The conversation on screen, whose messages are read as they come.
  void show(String? address) {
    _shown = address;
    var changed = false;
    for (final message in _messages) {
      if (message.address == address && !message.read) {
        message.read = changed = true;
      }
    }
    if (changed) _changed();
  }

  void send(String address, String text) {
    final body = text.trim();
    if (body.isEmpty || body.length > maxText) return;
    final now = _clock();
    final message = ChatMessage(
      id: '${now.microsecondsSinceEpoch}-${_messages.length}',
      address: address,
      text: body,
      time: now,
      state: _node == null ? MessageState.failed : MessageState.sending,
    );
    _add(message);
    if (_node == null) return;
    _outbox.add(message);
    _run!(_advance);
  }

  Future<void> delete(String address) async {
    _messages.removeWhere((message) => message.address == address);
    _outbox.removeWhere((message) => message.address == address);
    _changed();
    await _saved;
  }

  /// [run] runs an action on the node and then handles what it reports.
  void connected(MessageNode node, void Function(void Function()) run) {
    if (!node.startMessaging(_appData)) return;
    _node = node;
    _run = run;
    _ownAddress = hexString(node.messageDestination);
    unawaited(_announce(node, run, ++_connection));
    notifyListeners();
  }

  /// Announces with a stamp, without which some nodes pass nothing on. Until
  /// one has been found, announces without.
  Future<void> _announce(
    MessageNode node,
    void Function(void Function()) run,
    int connection,
  ) async {
    final stamps = _stamp;
    final saved = await stamps?.saved();
    if (connection != _connection) return;
    final stamped = saved != null && node.setMessageStamp(saved);
    run(node.announceMessaging);
    if (stamps == null || stamped) return;
    final Uint8List found;
    try {
      found = await stamps.search(node.messageStampMaterial);
    } catch (_) {
      return;
    }
    if (connection != _connection) return;
    if (node.setMessageStamp(found)) run(node.announceMessaging);
  }

  void handle(PttEvent event) {
    switch (event) {
      case PttMessage(:final data):
        _receive(data);
      case PttDelivery(:final id, :final delivered):
        if (id != _sendingId) return;
        _finish(delivered ? MessageState.delivered : MessageState.failed);
        _advance();
      default:
    }
  }

  void tick() {
    for (final held in List.of(_held)) {
      if (++held.ticks % _checkEvery == 0) _check(held);
    }
    if (_sending == null || _sendingId != null) return;
    if (++_trying >= _giveUpAfter) {
      _finish(MessageState.failed);
      _advance();
    } else if (_trying % _retryEvery == 0) {
      _offer();
    }
  }

  void disconnected() {
    _connection++;
    _node = null;
    _run = null;
    _ownAddress = null;
    _sending = null;
    _sendingId = null;
    final unsent = _outbox.isNotEmpty;
    for (final message in _outbox) {
      message.state = MessageState.failed;
    }
    _outbox.clear();
    for (final held in _held) {
      _messages.add(held.message);
    }
    final lost = unsent || _held.isNotEmpty;
    _held.clear();
    lost ? _changed() : notifyListeners();
  }

  void _advance() {
    if (_sending != null || _outbox.isEmpty) return;
    _sending = _outbox.first;
    _trying = 0;
    _offer();
  }

  /// Hands the message in turn to the node, which may not be able to yet.
  void _offer() {
    final node = _node!;
    final message = _sending!;
    _sendingId = node.sendMessage(
      LxmfMessage(
        destination: _bytes(message.address),
        source: node.messageDestination,
        time: message.time,
        content: message.text,
      ).encode(sign: node.signMessage, sha256: _sha256),
    );
  }

  void _finish(MessageState state) {
    final message = _sending!;
    message.state = state;
    _outbox.remove(message);
    _sending = null;
    _sendingId = null;
    _changed();
  }

  void _receive(Uint8List data) {
    final ReceivedLxmf received;
    try {
      received = ReceivedLxmf.decode(data, sha256: _sha256);
    } on FormatException {
      return;
    }
    final message = received.message;
    final id = hexString(received.id);
    final text = [
      message.title,
      message.content,
    ].where((part) => part.isNotEmpty).join('\n');
    if (hexString(message.destination) != _ownAddress ||
        text.isEmpty ||
        _messages.any((known) => known.id == id) ||
        _held.any((held) => held.message.id == id)) {
      return;
    }
    final address = hexString(message.source);
    _check(
      _Held(
        received,
        ChatMessage(
          id: id,
          address: address,
          text: text,
          time: _clock(),
          state: MessageState.received,
          verified: false,
          read: address == _shown,
        ),
      ),
    );
  }

  /// Shows a message once its signature can be judged, or there is no more
  /// waiting for the key to judge it.
  void _check(_Held held) {
    final received = held.received;
    final check = _node!.checkSender(
      received.message.source,
      received.signed,
      received.signature,
    );
    if (check == SenderCheck.unknown && held.ticks < _checkFor) {
      if (!_held.contains(held)) _held.add(held);
      return;
    }
    _held.remove(held);
    if (check == SenderCheck.forged) return;
    final message = held.message;
    message.read = message.address == _shown;
    _add(
      check == SenderCheck.genuine
          ? ChatMessage(
              id: message.id,
              address: message.address,
              text: message.text,
              time: message.time,
              state: message.state,
              read: message.read,
            )
          : message,
    );
  }

  void _add(ChatMessage message) {
    _messages.add(message);
    final same = conversation(message.address);
    if (same.length > maxPerConversation) _messages.remove(same.first);
    _changed();
  }

  void _changed() {
    // One write at a time, so that the latest wins.
    _saved = _saved
        .then((_) => load())
        .then(
          (_) => _storage.write(
            StorageEntry.messages,
            jsonEncode([for (final message in _messages) message.toJson()]),
          ),
        )
        .catchError((Object _) {});
    notifyListeners();
  }

  static Uint8List _bytes(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}
