import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:bluez/bluez.dart';
import 'package:dbus/dbus.dart';

import '../network/packet_transport.dart';
import 'byte_link.dart';
import 'serial_devices.dart';

/// RNodes, stock and Reticulum-C, name themselves "RNode XXXX".
const _namePrefix = 'RNode';

/// The Nordic UART service: the host writes to RX and is notified on TX.
final _service = BlueZUUID.fromString('6e400001-b5a3-f393-e0a9-e50e24dcca9e');
final _rx = BlueZUUID.fromString('6e400002-b5a3-f393-e0a9-e50e24dcca9e');
final _tx = BlueZUUID.fromString('6e400003-b5a3-f393-e0a9-e50e24dcca9e');

const _defaultMtu = 23;

/// What a write's header takes from the MTU.
const _writeHeader = 3;

const _unpaired =
    "The radio is not paired. Pair it in the system's Bluetooth settings";
const _unreachable = 'Could not reach the radio over Bluetooth';
const _lost = 'The radio was disconnected';

/// RNodes on Bluetooth LE through BlueZ, Linux's Bluetooth service, listing
/// the paired ones. One is open at a time.
class BluezBleSerial implements SerialDevices {
  BluezBleSerial({
    DBusClient Function()? bus,
    this.connectTimeout = const Duration(seconds: 20),
    this.writeTimeout = const Duration(seconds: 5),
  }) : _bus = bus ?? DBusClient.system;

  final DBusClient Function() _bus;
  final Duration connectTimeout;
  final Duration writeTimeout;

  /// Completed to give up the open under way.
  Completer<ByteLink>? _opening;

  @override
  String get missing => 'The radio is no longer paired';

  @override
  String get noneFound =>
      "No paired RNode found. Pair it in the system's Bluetooth settings.";

  @override
  Future<List<SerialDevice>> list() async {
    final bus = _bus();
    final client = BlueZClient(bus: bus);
    try {
      await _connect(client);
      final found = [
        for (final device in client.devices)
          if (device.paired && device.name.startsWith(_namePrefix))
            (id: device.address, name: device.name),
      ];
      return found..sort((a, b) => a.name.compareTo(b.name));
    } finally {
      await client.close();
      await bus.close();
    }
  }

  @override
  Future<ByteLink> open(SerialDevice chosen) async {
    await cancel();
    final opening = _opening = Completer<ByteLink>();
    final link = _BluezLink(_bus(), writeTimeout);
    try {
      return await Future.any([_open(link, chosen.id), opening.future])
          .timeout(connectTimeout);
    } catch (error) {
      await link.drop();
      throw _explained(error);
    } finally {
      if (identical(_opening, opening)) _opening = null;
    }
  }

  @override
  Future<void> cancel() async {
    final opening = _opening;
    _opening = null;
    opening?.completeError(const ConnectionException('Cancelled'));
  }

  Future<void> _connect(BlueZClient client) async {
    try {
      await client.connect();
    } catch (_) {
      throw const ConnectionException(
        'Bluetooth is not available on this computer',
      );
    }
    if (client.adapters.isEmpty) {
      throw const ConnectionException('This computer has no Bluetooth');
    }
    if (!client.adapters.any((adapter) => adapter.powered)) {
      throw const ConnectionException('Bluetooth is off');
    }
  }

  Future<ByteLink> _open(_BluezLink link, String address) async {
    await _connect(link.client);
    final device = link.client.devices
        .where((device) => device.address == address && device.paired)
        .firstOrNull;
    if (device == null) throw const ConnectionException(_unpaired);
    await link.open(device);
    return link;
  }

  ConnectionException _explained(Object error) => switch (error) {
    ConnectionException() => error,
    BlueZAuthenticationCanceledException() ||
    BlueZAuthenticationFailedException() ||
    BlueZAuthenticationRejectedException() ||
    BlueZAuthenticationTimeoutException() ||
    BlueZNotAuthorizedException() ||
    BlueZNotPermittedException() => const ConnectionException(_unpaired),
    BlueZNotReadyException() => const ConnectionException('Bluetooth is off'),
    _ => const ConnectionException(_unreachable),
  };
}

/// One connection to a radio. Writes are sent in order, and closing waits for
/// them, so that what was written reaches the radio first.
class _BluezLink implements ByteLink {
  _BluezLink(this._bus, this._writeTimeout) : client = BlueZClient(bus: _bus);

  final DBusClient _bus;
  final BlueZClient client;
  final Duration _writeTimeout;
  final _incoming = StreamController<Uint8List>();
  final _watching = <StreamSubscription<List<String>>>[];
  BlueZDevice? _device;
  late BlueZGattCharacteristic _receive;
  int _mtu = _defaultMtu;
  Future<void> _sending = Future.value();
  Future<void>? _closing;
  Future<void>? _dropping;

  Future<void> open(BlueZDevice device) async {
    _device = device;
    final resolved = Completer<void>();
    final watching = device.propertiesChanged.listen((_) {
      if (device.servicesResolved && !resolved.isCompleted) resolved.complete();
    });
    try {
      await device.connect();
      if (!device.servicesResolved) await resolved.future;
    } finally {
      await watching.cancel();
    }

    final service = device.gattServices
        .where((service) => service.uuid == _service)
        .firstOrNull;
    BlueZGattCharacteristic? find(BlueZUUID uuid) => service?.characteristics
        .where((characteristic) => characteristic.uuid == uuid)
        .firstOrNull;
    final receive = find(_rx);
    final notify = find(_tx);
    if (receive == null || notify == null) {
      throw const ConnectionException(
        'This device has no RNode Bluetooth service',
      );
    }
    _receive = receive;
    _mtu = max(receive.mtu ?? _defaultMtu, _defaultMtu);
    _watching.add(
      notify.propertiesChanged.listen((names) {
        if (names.contains('Value') && !_incoming.isClosed) {
          _incoming.add(Uint8List.fromList(notify.value));
        }
      }),
    );
    _watching.add(
      device.propertiesChanged.listen((names) {
        if (names.contains('Connected') && !device.connected) {
          unawaited(drop());
        }
      }),
    );
    await notify.startNotify();
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) {
    if (_closing != null) {
      return Future.error(const ConnectionException(_lost));
    }
    final sent = _sending.then((_) => _send(bytes));
    _sending = sent.catchError((Object _) {});
    return sent;
  }

  Future<void> _send(Uint8List bytes) async {
    final size = _mtu - _writeHeader;
    try {
      for (var start = 0; start < bytes.length; start += size) {
        if (_dropping != null) throw const ConnectionException(_lost);
        await _receive
            .writeValue(
              bytes.sublist(start, min(start + size, bytes.length)),
              type: BlueZGattCharacteristicWriteType.request,
            )
            .timeout(_writeTimeout);
      }
    } catch (_) {
      unawaited(drop());
      throw const ConnectionException(_lost);
    }
  }

  @override
  Future<void> close() => _closing ??= _sending.then((_) => drop());

  /// Lets the connection go at once.
  Future<void> drop() => _dropping ??= _drop();

  Future<void> _drop() async {
    // Not awaited: it only completes once a listener has it.
    unawaited(_incoming.close());
    for (final subscription in _watching) {
      await subscription.cancel();
    }
    try {
      await _device?.disconnect().timeout(_writeTimeout);
    } catch (_) {
      // It is gone already.
    }
    await client.close();
    await _bus.close();
  }
}
