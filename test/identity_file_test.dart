import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/identity_file.dart';
import 'package:rmobl/ptt/identity_text.dart';

final identity = Uint8List.fromList(List.generate(64, (i) => i));

/// A tar header and data, as ustar writes them.
List<int> entry(String name, List<int> data, {String type = '0'}) {
  final header = Uint8List(512)
    ..setAll(0, name.codeUnits)
    ..setAll(124, data.length.toRadixString(8).padLeft(11, '0').codeUnits)
    ..[156] = type.codeUnitAt(0);
  return [...header, ...data, ...Uint8List((512 - data.length % 512) % 512)];
}

Uint8List archive(List<List<int>> entries) => Uint8List.fromList(
  gzip.encode([for (final each in entries) ...each, ...Uint8List(1024)]),
);

Future<Uint8List?> read(List<int> file) =>
    identityFromFile(Uint8List.fromList(file), gzip.decoder.bind);

void main() {
  test('reads the identity from a Sideband backup', () async {
    // Written by Python's tarfile with the layout of a Sideband 2.3.0 backup.
    final backup = await File('test/fixtures/sideband_backup.tar.gz')
        .readAsBytes();

    expect(await read(backup), identity);
  });

  test('reads a backup whose folder has another name', () async {
    expect(
      await read(archive([entry('Backup/primary_identity', identity)])),
      identity,
    );
  });

  test('reads a Reticulum identity file', () async {
    expect(await read(identity), identity);
  });

  test('reads a text file holding a key', () async {
    expect(await read('${encodeIdentity(identity)}\n'.codeUnits), identity);
  });

  test('takes no other identity from a backup', () async {
    final others = archive([
      entry('Backup/reticulum/storage/transport_identity', identity),
      entry('Backup/reticulum/primary_identity', identity),
    ]);

    expect(await read(others), isNull);
  });

  test('refuses a primary identity of the wrong size or kind', () async {
    expect(
      await read(
        archive([
          entry('B/primary_identity', [1, 2]),
        ]),
      ),
      isNull,
    );
    expect(
      await read(archive([entry('B/primary_identity', identity, type: '2')])),
      isNull,
    );
  });

  test('refuses other and damaged files', () async {
    final backup = archive([entry('B/primary_identity', identity)]);

    for (final file in [
      <int>[],
      'not a key'.codeUnits,
      List.filled(100000, 7),
      backup.sublist(0, 20),
      [0x1f, 0x8b, 1, 2, 3, 4],
      archive([]),
    ]) {
      expect(await read(file), isNull);
    }
  });
}
