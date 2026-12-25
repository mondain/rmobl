#include "voice_audio.h"

#include "echo_canceller.h"

#include <pulse/simple.h>

#include <atomic>
#include <cmath>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

namespace {

constexpr int kRate = 16000;
constexpr size_t kFrameSamples = VoiceAudio::kFrameBytes / 2;

struct SimpleFree {
  void operator()(pa_simple* stream) const { pa_simple_free(stream); }
};
using Stream = std::unique_ptr<pa_simple, SimpleFree>;

Stream Open(pa_stream_direction_t direction, const char* name) {
  pa_sample_spec spec = {};
  spec.format = PA_SAMPLE_S16LE;
  spec.rate = kRate;
  spec.channels = 1;

  // Small buffers, to keep the delay of a call low.
  const uint32_t unset = static_cast<uint32_t>(-1);
  pa_buffer_attr buffer = {};
  buffer.maxlength = unset;
  buffer.tlength = 4 * VoiceAudio::kFrameBytes;
  buffer.prebuf = VoiceAudio::kFrameBytes;
  buffer.minreq = unset;
  buffer.fragsize = VoiceAudio::kFrameBytes;

  return Stream(pa_simple_new(nullptr, "RMobl", direction, nullptr, name, &spec,
                              nullptr, &buffer, nullptr));
}

}  // namespace

struct VoiceAudio::Impl {
  // There while a call is on. The playback and capture threads read it.
  std::shared_ptr<EchoCanceller> canceller;
  std::shared_ptr<EchoCanceller> Canceller() {
    return std::atomic_load(&canceller);
  }

  struct Capture {
    Stream stream;
    std::atomic<bool> running{true};
    std::thread thread;
  };

  struct Playback {
    Stream stream;
    std::mutex lock;
    std::condition_variable changed;
    // All guarded by lock.
    std::deque<Frame> queue;
    bool aborted = false;
    bool ended = false;
    std::function<void(bool)> done;
    std::thread thread;
  };

  struct Ringing {
    Stream stream;
    std::atomic<bool> running{true};
    std::thread thread;
  };

  std::unique_ptr<Capture> capture;
  std::unique_ptr<Playback> playback;
  std::unique_ptr<Ringing> ringing;

  static void Play(Impl* engine, Playback* target) {
    bool complete = false;
    std::unique_lock<std::mutex> guard(target->lock);
    while (!target->aborted) {
      if (!target->queue.empty()) {
        Frame frame = std::move(target->queue.front());
        target->queue.pop_front();
        guard.unlock();
        if (auto canceller = engine->Canceller()) {
          canceller->Played(frame.data(), frame.size());
        }
        const bool written = pa_simple_write(target->stream.get(), frame.data(),
                                             frame.size(), nullptr) >= 0;
        guard.lock();
        if (!written) break;
      } else if (target->done) {
        guard.unlock();
        const bool drained =
            pa_simple_drain(target->stream.get(), nullptr) >= 0;
        guard.lock();
        complete = drained && !target->aborted;
        break;
      } else {
        target->changed.wait(guard);
      }
    }
    target->ended = true;
    const std::function<void(bool)> done = std::move(target->done);
    target->done = nullptr;
    guard.unlock();
    if (done) done(complete);
  }

  // Two tones in bursts: `on` frames of sound, then `off` of silence.
  static void Sound(Ringing* target, int on, int off) {
    for (size_t index = 0; target->running; index++) {
      uint8_t frame[VoiceAudio::kFrameBytes] = {};
      if (static_cast<int>(index % (on + off)) < on) {
        for (size_t i = 0; i < kFrameSamples; i++) {
          const double t =
              static_cast<double>(index * kFrameSamples + i) / kRate;
          const int16_t sample = static_cast<int16_t>(
              4000 * (std::sin(2 * M_PI * 440 * t) +
                      std::sin(2 * M_PI * 480 * t)));
          frame[2 * i] = sample & 0xff;
          frame[2 * i + 1] = (sample >> 8) & 0xff;
        }
      }
      if (pa_simple_write(target->stream.get(), frame, sizeof(frame),
                          nullptr) < 0) {
        return;
      }
    }
  }

  bool StartRinging(int on, int off) {
    StopRinging();
    auto started = std::make_unique<Ringing>();
    started->stream = Open(PA_STREAM_PLAYBACK, "Ringing");
    if (!started->stream) return false;
    started->thread = std::thread(Sound, started.get(), on, off);
    ringing = std::move(started);
    return true;
  }

  void StopRinging() {
    if (!ringing) return;
    ringing->running = false;
    ringing->thread.join();
    ringing.reset();
  }
};

VoiceAudio::VoiceAudio() : impl_(std::make_unique<Impl>()) {}

VoiceAudio::~VoiceAudio() {
  StopCapture();
  StopPlayback();
  StopRinging();
}

bool VoiceAudio::StartCapture(std::function<void(Frame)> frame,
                              std::function<void()> failed) {
  StopCapture();
  auto started = std::make_unique<Impl::Capture>();
  started->stream = Open(PA_STREAM_RECORD, "Microphone");
  if (!started->stream) return false;
  Impl::Capture* target = started.get();
  Impl* engine = impl_.get();
  started->thread = std::thread([engine, target, frame, failed] {
    while (target->running) {
      Frame heard(kFrameBytes);
      if (pa_simple_read(target->stream.get(), heard.data(), heard.size(),
                         nullptr) < 0) {
        if (target->running) failed();
        return;
      }
      if (auto canceller = engine->Canceller()) {
        canceller->Heard(heard.data(), heard.size());
      }
      if (target->running) frame(std::move(heard));
    }
  });
  impl_->capture = std::move(started);
  return true;
}

void VoiceAudio::StopCapture() {
  if (!impl_->capture) return;
  impl_->capture->running = false;
  impl_->capture->thread.join();
  impl_->capture.reset();
}

bool VoiceAudio::StartPlayback() {
  StopPlayback();
  auto started = std::make_unique<Impl::Playback>();
  started->stream = Open(PA_STREAM_PLAYBACK, "Voice");
  if (!started->stream) return false;
  started->thread = std::thread(Impl::Play, impl_.get(), started.get());
  impl_->playback = std::move(started);
  return true;
}

void VoiceAudio::Write(Frame frame) {
  Impl::Playback* target = impl_->playback.get();
  if (!target || frame.empty()) return;
  std::lock_guard<std::mutex> guard(target->lock);
  target->queue.push_back(std::move(frame));
  target->changed.notify_one();
}

void VoiceAudio::Finish(std::function<void(bool)> done) {
  Impl::Playback* target = impl_->playback.get();
  if (target) {
    std::lock_guard<std::mutex> guard(target->lock);
    if (!target->ended && !target->done) {
      target->done = std::move(done);
      target->changed.notify_one();
      return;
    }
  }
  done(false);
}

void VoiceAudio::StopPlayback() {
  if (!impl_->playback) return;
  {
    std::lock_guard<std::mutex> guard(impl_->playback->lock);
    impl_->playback->aborted = true;
    impl_->playback->changed.notify_one();
  }
  impl_->playback->thread.join();
  impl_->playback.reset();
}

void VoiceAudio::SetCallAudio(bool on) {
  std::shared_ptr<EchoCanceller> canceller;
  if (on) canceller = EchoCanceller::Create();
  std::atomic_store(&impl_->canceller, std::move(canceller));
}

void VoiceAudio::Ring() { impl_->StartRinging(50, 50); }

void VoiceAudio::RingBack() { impl_->StartRinging(100, 200); }

void VoiceAudio::StopRinging() { impl_->StopRinging(); }
