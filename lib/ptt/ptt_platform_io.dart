import 'dart:io';

import '../audio/opus_voice_codec.dart';
import '../audio/voice_audio.dart';
import '../native/hdlc.dart';
import '../native/native_library.dart';
import '../native/ptt_node.dart';
import '../native/radio_codecs.dart';
import '../network/tcp_transport.dart';
import '../radio/channel_ble_serial.dart';
import '../radio/channel_usb_serial.dart';
import '../radio/serial_devices.dart';
import 'channel_identity_files.dart';
import 'channel_secret_store.dart';
import 'ptt_identity.dart';
import 'ptt_session.dart';

final _identity = PttIdentity(
  const ChannelSecretStore(),
  NativePttNode.newIdentity,
);

PttSession Function()? createPtt() {
  if (!hasNativeLibraries) return null;
  return () => PttSession(
    identity: _identity,
    identityFiles: const ChannelIdentityFiles(),
    messagingAddress: NativePttNode.messagingAddress,
    createNode: (identity, bitrate) =>
        NativePttNode(identity, bitrate: bitrate),
    connect: (host, port) => TcpTransport.connect(host, port, HdlcFraming()),
    audio: const ChannelVoiceAudio(),
    createCodec: OpusVoiceCodec.new,
    createRadioCodec: createRadioCodec,
  );
}

/// iOS offers apps no USB serial devices.
SerialDevices? createSerialDevices() =>
    Platform.isAndroid && hasNativeLibraries ? const ChannelUsbSerial() : null;

/// iOS comes later.
SerialDevices? createBluetoothDevices() =>
    Platform.isAndroid && hasNativeLibraries ? const ChannelBleSerial() : null;
