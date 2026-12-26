import 'dart:typed_data';

import 'package:rmobl/messaging/lxmf.dart';
import 'package:rmobl/network/network_session.dart';
import 'package:rmobl/ptt/ptt_node.dart';
import 'package:rmobl/storage/app_storage.dart';

import 'ptt_fakes.dart';

/// The messaging address of the node under test, and of two others.
final ownAddress = '0a' * 16;
final alex = 'a1' * 16;
final sam = '5a' * 16;

/// The `rmobl.pm` destinations of the node under test and of Alex.
final ownCompact = '0c' * 16;
final alexCompact = 'ac' * 16;

Uint8List bytesOf(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

/// Stands in for SHA-256: different bytes give different digests.
Uint8List fakeDigest(Uint8List data) {
  var value = 0x811c9dc5;
  for (final byte in data) {
    value = ((value ^ byte) * 0x01000193) & 0xffffffff;
  }
  return Uint8List.fromList([
    for (var i = 0; i < 32; i++) (value >> (8 * (i % 4))) & 0xff,
  ]);
}

/// A message as it arrives from [from].
PttMessage arrival(
  String from, {
  String text = 'hi',
  String title = '',
  String? to,
  int second = 0,
}) => PttMessage(
  LxmfMessage(
    destination: bytesOf(to ?? ownAddress),
    source: bytesOf(from),
    time: DateTime.utc(2026, 1, 1, 0, 0, second),
    title: title,
    content: text,
  ).encode(sign: (_) => Uint8List(64), sha256: fakeDigest),
);

class FakeMessageNode extends FakePttNode implements MessageNode {
  Uint8List? appData;
  int messageAnnounces = 0;
  List<int>? messageStamp;

  /// Whether there is a path to whoever is written to.
  bool canSend = true;
  final sentMessages = <Uint8List>[];
  SenderCheck check = SenderCheck.genuine;

  @override
  bool startMessaging(Uint8List appData) {
    this.appData = appData;
    return true;
  }

  @override
  Uint8List get messageDestination => bytesOf(ownAddress);

  @override
  void announceMessaging() => messageAnnounces++;

  @override
  Uint8List get messageStampMaterial => Uint8List(90)..[0] = 0x0a;

  @override
  bool setMessageStamp(Uint8List stamp) {
    if (stamp.first != 0x0a) return false;
    messageStamp = stamp.toList();
    return true;
  }

  /// Messaging addresses by the address a peer is called at.
  final heard = <String, String>{};

  @override
  Uint8List? messageAddressOf(Uint8List destination) {
    final address = heard[hexString(destination)];
    return address == null ? null : bytesOf(address);
  }

  @override
  int? sendMessage(Uint8List message) {
    if (!canSend) return null;
    sentMessages.add(message);
    report(PttSend(Uint8List.fromList('message'.codeUnits)));
    return sentMessages.length;
  }

  @override
  Uint8List signMessage(Uint8List data) => Uint8List(64);

  int compactAnnounces = 0;
  List<int>? compactStamp;
  final sentCompact = <Uint8List>[];

  /// `rmobl.pm` destinations by the messaging address of those heard.
  final compactHeard = <String, String>{};

  /// What the last signature was checked against.
  Uint8List? checked;

  @override
  Uint8List get compactDestination => bytesOf(ownCompact);

  @override
  void announceCompact() => compactAnnounces++;

  @override
  Uint8List get compactStampMaterial => Uint8List(90)..[0] = 0x0b;

  @override
  bool setCompactStamp(Uint8List stamp) {
    if (stamp.first != 0x0b) return false;
    compactStamp = stamp.toList();
    return true;
  }

  @override
  Uint8List? compactAddressOf(Uint8List address) {
    final compact = compactHeard[hexString(address)];
    return compact == null ? null : bytesOf(compact);
  }

  @override
  int? sendCompact(Uint8List message) {
    if (!canSend) return null;
    sentCompact.add(message);
    report(PttSend(Uint8List.fromList('compact'.codeUnits)));
    return 100 + sentCompact.length;
  }

  @override
  SenderCheck checkSender(
    Uint8List sender,
    Uint8List data,
    Uint8List signature,
  ) {
    checked = data;
    return check;
  }
}

class MemoryStorage {
  final stored = <StorageEntry, String>{};

  late final storage = AppStorage(
    read: (entry) async => stored[entry],
    write: (entry, value) async => stored[entry] = value,
  );
}
