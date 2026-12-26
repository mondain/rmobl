import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../network/network_session.dart';
import '../ptt/ptt_node.dart';
import '../ptt/ptt_stamp.dart';
import '../storage/app_storage.dart';
import 'compact.dart';
import 'lxmf.dart';

enum MessageState { sending, delivered, failed, received }

/// What messages are sent in. Both are always received.
enum MessageFormat {
  /// Read by Sideband and others, and by RMobl.
  lxmf,

  /// Read by RMobl only; smaller.
  compact,
}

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
    this.reason,
    this.sendAs = MessageFormat.lxmf,
  });

  factory ChatMessage.fromJson(Map<String, Object?> json) => ChatMessage(
    id: json['id']! as String,
    address: json['address']! as String,
    text: json['text']! as String,
    time: DateTime.fromMillisecondsSinceEpoch(json['time']! as int),
    state: MessageState.values.byName(json['state']! as String),
    verified: json['unverified'] != true,
    read: json['unread'] != true,
    reason: json['reason'] as String?,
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

  /// Why it was not delivered, when there is more to say than that.
  String? reason;

  /// What to send it in, as chosen when it was written.
  final MessageFormat sendAs;

  bool get outgoing => state != MessageState.received;

  Map<String, Object> toJson() => {
    'id': id,
    'address': address,
    'text': text,
    'time': time.millisecondsSinceEpoch,
    'state': state.name,
    if (!verified) 'unverified': true,
    if (!read) 'unread': true,
    'reason': ?reason,
  };
}

/// A received message waiting for its sender's key.
class _Held {
  _Held(this.signed, this.signature, this.message);

  final Uint8List signed;
  final Uint8List signature;
  final ChatMessage message;
  int ticks = 0;
}

