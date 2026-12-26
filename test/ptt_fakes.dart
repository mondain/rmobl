import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rmobl/audio/call_device.dart';
import 'package:rmobl/audio/radio_codec.dart';
import 'package:rmobl/audio/voice_audio.dart';
import 'package:rmobl/audio/voice_codec.dart';
import 'package:rmobl/contacts/contact.dart';
import 'package:rmobl/contacts/contacts_store.dart';
import 'package:rmobl/messaging/messaging.dart';
import 'package:rmobl/ptt/identity_file.dart';
import 'package:rmobl/network/packet_transport.dart';
import 'package:rmobl/ptt/ptt_identity.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/ptt/ptt_session.dart';
import 'package:rmobl/ptt/ptt_stamp.dart';
import 'package:rmobl/storage/app_storage.dart';
import 'package:rmobl/radio/byte_link.dart';
import 'package:rmobl/radio/radio_voice.dart';
import 'package:rmobl/radio/serial_devices.dart';

import 'radio/fake_rnode.dart';

const local = 0x11;
const peer = 0x22;
final localHex = '11' * 16;
final peerHex = '22' * 16;

Uint8List destinationOf(int id) => Uint8List(16)..fillRange(0, 16, id);

// What the fake network delivers; FakePttNode turns each into an event.
Uint8List announceFrom(int id) => Uint8List.fromList([1, id]);
Uint8List linked(int id) => Uint8List.fromList([2, id]);
final unlinked = Uint8List.fromList([3]);
Uint8List incomingFrom(int id) => Uint8List.fromList([5, id]);
Uint8List hereFrom(int id) => Uint8List.fromList([6, id]);
Uint8List leavingFrom(int id) => Uint8List.fromList([7, id]);
Uint8List payload(List<int> bytes) => Uint8List.fromList([4, ...bytes]);

class FakePttNode implements PttNode {
  final _events = <PttEvent>[];
  final calls = <String>[];
  final payloads = <List<int>>[];
  bool reachable = true;
  bool closed = false;
  bool _hasLink = false;
  int hangUps = 0;
  int ticks = 0;

  void _send(String what) =>
      _events.add(PttSend(Uint8List.fromList(what.codeUnits)));

  /// Reports [event], as a node would.
  void report(PttEvent event) => _events.add(event);

  @override
  Uint8List get destination => destinationOf(local);

  @override
  void announce() => _send('announce');

  @override
  Uint8List get stampMaterial => Uint8List(90)..[0] = local;

  /// The stamp announces carry, once one is accepted. A real stamp is for one
  /// identity; here its first byte says which.
  List<int>? stamp;

  @override
  bool setStamp(Uint8List candidate) {
    if (candidate.first != local) return false;
    stamp = candidate.toList();
    return true;
  }

  /// The first byte of each destination told something, and what.
  final told = <(int, PttPresence)>[];

  @override
  bool tell(Uint8List destination, PttPresence presence) {
    told.add((destination.first, presence));
    _send(presence.name);
    return true;
  }

  @override
  bool call(Uint8List destination) {
    calls.add(destination.map((b) => b.toRadixString(16)).join());
    return reachable;
  }

  @override
  void hangUp() {
    hangUps++;
    if (_hasLink) {
      _send('hangup');
      _events.add(const PttUnlinked());
    }
    _hasLink = false;
  }

  @override
  bool send(Uint8List payload) {
    payloads.add(payload.toList());
    _send('payload');
    return true;
  }

  @override
  void input(Uint8List packet) {
    if (packet[0] == 2 || packet[0] == 5) _hasLink = true;
    if (packet[0] == 3) _hasLink = false;
    _events.add(switch (packet[0]) {
      1 => PttPeer(destinationOf(packet[1]), PttPresence.joining),
      6 => PttPeer(destinationOf(packet[1]), PttPresence.here),
      7 => PttPeer(destinationOf(packet[1]), PttPresence.leaving),
      2 => PttLinked(destinationOf(packet[1])),
      3 => const PttUnlinked(),
      5 => PttIncoming(destinationOf(packet[1])),
      _ => PttPayload(packet.sublist(1)),
    });
  }

