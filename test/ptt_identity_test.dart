import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/ptt_identity.dart';

import 'ptt_fakes.dart';

void main() {
  late MemorySecretStore store;
  var generated = 0;
  Uint8List generate() =>
      Uint8List(identitySize)..fillRange(0, identitySize, ++generated);

  setUp(() {
    store = MemorySecretStore();
    generated = 0;
  });

  test('creates an identity once and keeps using it', () async {
    final first = await PttIdentity(store, generate).load();
    final later = await PttIdentity(store, generate).load();

    expect(later, first);
    expect(store.saved, first);
    expect(store.writes, 1);
  });

  test('requests made together share one identity', () async {
    final load = PttIdentity(store, generate).load;

    final both = await Future.wait([load(), load()]);

    expect(both[0], both[1]);
    expect(generated, 1);
  });

  test('an unreadable identity is not replaced, and can be retried', () async {
    final load = PttIdentity(store, generate).load;
    store.failing = true;
    await expectLater(load(), throwsStateError);
    expect(store.writes, 0);

    store.failing = false;
    expect(await load(), hasLength(identitySize));
  });

  test('a damaged identity is not replaced', () async {
    store.saved = Uint8List(3);

    await expectLater(
      PttIdentity(store, generate).load(),
      throwsFormatException,
    );
    expect(store.writes, 0);
  });

  test('a replacement is saved and used from then on', () async {
    final identity = PttIdentity(store, generate);
    await identity.load();
    final replacement = Uint8List(identitySize)..fillRange(0, 4, 9);

    await identity.replace(replacement);

    expect(store.saved, replacement);
    expect(await identity.load(), replacement);
  });

  test('an unreadable identity can be replaced', () async {
    store.saved = Uint8List(3);
    final identity = PttIdentity(store, generate);
    await expectLater(identity.load(), throwsFormatException);

    await identity.replace(Uint8List(identitySize));

    expect(await identity.load(), Uint8List(identitySize));
  });

  test('a replacement that cannot be saved changes nothing', () async {
    final identity = PttIdentity(store, generate);
    final first = await identity.load();
    store.readOnly = true;

    await expectLater(
      identity.replace(Uint8List(identitySize)),
      throwsStateError,
    );

    expect(await identity.load(), first);
  });
}
