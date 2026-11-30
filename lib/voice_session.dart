import 'reticulum_destination.dart';

enum VoiceMode { call, pushToTalk }

enum VoiceActivity { idle, calling, transmitting }

/// Local session state for the voice UI preview.
class VoiceSession {
  VoiceMode _mode = VoiceMode.call;
  VoiceActivity _activity = VoiceActivity.idle;
  String _destination = '';

  VoiceMode get mode => _mode;
  VoiceActivity get activity => _activity;
  bool get isIdle => _activity == VoiceActivity.idle;
  bool get hasDestination => isReticulumDestination(_destination);

  void setDestination(String value) {
    if (isIdle) _destination = value.trim();
  }

  void selectMode(VoiceMode value) {
    if (isIdle) _mode = value;
  }

  bool start() {
    if (!isIdle || !hasDestination) return false;
    _activity = switch (_mode) {
      VoiceMode.call => VoiceActivity.calling,
      VoiceMode.pushToTalk => VoiceActivity.transmitting,
    };
    return true;
  }

  void stop() => _activity = VoiceActivity.idle;
}