  @override
  void tick() => ticks++;

  @override
  PttEvent? next() => _events.isEmpty ? null : _events.removeAt(0);

  @override
  void close() => closed = true;
}

class FakeTransport implements PacketTransport {
  // Broadcast, so that a session can connect to it again.
  final incoming = StreamController<Uint8List>.broadcast(sync: true);
  final sent = <Uint8List>[];
  bool closed = false;

  /// Packets still to be sent, as a slow radio would have.
  @override
  int waiting = 0;

  /// While set, closing does not finish until it completes.
  Completer<void>? holdClose;

  List<String> get sentText => [for (final p in sent) String.fromCharCodes(p)];

  @override
  Stream<Uint8List> get packets => incoming.stream;

  @override
  void send(Uint8List packet) => sent.add(packet);

  @override
  Future<void> close() async {
    if (holdClose case final hold?) await hold.future;
    closed = true;
  }

  void deliver(Uint8List packet) => incoming.add(packet);
}

class StreamingAudio implements VoiceAudio {
  bool permitted = true;
  bool grants = true;
  int captures = 0;
  bool capturing = false;
  int started = 0;
  int finished = 0;
  int stopped = 0;
  final heard = <int>[];
  StreamController<Int16List>? _microphone;

  @override
  Future<bool> hasMicrophonePermission() async => permitted;

  @override
  Future<bool> requestMicrophonePermission() async => permitted = grants;

  @override
  Stream<Int16List> capture() {
    final controller = StreamController<Int16List>(
      sync: true,
      onListen: () {
        captures++;
        capturing = true;
      },
      onCancel: () => capturing = false,
    );
    _microphone = controller;
    return controller.stream;
  }

  /// As when a phone call takes the microphone.
  void interrupt() => _microphone!.addError(StateError('interrupted'));

  void speak(int value) =>
      _microphone!.add(Int16List(voiceFrameSamples)..[0] = value);

  @override
  Future<void> startPlayback() async => started++;

  @override
  Future<void> write(Int16List frame) async => heard.add(frame[0]);

  @override
  Future<bool> finishPlayback() async {
    finished++;
    return true;
  }

  @override
  Future<void> stopPlayback() async => stopped++;

  @override
  Future<bool> play(List<Int16List> frames) async => true;
}

/// Keeps only the first sample of each frame.
class FirstSampleCodec implements VoiceCodec {
  @override
  Uint8List encode(Int16List frame) => Uint8List.fromList([frame[0]]);

  @override
  Int16List decode(Uint8List packet) =>
      Int16List(voiceFrameSamples)..[0] = packet[0];

  @override
  Int16List conceal() => Int16List(voiceFrameSamples)..[0] = -1;

  @override
  void close() {}
}

/// Codes the first sample of each frame, and plays -1 for what is missing.
class FakeRadioCodec implements RadioCodec {
  FakeRadioCodec(this.voice);

  final RadioVoice voice;
  bool closed = false;

  @override
  Uint8List encode(Int16List frame) =>
      Uint8List(voice.frameBytes)..[0] = frame[0];

  @override
  List<Int16List> decode(Uint8List coded) => [
    Int16List(voiceFrameSamples)..[0] = coded[0],
  ];

  @override
  List<Int16List> silence() => [Int16List(voiceFrameSamples)..[0] = -1];

  @override
  void close() => closed = true;
}

class MemorySecretStore implements SecretStore {
  Uint8List? saved;
  bool failing = false;
  bool readOnly = false;
  int writes = 0;
  String? copied;

  @override
  Future<Uint8List?> read() async {
    if (failing) throw StateError('unreadable');
    return saved;
  }

  @override
  Future<void> write(Uint8List secret) async {
    if (readOnly) throw StateError('read only');
    writes++;
    saved = secret;
  }

  @override
  Future<void> copy(String text) async => copied = text;
}

class FakeIdentityFiles implements IdentityFiles {
  /// The file the user picks, or null to cancel.
  Uint8List? chosen;
  bool failing = false;

