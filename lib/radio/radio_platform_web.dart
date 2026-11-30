import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'byte_link.dart';
import 'radio_platform.dart';
import 'reticulum_node.dart';

/// Built by `tool/build_web_native.sh`, relative to the app's base address.
const _moduleScript = 'native/rmobl_reticulum_web.js';

/// RNodes talk at this rate over USB serial.
const _baudRate = 115200;

// Mirror native/node_bridge.h.
const _destinationSize = 16;
const _packetCapacity = 500;

/// Web Serial is only present in some browsers, on secure pages.
RadioPlatform? create() {
  final navigator = globalContext.getProperty<JSObject>('navigator'.toJS);
  final serial = navigator.getProperty<JSAny?>('serial'.toJS);
  return serial == null ? null : _WebRadioPlatform(_Serial(serial as JSObject));
}

extension type _Serial(JSObject _) implements JSObject {
  external JSPromise<_SerialPort> requestPort();
}

extension type _SerialPort(JSObject _) implements JSObject {
  external JSPromise<JSAny?> open(_SerialOptions options);
  external JSPromise<JSAny?> close();
  external web.ReadableStream? get readable;
  external web.WritableStream? get writable;
}

extension type _SerialOptions._(JSObject _) implements JSObject {
  external factory _SerialOptions({int baudRate});
}

class _WebRadioPlatform implements RadioPlatform {
  _WebRadioPlatform(this._serial);

  final _Serial _serial;
  Future<JSObject>? _module;

  @override
  Future<ByteLink?> choosePort() async {
    final _SerialPort port;
    try {
      port = await _serial.requestPort().toDart;
    } catch (error) {
      // The browser reports a dismissed chooser this way.
      if (error.toString().contains('NotFoundError')) return null;
      rethrow;
    }
    await port.open(_SerialOptions(baudRate: _baudRate)).toDart;
    return _SerialLink(port);
  }

  @override
  Future<ReticulumNode> loadNode() async {
    final JSObject module;
    try {
      module = await (_module ??= _loadModule());
    } catch (_) {
      _module = null;
      rethrow;
    }
    return _WasmNode(module);
  }

  static Future<JSObject> _loadModule() async {
    final loaded = Completer<void>();
    final script = web.HTMLScriptElement()..src = _moduleScript;
    script.onload = ((web.Event _) => loaded.complete()).toJS;
    script.onerror = ((JSAny? _) {
      script.remove();
      loaded.completeError(StateError('The protocol core is missing'));
    }).toJS;
    web.document.head!.append(script);
    await loaded.future;
    return globalContext
        .callMethod<JSPromise<JSObject>>('createRmoblReticulum'.toJS)
        .toDart;
  }
}

class _SerialLink implements ByteLink {
  _SerialLink(this._port)
    : _reader = _port.readable!.getReader() as web.ReadableStreamDefaultReader,
      _writer = _port.writable!.getWriter() {
    _reading = _read();
  }

  final _SerialPort _port;
  final web.ReadableStreamDefaultReader _reader;
  final web.WritableStreamDefaultWriter _writer;
  final _incoming = StreamController<Uint8List>();
  late final Future<void> _reading;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) => _writer.write(bytes.toJS).toDart;

  Future<void> _read() async {
    try {
      while (true) {
        final result = await _reader.read().toDart;
        if (result.done) break;
        _incoming.add((result.value! as JSUint8Array).toDart);
      }
    } catch (error) {
      _incoming.addError(error);
    } finally {
      // Not awaited: it only completes once the listener has it.
      unawaited(_incoming.close());
    }
  }

  @override
  Future<void> close() async {
    try {
      await _reader.cancel().toDart;
    } catch (_) {
      // Already failed, for example because the device was unplugged.
    }
    await _reading;
    _reader.releaseLock();
    try {
      await _writer.close().toDart;
    } catch (_) {
      // As above.
    }
    _writer.releaseLock();
    await _port.close().toDart;
  }
}

/// The node bridge compiled to WebAssembly. Buffers live for the page.
class _WasmNode implements ReticulumNode {
  _WasmNode(this._module)
    : _packet = _allocate(_module, _packetCapacity),
      _hash = _allocate(_module, _destinationSize) {
    if (_call('_rmobl_node_start') != 1 ||
        _call('_rmobl_node_destination', [_hash]) != 1) {
      throw StateError('Could not create an identity');
    }
    destination = _copy(_hash, _destinationSize);
  }

  final JSObject _module;
  final int _packet;
  final int _hash;

  @override
  late final Uint8List destination;

  static int _allocate(JSObject module, int size) =>
      module.callMethod<JSNumber>('_malloc'.toJS, size.toJS).toDartInt;

  int _call(String name, [List<int> arguments = const []]) =>
      _module.callMethodVarArgs<JSNumber>(name.toJS, [
        for (final argument in arguments) argument.toJS,
      ]).toDartInt;

  JSObject get _heap => _module.getProperty<JSObject>('HEAPU8'.toJS);

  Uint8List _copy(int address, int size) => _heap
      .callMethod<JSUint8Array>(
        'slice'.toJS,
        address.toJS,
        (address + size).toJS,
      )
      .toDart;

  @override
  Uint8List announce(DateTime now) {
    final size = _call('_rmobl_node_announce', [
      now.millisecondsSinceEpoch ~/ 1000,
      _packet,
      _packetCapacity,
    ]);
    if (size == 0) throw StateError('Could not create an announce');
    return _copy(_packet, size);
  }

  @override
  Uint8List? readAnnounce(Uint8List packet) {
    if (packet.length > _packetCapacity) return null;
    _heap.callMethod<JSAny?>('set'.toJS, packet.toJS, _packet.toJS);
    final valid = _call('_rmobl_node_read_announce', [
      _packet,
      packet.length,
      _hash,
    ]);
    return valid == 1 ? _copy(_hash, _destinationSize) : null;
  }
}
