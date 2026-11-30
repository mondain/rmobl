import 'byte_link.dart';
import 'radio_platform_stub.dart'
    if (dart.library.js_interop) 'radio_platform_web.dart'
    as platform;
import 'reticulum_node.dart';

/// Access to a serial radio and the protocol core.
abstract interface class RadioPlatform {
  /// Asks the user for a serial port and opens it. Must be called from a user
  /// action. Returns null when the user chooses none.
  Future<ByteLink?> choosePort();

  /// Loads the protocol core with a new identity.
  Future<ReticulumNode> loadNode();
}

/// Null where serial radios are not supported.
RadioPlatform? defaultRadioPlatform() => platform.create();
