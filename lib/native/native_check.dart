import 'native_check_stub.dart'
    if (dart.library.ffi) 'native_check_ffi.dart'
    as platform;
import 'native_status.dart';

export 'native_status.dart';

/// Returns null on platforms that do not package the native libraries yet.
Future<NativeStatus?> checkNativeLibraries() => platform.check();
