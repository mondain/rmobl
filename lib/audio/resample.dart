import 'dart:math';
import 'dart:typed_data';

// Between the 16 kHz the app records and plays and the 8 kHz Codec2 codes.

const _taps = 63;

/// A low-pass below half of 8 kHz, for samples at 16 kHz: a windowed sinc
/// cutting off at 3.6 kHz.
final List<double> _lowPass = () {
  const cutoff = 3600 / 16000;
  final raw = [
    for (var i = 0; i < _taps; i++)
      () {
        final n = i - (_taps - 1) / 2;
        final sinc = n == 0 ? 2 * cutoff : sin(2 * pi * cutoff * n) / (pi * n);
        return sinc * (0.54 - 0.46 * cos(2 * pi * i / (_taps - 1)));
      }(),
  ];
  final gain = raw.fold<double>(0, (sum, tap) => sum + tap);
  return [for (final tap in raw) tap / gain];
}();

/// The filter, which remembers the samples before the ones it is given.
class _Filter {
  final _history = Float64List(_taps);
  int _at = 0;

  void push(num sample) {
    _history[_at] = sample.toDouble();
    _at = (_at + 1) % _taps;
  }

  int value(double gain) {
    var sum = 0.0;
    for (var i = 0; i < _taps; i++) {
      sum += _lowPass[i] * _history[(_at + i) % _taps];
    }
    return (sum * gain).round().clamp(-32768, 32767);
  }
}

/// 16 kHz to 8 kHz. Use one per stream, as it carries over between calls.
class Downsampler {
  final _filter = _Filter();

  /// [pcm] has an even number of samples.
  Int16List add(Int16List pcm) {
    final out = Int16List(pcm.length ~/ 2);
    for (var i = 0; i < pcm.length; i++) {
      _filter.push(pcm[i]);
      if (i.isOdd) out[i ~/ 2] = _filter.value(1);
    }
    return out;
  }
}

/// 8 kHz to 16 kHz. Use one per stream, as it carries over between calls.
class Upsampler {
  final _filter = _Filter();

  Int16List add(Int16List pcm) {
    final out = Int16List(pcm.length * 2);
    for (var i = 0; i < out.length; i++) {
      // A zero between each pair, so twice the gain.
      _filter.push(i.isEven ? pcm[i ~/ 2] : 0);
      out[i] = _filter.value(2);
    }
    return out;
  }
}
