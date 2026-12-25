import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

const serviceUuid = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
const rxUuid = '6e400002-b5a3-f393-e0a9-e50e24dcca9e';
const txUuid = '6e400003-b5a3-f393-e0a9-e50e24dcca9e';

const _device = 'org.bluez.Device1';
const _characteristic = 'org.bluez.GattCharacteristic1';

/// The parts of BlueZ that RMobl uses, served on a private bus.
class FakeBluez {
  final _server = DBusServer();
  late final DBusAddress address;
  late final DBusClient _service;
  final _root = _Root();

  Future<void> start({bool adapter = true, bool powered = true}) async {
    address = await _server.listenAddress(
      DBusAddress.unix(dir: Directory.systemTemp),
    );
    _service = DBusClient(address);
    await _service.requestName('org.bluez');
    await _service.registerObject(_root);
    if (adapter) {
      await _service.registerObject(
        _Object('/org/bluez/hci0', 'org.bluez.Adapter1', {
          'Powered': DBusBoolean(powered),
        }),
      );
    }
  }

  Future<FakeRadio> addRadio(
    String name,
    String mac, {
    bool paired = true,
    bool hasService = true,
    int mtu = 23,
  }) async {
    final radio = FakeRadio._(this, name, mac, paired, hasService, mtu);
    await _service.registerObject(radio);
    return radio;
  }

  Future<void> close() async {
    await _service.close();
    await _server.close();
  }
}

class _Root extends DBusObject {
  _Root() : super(DBusObjectPath('/'), isObjectManager: true);
}

class _Object extends DBusObject {
  _Object(String path, this.interface, this.properties)
    : super(DBusObjectPath(path));

  final String interface;
  final Map<String, DBusValue> properties;

  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {
    interface: properties,
  };

  Future<void> change(String name, DBusValue value) {
    properties[name] = value;
    return emitPropertiesChanged(interface, changedProperties: {name: value});
  }
}

class FakeRadio extends _Object {
  FakeRadio._(
    this._bluez,
    String name,
    String mac,
    bool paired,
    this.hasService,
    this.mtu,
  ) : super('/org/bluez/hci0/dev_${mac.replaceAll(':', '_')}', _device, {
        'Adapter': DBusObjectPath('/org/bluez/hci0'),
        'Address': DBusString(mac),
        'Name': DBusString(name),
        'Paired': DBusBoolean(paired),
        'Connected': const DBusBoolean(false),
        'ServicesResolved': const DBusBoolean(false),
      });

  final FakeBluez _bluez;
  final bool hasService;
  final int mtu;

  /// The D-Bus error Connect or StartNotify answers with, if any.
  String? connectError;
  String? notifyError;

  /// Connect never answers.
  bool silent = false;

  /// Each write to RX, as it arrived.
  final writes = <List<int>>[];
  Duration writeDelay = Duration.zero;
  int disconnects = 0;
  _Gatt? _tx;

  bool get notifying => _tx?.notifying ?? false;

  /// Sends one notification.
  Future<void> send(List<int> bytes) =>
      _tx!.change('Value', DBusArray.byte(bytes));

  /// Drops the connection, as a radio switched off does.
  Future<void> drop() async {
    await change('ServicesResolved', const DBusBoolean(false));
    await change('Connected', const DBusBoolean(false));
  }

  Future<void> _resolve() async {
    if (_tx == null && hasService) {
      final service = '${path.value}/service000a';
      await _bluez._service.registerObject(
        _Object(service, 'org.bluez.GattService1', {
          'UUID': const DBusString(serviceUuid),
          'Device': path,
        }),
      );
      _tx = _Gatt(this, '$service/char000d', service, txUuid);
      await _bluez._service.registerObject(
        _Gatt(this, '$service/char000b', service, rxUuid),
      );
      await _bluez._service.registerObject(_tx!);
    }
    await change('Connected', const DBusBoolean(true));
    await change('ServicesResolved', const DBusBoolean(true));
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    switch (call.name) {
      case 'Connect':
        if (silent) await Completer<void>().future;
        final error = connectError;
        if (error != null) return DBusMethodErrorResponse(error);
        await _resolve();
        return DBusMethodSuccessResponse();
      case 'Disconnect':
        disconnects++;
        await drop();
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

class _Gatt extends _Object {
  _Gatt(this.radio, String path, String service, String uuid)
    : super(path, _characteristic, {
        'UUID': DBusString(uuid),
        'Service': DBusObjectPath(service),
        'MTU': DBusUint16(radio.mtu),
      });

  final FakeRadio radio;
  bool notifying = false;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    switch (call.name) {
      case 'StartNotify':
        final error = radio.notifyError;
        if (error != null) return DBusMethodErrorResponse(error);
        notifying = true;
        return DBusMethodSuccessResponse();
      case 'StopNotify':
        notifying = false;
        return DBusMethodSuccessResponse();
      case 'WriteValue':
        await Future<void>.delayed(radio.writeDelay);
        radio.writes.add(call.values[0].asByteArray().toList());
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}