/// Private messages: what has been said, and sending and receiving it through
/// whichever node is connected. History is kept on this device.
class Messaging extends ChangeNotifier {
  Messaging({
    required this._storage,
    required this._sha256,
    required this.compression,
    this._stamp,
    this._compactStamp,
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
  final PttStamp? _compactStamp;
  final Compression compression;
  final DateTime Function() _clock;

  final _messages = <ChatMessage>[];
  final _outbox = <ChatMessage>[];
  final _held = <_Held>[];
  MessageFormat _format = MessageFormat.lxmf;
  // Set once the user chooses, which what is read later must not undo.
  bool _formatChosen = false;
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
      final format = await _storage.read(StorageEntry.messageFormat);
      if (!_formatChosen && format == MessageFormat.compact.name) {
        _format = MessageFormat.compact;
        notifyListeners();
      }
    } catch (_) {
      // LXMF it is.
    }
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

  MessageFormat get format => _format;

  set format(MessageFormat format) {
    _formatChosen = true;
    if (format == _format) return;
    _format = format;
    _saved = _saved
        .then((_) => _storage.write(StorageEntry.messageFormat, format.name))
        .catchError((Object _) {});
    notifyListeners();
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
      sendAs: _format,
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
    unawaited(_announceBoth(node, run, ++_connection));
    notifyListeners();
  }

  Future<void> _announceBoth(
    MessageNode node,
    void Function(void Function()) run,
    int connection,
  ) async {
    // Both are on the air at once, stamped as each stamp is found.
    await Future.wait([
      _announce(
        run,
        connection,
        _stamp,
        () => node.messageStampMaterial,
        node.setMessageStamp,
        node.announceMessaging,
      ),
      _announce(
        run,
        connection,
        _compactStamp,
        () => node.compactStampMaterial,
        node.setCompactStamp,
        node.announceCompact,
      ),
    ]);
  }

  /// Announces with a stamp, without which some nodes pass nothing on. Until
  /// one has been found, announces without.
  Future<void> _announce(
    void Function(void Function()) run,
    int connection,
    PttStamp? stamps,
    Uint8List Function() material,
    bool Function(Uint8List) setStamp,
    void Function() announce,
  ) async {
    final saved = await stamps?.saved();
    if (connection != _connection) return;
    final stamped = saved != null && setStamp(saved);
    run(announce);
    if (stamps == null || stamped) return;
    final Uint8List found;
    try {
      found = await stamps.search(material());
    } catch (_) {
      return;
    }
    if (connection != _connection) return;
    if (setStamp(found)) run(announce);
  }

  void handle(PttEvent event) {
    switch (event) {
      case PttMessage(:final data, :final kind):
        try {
          _receive(data, kind);
        } on FormatException {
          // Not a message that can be read.
        }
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
      if (_sending!.sendAs == MessageFormat.compact) {
        _sending!.reason =
            'Not delivered: they have not been heard taking rmobl.pm';
      }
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
    final address = _bytes(message.address);
    switch (message.sendAs) {
      case MessageFormat.lxmf:
        _sendingId = node.sendMessage(
          LxmfMessage(
            destination: address,
            source: node.messageDestination,
            time: message.time,
            content: message.text,
          ).encode(sign: node.signMessage, sha256: _sha256),
        );
      case MessageFormat.compact:
        final destination = node.compactAddressOf(address);
        if (destination == null) return;
        _sendingId = node.sendCompact(
          signCompact(
            recipient: destination,
            sender: node.messageDestination,
            body: CompactBody(
              // The same at every try, so that it is one message.
              number: message.time.millisecondsSinceEpoch & 0xffffffff,
              text: message.text,
            ).encode(compression),
            sign: node.signMessage,
          ),
        );
    }
  }

  void _finish(MessageState state) {
    final message = _sending!;
    message.state = state;
    _outbox.remove(message);
    _sending = null;
    _sendingId = null;
    _changed();
  }

  void _receive(Uint8List data, MessageKind kind) {
    switch (kind) {
      case MessageKind.lxmf:
        final received = ReceivedLxmf.decode(data, sha256: _sha256);
        final message = received.message;
        if (hexString(message.destination) != _ownAddress) return;
        _accept(
          id: hexString(received.id),
          address: hexString(message.source),
          text: [
            message.title,
            message.content,
          ].where((part) => part.isNotEmpty).join('\n'),
          signed: received.signed,
          signature: received.signature,
        );
      case MessageKind.compactSigned:
      case MessageKind.compactIdentified:
        // Both start with the sender; only a single packet has to sign.
        const addressSize = 16, signatureSize = 64;
        final signed = kind == MessageKind.compactSigned;
        final start = signed ? addressSize + signatureSize : addressSize;
        if (data.length < start) return;
        final sender = data.sublist(0, addressSize);
        final body = data.sublist(start);
        _accept(
          id: hexString(_sha256(Uint8List.fromList([...sender, ...body]))),
          address: hexString(sender),
          text: CompactBody.decode(body, compression).text,
          signed: signed
              ? compactSigned(_node!.compactDestination, sender, body)
              : null,
          signature: signed ? data.sublist(addressSize, start) : null,
        );
    }
  }

  /// Takes a message in. Without a signature, the link it came over has
  /// already shown who sent it.
  void _accept({
    required String id,
    required String address,
    required String text,
    required Uint8List? signed,
    required Uint8List? signature,
  }) {
    if (text.isEmpty ||
        _messages.any((known) => known.id == id) ||
        _held.any((held) => held.message.id == id)) {
      return;
    }
    final message = ChatMessage(
      id: id,
      address: address,
      text: text,
      time: _clock(),
      state: MessageState.received,
      verified: signed == null,
      read: address == _shown,
    );
    if (signed == null) {
      _add(message);
    } else {
      _check(_Held(signed, signature!, message));
    }
  }

  /// Shows a message once its signature can be judged, or there is no more
  /// waiting for the key to judge it.
  void _check(_Held held) {
    final message = held.message;
    final check = _node!.checkSender(
      _bytes(message.address),
      held.signed,
      held.signature,
    );
    if (check == SenderCheck.unknown && held.ticks < _checkFor) {
      if (!_held.contains(held)) _held.add(held);
      return;
    }
    _held.remove(held);
    if (check == SenderCheck.forged) return;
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