  @override
  Future<Uint8List?> pick() async {
    if (failing) throw StateError('unreadable');
    return chosen;
  }

  @override
  Stream<List<int>> gunzip(Stream<List<int>> compressed) =>
      gzip.decoder.bind(compressed);
}

class FakeCallDevice implements CallDevice {
  final log = <String>[];

  @override
  Future<void> startCall() async => log.add('startCall');

  @override
  Future<void> setSpeaker(bool on) async => log.add('speaker $on');

  @override
  Future<void> endCall() async => log.add('endCall');

  @override
  Future<void> ring() async => log.add('ring');

  @override
  Future<void> ringBack() async => log.add('ringBack');

  @override
  Future<void> stopRinging() async => log.add('stopRinging');
}

class PttHarness {
  PttHarness({FakePttNode? node, this.messaging})
    : node = node ?? FakePttNode();

  final Messaging? messaging;
  final device = FakeCallDevice();
  final files = FakeIdentityFiles();
  final FakePttNode node;
  final identity = Uint8List.fromList(List.generate(64, (i) => i));
  late final store = MemorySecretStore()..saved = identity;

  /// What storage holds: by default a stamp for this identity.
  final stored = <StorageEntry, String>{
    StorageEntry.stamp: base64Encode([local, 1]),
  };

  /// Each search for a stamp, to be completed by the test.
  final searches = <Completer<Uint8List>>[];

  late final stamps = PttStamp(
    AppStorage(
      read: (entry) async => stored[entry],
      write: (entry, value) async => stored[entry] = value,
    ),
    (material) {
      searches.add(Completer());
      return searches.last.future;
    },
  );

  Uint8List? usedIdentity;
  int? usedBitrate;
  final transport = FakeTransport();
  final audio = StreamingAudio();
  final radioCodecs = <FakeRadioCodec>[];
  String? address;

  late final session = PttSession(
    identity: PttIdentity(store, () => Uint8List(64)),
    identityFiles: files,
    stamp: stamps,
    // Stands for the hash: the first byte of the key, repeated.
    messagingAddress: (identity) => destinationOf(identity.first),
    createNode: (identity, bitrate) {
      usedIdentity = identity;
      usedBitrate = bitrate;
      return node;
    },
    connect: (host, port) async {
      address = '$host:$port';
      return transport;
    },
    audio: audio,
    callDevice: device,
    messaging: messaging,
    createCodec: FirstSampleCodec.new,
    createRadioCodec: (voice) {
      final codec = FakeRadioCodec(voice);
      radioCodecs.add(codec);
      return codec;
    },
  );
}

class MemoryContactsStore implements ContactsStore {
  List<Contact> contacts = [];

  @override
  Future<List<Contact>> read() async => List.of(contacts);

  @override
  Future<void> write(List<Contact> updated) async => contacts = updated;
}

class FakeSerialDevices implements SerialDevices {
  List<SerialDevice> devices = [
    (id: '1', name: 'T-Echo'),
    (id: '2', name: 'XIAO'),
  ];

  @override
  String missing = 'The USB device is no longer attached';

  @override
  String noneFound = 'No USB device found.';

  /// Thrown by [list] when set.
  Object? listFailure;
  int opens = 0;
  SerialDevice? opened;

  /// The radio most recently opened.
  late FakeRNode radio;

  int cancels = 0;

  /// While set, [open] waits for it; [cancel] fails it.
  Completer<void>? holdOpen;

  @override
  Future<List<SerialDevice>> list() async {
    if (listFailure case final failure?) throw failure;
    return devices;
  }

  @override
  Future<ByteLink> open(SerialDevice device) async {
    // A device that has been replugged is only known by its new number.
    if (!devices.contains(device)) {
      throw ConnectionException(missing);
    }
    opened = device;
    opens++;
    if (holdOpen case final hold?) await hold.future;
    return radio = FakeRNode();
  }

  @override
  Future<void> cancel() async {
    cancels++;
    holdOpen?.completeError(const ConnectionException('Could not open'));
    holdOpen = null;
  }
}
