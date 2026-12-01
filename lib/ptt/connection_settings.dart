import 'dart:convert';

import '../storage/app_storage.dart';

enum ConnectionKind { server, usbRadio }

/// What was last used to connect, as typed, so that it can be filled in again.
/// Nothing connects because of it.
class ConnectionSettings {
  const ConnectionSettings({
    this.kind = ConnectionKind.server,
    this.host = '',
    this.port = '4242',
    this.device = '',
    this.frequency = '',
    this.bandwidth = '',
    this.spreadingFactor = '',
    this.codingRate = '',
    this.txPower = '',
    this.airtimeShort = '',
    this.airtimeLong = '',
  });

  factory ConnectionSettings.fromJson(Map<String, Object?> json) {
    String text(String key, [String otherwise = '']) =>
        json[key] is String ? json[key]! as String : otherwise;
    return ConnectionSettings(
      kind: json['kind'] == ConnectionKind.usbRadio.name
          ? ConnectionKind.usbRadio
          : ConnectionKind.server,
      host: text('host'),
      port: text('port', '4242'),
      device: text('device'),
      frequency: text('frequency'),
      bandwidth: text('bandwidth'),
      spreadingFactor: text('spreadingFactor'),
      codingRate: text('codingRate'),
      txPower: text('txPower'),
      airtimeShort: text('airtimeShort'),
      airtimeLong: text('airtimeLong'),
    );
  }

  final ConnectionKind kind;
  final String host, port;

  /// The name of the USB device.
  final String device;
  final String frequency, bandwidth, spreadingFactor, codingRate, txPower;
  final String airtimeShort, airtimeLong;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'host': host,
    'port': port,
    'device': device,
    'frequency': frequency,
    'bandwidth': bandwidth,
    'spreadingFactor': spreadingFactor,
    'codingRate': codingRate,
    'txPower': txPower,
    'airtimeShort': airtimeShort,
    'airtimeLong': airtimeLong,
  };
}

class ConnectionStore {
  const ConnectionStore(this._storage);

  final AppStorage _storage;

  /// Null when there is nothing usable to fill in.
  Future<ConnectionSettings?> read() async {
    try {
      final contents = await _storage.read(StorageEntry.connection);
      if (contents == null) return null;
      final data = jsonDecode(contents);
      return data is Map<String, Object?>
          ? ConnectionSettings.fromJson(data)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Failing to remember is not worth stopping a connection for.
  Future<void> write(ConnectionSettings settings) async {
    try {
      await _storage.write(
        StorageEntry.connection,
        jsonEncode(settings.toJson()),
      );
    } catch (_) {}
  }
}
