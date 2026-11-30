import 'ptt_platform_stub.dart'
    if (dart.library.ffi) 'ptt_platform_io.dart'
    as platform;
import 'ptt_session.dart';

/// Creates push-to-talk sessions, or null where the platform cannot talk live.
PttSession Function()? defaultPtt() => platform.createPtt();
