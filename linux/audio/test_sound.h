#ifndef RMOBL_TEST_SOUND_H_
#define RMOBL_TEST_SOUND_H_

#include <cstdint>
#include <vector>

// Noise that rises and falls like syllables, the same for the same seed.
inline std::vector<int16_t> Speechlike(size_t samples, uint32_t seed) {
  std::vector<int16_t> sound(samples);
  uint32_t state = seed * 2654435761u;
  double smooth = 0, level = 0, target = 0;
  for (size_t i = 0; i < samples; i++) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    if (i % 2400 == 0) target = (state >> 8) % 4 == 0 ? 0 : 3000 + state % 9000;
    level += (target - level) / 200;
    smooth += (static_cast<int32_t>(state) / 2147483648.0 - smooth) * 0.5;
    sound[i] = static_cast<int16_t>(smooth * level);
  }
  return sound;
}

#endif  // RMOBL_TEST_SOUND_H_
