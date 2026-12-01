import 'radio_settings.dart';

/// The on-air rate in bits per second, `SF * (4 / CR) * bandwidth / 2^SF`,
/// rounded as Reticulum rounds it.
int radioBitrate(RadioSettings settings) {
  final divisor = settings.codingRate << settings.spreadingFactor;
  final rate =
      (settings.spreadingFactor * 4 * settings.bandwidth + divisor ~/ 2) ~/
      divisor;
  return rate < 1 ? 1 : rate;
}
