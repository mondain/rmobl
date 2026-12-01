/// LoRa parameters chosen by the operator. There are deliberately no defaults:
/// what may be transmitted depends on the region and licence.
class RadioSettings {
  const RadioSettings({
    required this.frequency,
    required this.bandwidth,
    required this.spreadingFactor,
    required this.codingRate,
    required this.txPower,
    this.airtimeShort,
    this.airtimeLong,
  });

  /// In Hz.
  final int frequency;

  /// In Hz.
  final int bandwidth;
  final int spreadingFactor;

  /// The denominator of 4/x.
  final int codingRate;

  /// In dBm.
  final int txPower;

  /// Short and long term airtime limits in percent. Left null, the radio's own
  /// setting stands.
  final double? airtimeShort, airtimeLong;

  /// Why these values cannot be sent to a radio, or null. The radio applies
  /// its own, narrower limits.
  String? get problem {
    if (frequency < 137000000 || frequency > 2500000000) {
      return 'Frequency must be 137 to 2500 MHz';
    }
    if (bandwidth < 7800 || bandwidth > 1625000) {
      return 'Bandwidth must be 7.8 to 1625 kHz';
    }
    if (spreadingFactor < 5 || spreadingFactor > 12) {
      return 'Spreading factor must be 5 to 12';
    }
    if (codingRate < 5 || codingRate > 8) return 'Coding rate must be 5 to 8';
    if (txPower < 0 || txPower > 37) return 'TX power must be 0 to 37 dBm';
    for (final limit in [airtimeShort, airtimeLong]) {
      if (limit != null && !(limit > 0 && limit <= 100)) {
        return 'Airtime limits must be above 0 and at most 100 percent';
      }
    }
    return null;
  }
}
