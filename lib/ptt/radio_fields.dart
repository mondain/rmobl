import 'package:flutter/material.dart';

import '../radio/air.dart';
import '../radio/radio_settings.dart';

/// Below this many bits per second, presence alone strains an airtime limit.
const _slow = 5000;

/// The radio settings as typed. Nothing is filled in for the operator.
class RadioFieldControllers {
  final frequency = TextEditingController();
  final bandwidth = TextEditingController();
  final spreadingFactor = TextEditingController();
  final codingRate = TextEditingController();
  final txPower = TextEditingController();
  final airtimeShort = TextEditingController();
  final airtimeLong = TextEditingController();

  List<TextEditingController> get all => [
    frequency,
    bandwidth,
    spreadingFactor,
    codingRate,
    txPower,
    airtimeShort,
    airtimeLong,
  ];

  /// Null until every required field holds a number, and any limit given does.
  RadioSettings? read() {
    double? number(TextEditingController c) {
      final value = double.tryParse(c.text.trim());
      return value != null && value.isFinite ? value : null;
    }

    int? whole(TextEditingController c) => int.tryParse(c.text.trim());
    final mhz = number(frequency);
    final khz = number(bandwidth);
    final sf = whole(spreadingFactor);
    final cr = whole(codingRate);
    final power = whole(txPower);
    if (mhz == null ||
        khz == null ||
        sf == null ||
        cr == null ||
        power == null ||
        (airtimeShort.text.trim().isNotEmpty && number(airtimeShort) == null) ||
        (airtimeLong.text.trim().isNotEmpty && number(airtimeLong) == null)) {
      return null;
    }
    return RadioSettings(
      frequency: (mhz * 1e6).round(),
      bandwidth: (khz * 1e3).round(),
      spreadingFactor: sf,
      codingRate: cr,
      txPower: power,
      airtimeShort: number(airtimeShort),
      airtimeLong: number(airtimeLong),
    );
  }

  void dispose() {
    for (final controller in all) {
      controller.dispose();
    }
  }
}

class RadioFields extends StatelessWidget {
  const RadioFields({
    required this.controllers,
    required this.enabled,
    super.key,
  });

  final RadioFieldControllers controllers;
  final bool enabled;

  Widget _field(
    TextEditingController controller,
    String label, {
    bool whole = false,
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    enabled: enabled,
    keyboardType: TextInputType.numberWithOptions(decimal: !whole),
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      final text = (value ?? '').trim();
      if (text.isEmpty) return optional ? null : 'Required';
      final number = whole ? int.tryParse(text) : double.tryParse(text);
      return number == null || !number.isFinite ? 'Enter a number' : null;
    },
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Use only settings you are allowed to transmit with where you are.',
      ),
      _field(controllers.frequency, 'Frequency (MHz)'),
      _field(controllers.bandwidth, 'Bandwidth (kHz)'),
      _field(controllers.spreadingFactor, 'Spreading factor', whole: true),
      _field(controllers.codingRate, 'Coding rate (4/x)', whole: true),
      _field(controllers.txPower, 'TX power (dBm)', whole: true),
      _field(
        controllers.airtimeShort,
        'Short airtime limit % (optional)',
        optional: true,
      ),
      _field(
        controllers.airtimeLong,
        'Long airtime limit % (optional)',
        optional: true,
      ),
      const Text(
        'Reticulum-C firmware applies only the smaller limit, over an hour.',
      ),
      ListenableBuilder(
        listenable: Listenable.merge(controllers.all),
        builder: (context, _) {
          final settings = controllers.read();
          if (settings == null ||
              settings.problem != null ||
              radioBitrate(settings) >= _slow) {
            return const SizedBox.shrink();
          }
          return Text(
            "At these settings, presence messages may use up the radio's "
            'airtime limit.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          );
        },
      ),
    ],
  );
}
