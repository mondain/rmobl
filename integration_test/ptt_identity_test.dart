import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rmobl/native/ptt_node.dart';
import 'package:rmobl/ptt/channel_secret_store.dart';
import 'package:rmobl/ptt/file_secret_store.dart';
import 'package:rmobl/ptt/ptt_identity.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('a saved identity keeps the same destination', () async {
    final store = Platform.isLinux
        ? const FileSecretStore(getApplicationSupportDirectory)
        : const ChannelSecretStore();
    final first = await PttIdentity(store, NativePttNode.newIdentity).load();
    final again = await PttIdentity(store, NativePttNode.newIdentity).load();
    expect(first, hasLength(identitySize));
    expect(again, first);

    final one = NativePttNode(first);
    final two = NativePttNode(again);
    addTearDown(one.close);
    addTearDown(two.close);
    expect(two.destination, one.destination);
  });

  test('an imported key gets the destination stock Reticulum gives it', () {
    final node = NativePttNode(
      Uint8List.fromList(List.generate(identitySize, (i) => i)),
    );
    addTearDown(node.close);

    expect(
      node.destination.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'b81a249c9047bf8fc48e520a5b8513a3',
    );
  });

  test('a key gets the messaging address stock Reticulum gives it', () {
    final address = NativePttNode.messagingAddress(
      Uint8List.fromList(List.generate(identitySize, (i) => i)),
    );

    expect(
      address.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'fae321c442e3c9bdcd7a3e79d850e03c',
    );
  });
}
