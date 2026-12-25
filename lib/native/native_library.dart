import 'dart:ffi';
import 'dart:io';

/// Opens one of the native libraries: a shared library packaged with the
/// Android or Linux app, or the code linked into the iOS app.
DynamicLibrary openNativeLibrary(String androidName) => Platform.isIOS
    ? DynamicLibrary.process()
    : DynamicLibrary.open(androidName);

/// Whether this platform packages the native libraries.
bool get hasNativeLibraries =>
    Platform.isAndroid || Platform.isIOS || Platform.isLinux;
