import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/ptt_session.dart';
import 'package:rmobl/storage/app_storage.dart';

import 'ptt_fakes.dart';

void main() {
  late PttHarness harness;
  late PttSession session;

  setUp(() {
    harness = PttHarness();
    session = harness.session;
  });
  tearDown(() => session.dispose());

  Future<void> connect() => session.connect('hub', '4242');
  final found = Uint8List.fromList([local, 2]);

  test('a saved stamp is used for the first announce', () async {
    await connect();

    expect(harness.node.stamp, [local, 1]);
    expect(harness.searches, isEmpty);
    expect(session.preparing, isFalse);
    expect(harness.transport.sentText, ['announce']);
  });

  test(
    'without one it connects and announces, and searches meanwhile',
    () async {
      harness.stored.clear();

      await connect();

      expect(session.state, PttState.connected);
      expect(session.preparing, isTrue);
      expect(harness.searches, hasLength(1));
      expect(harness.transport.sentText, ['announce']);
    },
  );

  test('a stamp found is saved and announced', () async {
    harness.stored.clear();
    await connect();

    harness.searches.single.complete(found);
    await pumpEventQueue();

    expect(harness.node.stamp, [local, 2]);
    expect(harness.stored[StorageEntry.stamp], base64Encode(found));
    expect(harness.transport.sentText, ['announce', 'announce']);
    expect(session.preparing, isFalse);
  });

  test("another identity's saved stamp is replaced", () async {
    harness.stored[StorageEntry.stamp] = base64Encode([0x99]);

    await connect();

    expect(session.preparing, isTrue);
    expect(harness.searches, hasLength(1));
  });

  test('a damaged saved stamp is replaced', () async {
    harness.stored[StorageEntry.stamp] = '***';

    await connect();

    expect(harness.searches, hasLength(1));
  });

  test('a search outlives its connection and is not started twice', () async {
    harness.stored.clear();
    await connect();
    session.disconnect();
    expect(session.preparing, isFalse);
    await connect();
    expect(harness.searches, hasLength(1));
    harness.transport.sent.clear();

    harness.searches.single.complete(found);
    await pumpEventQueue();

    // Only the present connection announces it.
    expect(harness.transport.sentText, ['announce']);
    expect(harness.stored[StorageEntry.stamp], base64Encode(found));
  });

  test('a stamp found after disconnecting is kept for next time', () async {
    harness.stored.clear();
    await connect();
    session.disconnect();
    harness.transport.sent.clear();

    harness.searches.single.complete(found);
    await pumpEventQueue();

    expect(harness.transport.sent, isEmpty);
    expect(harness.stored[StorageEntry.stamp], base64Encode(found));
  });

  test('a failed search says so, and is tried again next time', () async {
    harness.stored.clear();
    await connect();

    harness.searches.single.completeError(StateError('none'));
    await pumpEventQueue();

    expect(session.preparing, isFalse);
    expect(session.message, 'Could not prepare to be discoverable.');
    session.disconnect();
    await connect();
    expect(harness.searches, hasLength(2));
  });
}
