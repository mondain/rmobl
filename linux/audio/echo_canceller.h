#ifndef RMOBL_ECHO_CANCELLER_H_
#define RMOBL_ECHO_CANCELLER_H_

#include <cstddef>
#include <cstdint>
#include <memory>

// Takes what the speaker plays out of what the microphone hears, with WebRTC's
// AEC3. Audio is mono 16-bit PCM at 16 kHz. Played and Heard may each be called
// from a thread of its own.
class EchoCanceller {
 public:
  // Returns null, and says why on stderr, if it cannot be set up.
  static std::unique_ptr<EchoCanceller> Create();
  ~EchoCanceller();

  // What is on its way to the speaker, in any number of bytes.
  void Played(const uint8_t* pcm, size_t bytes);
  // Cleans a frame from the microphone in place. Its size is a multiple of
  // 10 ms.
  void Heard(uint8_t* pcm, size_t bytes);

 private:
  struct Impl;
  explicit EchoCanceller(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
};

#endif  // RMOBL_ECHO_CANCELLER_H_
