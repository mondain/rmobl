@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmobl/ptt/file_secret_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory directory;
  late FileSecretStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rmobl-test-');
    directory = Directory('${root.path}/support');
    store = FileSecretStore(() async => directory);
  });

  tearDown(() => root.delete(recursive: true));

  test('has no identity before one is written', () async {
    expect(await store.read(), isNull);
  });

  test('keeps the latest identity written', () async {
    await store.write(Uint8List.fromList([1, 2, 3]));
    await store.write(Uint8List.fromList([4, 5]));
    expect(await store.read(), [4, 5]);
    expect(directory.listSync(), hasLength(1));
  });

  test('lets only its owner read the identity', () async {
    await store.write(Uint8List.fromList([1]));
    final file = directory.listSync().single as File;
    expect(file.statSync().mode & 0x1ff, 0x180); // 0600
  });

  test('copies an export to the clipboard', () async {
    final copied = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') copied.add(call.arguments);
          return null;
        });
    await store.copy('KEY');
    expect(copied, [
      {'text': 'KEY'},
    ]);
  });
}
