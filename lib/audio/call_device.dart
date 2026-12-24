/// What a call needs of the phone besides its microphone and speaker.
abstract interface class CallDevice {
  /// Call audio with echo cancellation, on the earpiece; the screen stays on
  /// and turns off at the ear.
  Future<void> startCall();

  Future<void> setSpeaker(bool on);

  Future<void> endCall();

  /// Rings and vibrates for an incoming call.
  Future<void> ring();

  /// The tone a caller hears while the other side rings.
  Future<void> ringBack();

  Future<void> stopRinging();
}
