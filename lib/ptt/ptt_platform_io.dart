import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import '../messaging/deflate.dart';
import '../messaging/messaging.dart';
import '../native/hdlc.dart';
import '../native/native_library.dart';
import '../native/ptt_node.dart';
import '../native/radio_codecs.dart';
import '../native/stamp.dart';
import '../network/tcp_transport.dart';
import '../radio/bluez_ble_serial.dart';
import '../radio/channel_ble_serial.dart';
import '../radio/channel_usb_serial.dart';
import '../radio/serial_devices.dart';
import '../storage/app_storage.dart';
import '../storage/file_app_storage.dart';
import 'channel_identity_files.dart';
import 'channel_secret_store.dart';
import 'file_secret_store.dart';
import 'ptt_identity.dart';
import 'ptt_session.dart';
import 'ptt_stamp.dart';

final _identity = PttIdentity(
  Platform.isLinux
      ? const FileSecretStore(getApplicationSupportDirectory)
      : const ChannelSecretStore(),
  NativePttNode.newIdentity,
);

// Shared, so that only one search runs however many sessions there are.
final _stamp = PttStamp(defaultAppStorage, findStamp);
final _messageStamp = PttStamp(
  defaultAppStorage,
  findStamp,
  entry: StorageEntry.messageStamp,
);

final _compactStamp = PttStamp(
  defaultAppStorage,
  findStamp,
  entry: StorageEntry.compactStamp,
);

PttSession Function()? createPtt() {
  if (!hasNativeLibraries) return null;
  return () => PttSession(
    identity: _identity,
    identityFiles: const ChannelIdentityFiles(),
    stamp: _stamp,
    messaging: Messaging(
      storage: defaultAppStorage,
      sha256: NativePttNode.sha256,
      compression: deflate,
      stamp: _messageStamp,
      compactStamp: _compactStamp,
    ),
    messagingAddress: NativePttNode.messagingAddress,
    createNode: (identity, bitrate) =>
        NativePttNode(identity, bitrate: bitrate),
    connect: (host, port) => TcpTransport.connect(host, port, HdlcFraming()),
    audio: const ChannelVoiceAudio(),
    callDevice: const ChannelVoiceAudio(),
    createCodec: OpusVoiceCodec.new,
    createRadioCodec: createRadioCodec,
  );
}

/// iOS offers apps no USB serial devices.
SerialDevices? createSerialDevices() =>
    Platform.isAndroid || Platform.isLinux ? const ChannelUsbSerial() : null;

SerialDevices? createBluetoothDevices() {
  if (Platform.isLinux) return BluezBleSerial();
  if (Platform.isAndroid || Platform.isIOS) {
    return ChannelBleSerial(ios: Platform.isIOS);
  }
  return null;
}
