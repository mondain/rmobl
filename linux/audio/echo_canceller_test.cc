// Runs on synthetic audio, so it needs no sound devices.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "echo_canceller.h"
#include "test_sound.h"

#define CHECK(condition)                                            \
  do {                                                              \
    if (!(condition)) {                                             \
      std::fprintf(stderr, "line %d: %s\n", __LINE__, #condition);  \
      std::exit(1);                                                 \
    }                                                               \
  } while (0)

constexpr size_t kFrame = 320;            // 20 ms of samples
constexpr size_t kDelay = 80 * 16;        // speaker to microphone, 80 ms
constexpr size_t kSeconds = 12 * 16000;
constexpr size_t kSettled = 5 * 16000;

static double Db(double energy_out, double energy_in) {
  return 10 * std::log10((energy_out + 1) / (energy_in + 1));
}

// Feeds the canceller and returns how much quieter, in dB, the microphone's
// sound comes out once it has settled. played_piece is the size, in bytes, of
// the pieces the speaker's sound is given in.
static double Removed(const std::vector<int16_t>& speaker,
                      const std::vector<int16_t>& microphone,
                      size_t played_piece) {
  auto canceller = EchoCanceller::Create();
  CHECK(canceller);
  double in = 0, out = 0;
  size_t played = 0;
  for (size_t at = 0; at + kFrame <= microphone.size(); at += kFrame) {
    const size_t due = (at + kFrame) * 2;
    while (played < due) {
      const size_t bytes = std::min(played_piece, speaker.size() * 2 - played);
      canceller->Played(
          reinterpret_cast<const uint8_t*>(speaker.data()) + played, bytes);
      played += bytes;
    }
    std::vector<int16_t> frame(microphone.begin() + at,
                               microphone.begin() + at + kFrame);
    canceller->Heard(reinterpret_cast<uint8_t*>(frame.data()), kFrame * 2);
    if (at < kSettled) continue;
    for (size_t i = 0; i < kFrame; i++) {
      in += std::pow(microphone[at + i], 2);
      out += std::pow(frame[i], 2);
    }
  }
  return Db(in, out);
}

int main() {
  const std::vector<int16_t> speech = Speechlike(kSeconds, 1);
  const std::vector<int16_t> silence(kSeconds, 0);
  std::vector<int16_t> echo(kSeconds, 0);
  for (size_t i = kDelay; i < kSeconds; i++) echo[i] = speech[i - kDelay] / 3;

  const double echo_removed = Removed(speech, echo, 640);
  std::printf("echo removed: %.1f dB\n", echo_removed);
  CHECK(echo_removed > 20);

  // The speaker's sound need not arrive in whole 10 ms pieces.
  CHECK(Removed(speech, echo, 222) > 20);

  // Speech at the microphone comes through while the speaker is silent.
  const double speech_lost = Removed(silence, Speechlike(kSeconds, 2), 640);
  std::printf("speech lost: %.1f dB\n", speech_lost);
  CHECK(speech_lost < 6);
  std::puts("echo_canceller_test passed");
  return 0;
}
