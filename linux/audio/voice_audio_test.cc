// Runs against a PulseAudio server whose default source hears the default sink.
// tool/test_linux_audio.sh arranges that with a null sink.
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <future>
#include <mutex>
#include <thread>
#include <vector>

#include "test_sound.h"
#include "voice_audio.h"

#define CHECK(condition)                                            \
  do {                                                              \
    if (!(condition)) {                                             \
      std::fprintf(stderr, "line %d: %s\n", __LINE__, #condition);  \
      std::exit(1);                                                 \
    }                                                               \
  } while (0)

using namespace std::chrono_literals;

// What the microphone has heard: whole frames and the loudest sample.
struct Heard {
  std::mutex lock;
  int frames = 0;
  int peak = 0;
  double energy = 0;

  void Add(const VoiceAudio::Frame& frame) {
    std::lock_guard<std::mutex> guard(lock);
    CHECK(frame.size() == VoiceAudio::kFrameBytes);
    frames++;
    for (size_t i = 0; i < frame.size(); i += 2) {
      const int16_t sample = static_cast<int16_t>(frame[i] | frame[i + 1] << 8);
      peak = std::max(peak, std::abs(static_cast<int>(sample)));
      energy += static_cast<double>(sample) * sample;
    }
  }
  int Frames() {
    std::lock_guard<std::mutex> guard(lock);
    return frames;
  }
  double Energy() {
    std::lock_guard<std::mutex> guard(lock);
    return energy;
  }
  int Peak() {
    std::lock_guard<std::mutex> guard(lock);
    return peak;
  }
  void Reset() {
    std::lock_guard<std::mutex> guard(lock);
    frames = peak = 0;
    energy = 0;
  }
};

static VoiceAudio::Frame Tone(int frame_index) {
  VoiceAudio::Frame frame(VoiceAudio::kFrameBytes);
  for (size_t i = 0; i < frame.size() / 2; i++) {
    const double t = (frame_index * 320 + i) / 16000.0;
    const int16_t sample = static_cast<int16_t>(12000 * std::sin(2 * M_PI * 440 * t));
    frame[2 * i] = sample & 0xff;
    frame[2 * i + 1] = (sample >> 8) & 0xff;
  }
  return frame;
}

// The energy the microphone hears, once settled, while eight seconds of
// speech-like sound play.
static double EchoHeard(VoiceAudio& audio, Heard& heard) {
  const std::vector<int16_t> sound = Speechlike(8 * 16000, 3);
  CHECK(audio.StartPlayback());
  auto next = std::chrono::steady_clock::now();
  for (size_t frame = 0; frame < 400; frame++) {
    const uint8_t* bytes = reinterpret_cast<const uint8_t*>(sound.data()) +
                           frame * VoiceAudio::kFrameBytes;
    audio.Write(VoiceAudio::Frame(bytes, bytes + VoiceAudio::kFrameBytes));
    if (frame == 250) heard.Reset();
    std::this_thread::sleep_until(next += 20ms);
  }
  const double energy = heard.Energy();
  audio.StopPlayback();
  std::this_thread::sleep_for(300ms);
  return energy;
}

int main() {
  VoiceAudio audio;
  Heard heard;
  CHECK(audio.StartCapture([&](VoiceAudio::Frame frame) { heard.Add(frame); },
                           [] { CHECK(false); }));

  // Silence until something plays. The first frames can take seconds: an idle
  // PulseAudio null sink is slow to notice a recorder on its monitor.
  for (int i = 0; i < 500 && heard.Frames() <= 10; i++) {
    std::this_thread::sleep_for(10ms);
  }
  CHECK(heard.Frames() > 10);
  CHECK(heard.Peak() < 100);

  // Written audio is heard, and Finish reports once it has played.
  CHECK(audio.StartPlayback());
  for (int i = 0; i < 25; i++) audio.Write(Tone(i));
  std::promise<bool> finished;
  const auto begun = std::chrono::steady_clock::now();
  audio.Finish([&](bool complete) { finished.set_value(complete); });
  auto result = finished.get_future();
  CHECK(result.wait_for(5s) == std::future_status::ready);
  CHECK(result.get());
  CHECK(std::chrono::steady_clock::now() - begun > 300ms);
  std::this_thread::sleep_for(200ms);
  CHECK(heard.Peak() > 6000);

  // Stopping early reports an incomplete playback at once.
  CHECK(audio.StartPlayback());
  for (int i = 0; i < 250; i++) audio.Write(Tone(i));
  std::atomic<int> stopped{-1};
  audio.Finish([&](bool complete) { stopped = complete; });
  std::this_thread::sleep_for(100ms);
  audio.StopPlayback();
  CHECK(stopped == 0);

  // Only during a call is what plays taken out of what is heard. Here the
  // microphone hears the speaker and nothing else.
  std::this_thread::sleep_for(300ms);
  const double uncancelled = EchoHeard(audio, heard);
  audio.SetCallAudio(true);
  const double in_call = EchoHeard(audio, heard);
  audio.SetCallAudio(false);
  const double after = EchoHeard(audio, heard);
  std::printf("echo in a call: %.1f dB down\n",
              10 * std::log10((uncancelled + 1) / (in_call + 1)));
  CHECK(uncancelled > 100 * in_call);
  CHECK(after > uncancelled / 4);

  // Both ringing sounds are audible, and stop.
  for (bool incoming : {true, false}) {
    std::this_thread::sleep_for(300ms);
    heard.Reset();
    incoming ? audio.Ring() : audio.RingBack();
    std::this_thread::sleep_for(500ms);
    CHECK(heard.Peak() > 1000);
    audio.StopRinging();
    std::this_thread::sleep_for(300ms);
    heard.Reset();
    std::this_thread::sleep_for(300ms);
    CHECK(heard.Peak() < 100);
  }

  // No frames arrive once capture stops.
  audio.StopCapture();
  heard.Reset();
  std::this_thread::sleep_for(200ms);
  CHECK(heard.Frames() == 0);
  std::puts("voice_audio_test passed");
  return 0;
}
