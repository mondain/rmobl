import 'dart:math';

import 'air.dart';
import 'radio_settings.dart';

/// How voice is coded for a radio, best first. The [id] names it on the link.
enum RadioVoice {
  opus8(1, 20, 20, 'Opus 8 kbit/s'),
  opus6(2, 20, 15, 'Opus 6 kbit/s'),
  codec3200(3, 20, 8, 'Codec2 3200'),
  codec2400(4, 20, 6, 'Codec2 2400'),
  codec1600(5, 40, 8, 'Codec2 1600'),
  codec1200(6, 40, 6, 'Codec2 1200'),
  codec700(7, 40, 4, 'Codec2 700C');

  const RadioVoice(this.id, this.frameMs, this.frameBytes, this.label);

  final int id;

  /// The audio one coded frame holds, and its size.
  final int frameMs, frameBytes;
  final String label;

  static RadioVoice? of(int id) =>
      values.where((voice) => voice.id == id).firstOrNull;
}

/// The mode, and the coded frames sent in one packet.
typedef VoicePlan = ({RadioVoice voice, int frames});

Duration bundleLength(VoicePlan plan) =>
    Duration(milliseconds: plan.frames * plan.voice.frameMs);

/// The most audio one link packet carries.
const maxVoiceBytes = 396;
const _shortest = Duration(milliseconds: 240);
const _longest = Duration(milliseconds: 1500);

/// The most of the channel speech may take, in percent.
const _share = 70;

/// The best mode these settings can carry as it is spoken, or null.
VoicePlan? chooseVoice(RadioSettings settings) {
  for (final voice in RadioVoice.values) {
    for (var frames = 1; frames * voice.frameBytes <= maxVoiceBytes; frames++) {
      final plan = (voice: voice, frames: frames);
      final length = bundleLength(plan);
      if (length < _shortest) continue;
      if (length > _longest) break;
      final needed = radioPacketTime(settings, frames * voice.frameBytes);
      if (needed.inMicroseconds * 100 <= length.inMicroseconds * _share) {
        return plan;
      }
    }
  }
  return null;
}

/// How long the radio needs for a link packet carrying [audioBytes] of voice:
/// the average wait for a clear channel and the time on air, as Reticulum-C's
/// firmware does both.
Duration radioPacketTime(RadioSettings settings, int audioBytes) {
  // A 4 byte voice header, padded to whole cipher blocks, inside the link
  // packet's header, initialisation vector and check.
  final size = 19 + 16 + ((4 + audioBytes) ~/ 16 + 1) * 16 + 32;
  // The radio splits a packet above 254 bytes, with a header byte on each part.
  final air = size <= 254
      ? _frameMicros(settings, size + 1)
      : _frameMicros(settings, 255) + _frameMicros(settings, size - 253);
  return Duration(microseconds: (air + _accessMicros(settings)).round());
}

double _symbolMicros(RadioSettings settings) =>
    (1 << settings.spreadingFactor) * 1000000 / settings.bandwidth;

/// Rates above this use a shorter preamble and shorter slots.
bool _fast(RadioSettings settings) => radioBitrate(settings) > 30000;

double _frameMicros(RadioSettings settings, int bytes) {
  final factor = settings.spreadingFactor;
  final symbol = _symbolMicros(settings);
  final preamble = max(18, ((_fast(settings) ? 6000 : 24000) / symbol).ceil());
  final optimised = (1 << factor) ~/ (settings.bandwidth ~/ 1000) > 16 ? 1 : 0;
  final bits = 8 * bytes - 4 * factor + (factor >= 7 ? 28 : 20) + 16;
  final blocks = bits > 0 ? (bits / (4 * (factor - 2 * optimised))).ceil() : 0;
  final symbols =
      preamble + (factor >= 7 ? 4.25 : 6.25) + 8 + blocks * settings.codingRate;
  return symbols * symbol;
}

/// Two slots of silence and then, on average, seven more.
double _accessMicros(RadioSettings settings) {
  var slot = (_symbolMicros(settings) * 12 / 1000).floor();
  if (slot > 100) slot = 100;
  if (slot < 24) slot = _fast(settings) ? 6 : 24;
  return 9 * slot * 1000;
}
