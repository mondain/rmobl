#ifndef RMOBL_VOICE_AUDIO_H_
#define RMOBL_VOICE_AUDIO_H_

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

// Microphone capture and speaker playback of mono 16-bit PCM at 16 kHz through
// PulseAudio, which PipeWire also serves. Call every method from one thread.
// Callbacks arrive on the engine's own threads, or on the caller's during a
// method that ends something, so they must not call back into the engine.
class VoiceAudio {
 public:
  static constexpr size_t kFrameBytes = 640;  // 20 ms

  using Frame = std::vector<uint8_t>;

  VoiceAudio();
  ~VoiceAudio();

  // Delivers frames until StopCapture. failed is called if the microphone is
  // lost. Returns false if it cannot be opened.
  bool StartCapture(std::function<void(Frame)> frame,
                    std::function<void()> failed);
  void StopCapture();

  // Replaces any playback. Returns false if the speaker cannot be opened.
  bool StartPlayback();
  void Write(Frame frame);
  // Plays out what was written. done gets false if playback stopped early.
  void Finish(std::function<void(bool)> done);
  void StopPlayback();

  // While on, what is played is taken out of what is captured, so that a call
  // on speakers does not echo.
  void SetCallAudio(bool on);

  // What an incoming call plays, and what a caller hears. Both loop.
  void Ring();
  void RingBack();
  void StopRinging();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RMOBL_VOICE_AUDIO_H_
