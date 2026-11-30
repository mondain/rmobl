import 'package:flutter/widgets.dart';

import 'device_tests_stub.dart'
    if (dart.library.ffi) 'device_tests_io.dart'
    as platform;

/// Builds the device tests screen, or null where the platform has none.
WidgetBuilder? deviceTestsBuilder() => platform.builder();
