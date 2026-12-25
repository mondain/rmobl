#include "echo_canceller.h"

#include <modules/audio_processing/include/audio_processing.h>

#include <cstdio>
#include <cstring>

namespace {

constexpr int kRate = 16000;
constexpr size_t kChunkSamples = kRate / 100;  // The library takes 10 ms.
constexpr size_t kChunkBytes = kChunkSamples * 2;

}  // namespace

struct EchoCanceller::Impl {
  rtc::scoped_refptr<webrtc::AudioProcessing> processing;
  const webrtc::StreamConfig format{kRate, 1};
  // What was played and does not yet make a chunk. Only Played touches it.
  uint8_t pending[kChunkBytes];
  size_t pending_bytes = 0;
};

std::unique_ptr<EchoCanceller> EchoCanceller::Create() {
  std::unique_ptr<Impl> impl(new Impl);
  impl->processing = webrtc::AudioProcessingBuilder().Create();
  if (!impl->processing) {
    std::fputs("RMobl: no echo cancellation: it could not be set up\n", stderr);
    return nullptr;
  }
  webrtc::AudioProcessing::Config config;
  config.echo_canceller.enabled = true;
  config.echo_canceller.mobile_mode = false;
  config.high_pass_filter.enabled = true;
  impl->processing->ApplyConfig(config);
  return std::unique_ptr<EchoCanceller>(new EchoCanceller(std::move(impl)));
}

EchoCanceller::EchoCanceller(std::unique_ptr<Impl> impl)
    : impl_(std::move(impl)) {}

EchoCanceller::~EchoCanceller() = default;

void EchoCanceller::Played(const uint8_t* pcm, size_t bytes) {
  while (bytes > 0) {
    const size_t taken = std::min(bytes, kChunkBytes - impl_->pending_bytes);
    std::memcpy(impl_->pending + impl_->pending_bytes, pcm, taken);
    impl_->pending_bytes += taken;
    pcm += taken;
    bytes -= taken;
    if (impl_->pending_bytes < kChunkBytes) return;
    int16_t chunk[kChunkSamples], unused[kChunkSamples];
    std::memcpy(chunk, impl_->pending, kChunkBytes);
    impl_->processing->ProcessReverseStream(chunk, impl_->format,
                                            impl_->format, unused);
    impl_->pending_bytes = 0;
  }
}

void EchoCanceller::Heard(uint8_t* pcm, size_t bytes) {
  for (size_t at = 0; at + kChunkBytes <= bytes; at += kChunkBytes) {
    int16_t heard[kChunkSamples], cleaned[kChunkSamples];
    std::memcpy(heard, pcm + at, kChunkBytes);
    // No delay is given: AEC3 finds it.
    impl_->processing->set_stream_delay_ms(0);
    if (impl_->processing->ProcessStream(heard, impl_->format, impl_->format,
                                         cleaned) ==
        webrtc::AudioProcessing::kNoError) {
      std::memcpy(pcm + at, cleaned, kChunkBytes);
    }
  }
}
