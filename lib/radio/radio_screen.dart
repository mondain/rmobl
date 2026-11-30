import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'radio_platform.dart';
import 'radio_settings.dart';
import 'reticulum_node.dart';
import 'rnode.dart';

enum _Link { off, connecting, on }

typedef _Heard = ({String destination, int? rssi, double? snr});

/// How many announced destinations are kept on screen.
const _heardLimit = 50;

class RadioScreen extends StatefulWidget {
  const RadioScreen({required this.platform, super.key});

  final RadioPlatform platform;

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  final _form = GlobalKey<FormState>();
  final _frequency = TextEditingController();
  final _bandwidth = TextEditingController();
  final _spreadingFactor = TextEditingController();
  final _codingRate = TextEditingController();
  final _txPower = TextEditingController();
  final _heard = <_Heard>[];
  _Link _link = _Link.off;
  RNode? _radio;
  ReticulumNode? _node;
  String? _problem;

  @override
  void dispose() {
    unawaited(_radio?.stop());
    _frequency.dispose();
    _bandwidth.dispose();
    _spreadingFactor.dispose();
    _codingRate.dispose();
    _txPower.dispose();
    super.dispose();
  }

  RadioSettings _settings() => RadioSettings(
    frequency: (double.parse(_frequency.text.trim()) * 1e6).round(),
    bandwidth: (double.parse(_bandwidth.text.trim()) * 1e3).round(),
    spreadingFactor: int.parse(_spreadingFactor.text.trim()),
    codingRate: int.parse(_codingRate.text.trim()),
    txPower: int.parse(_txPower.text.trim()),
  );

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) return;
    final settings = _settings();
    final invalid = settings.problem;
    if (invalid != null) {
      setState(() => _problem = invalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _link = _Link.connecting;
      _problem = null;
    });
    try {
      // The browser only shows its port chooser directly after a user action,
      // so this comes before anything else that waits.
      final port = await widget.platform.choosePort();
      if (port == null) {
        if (mounted) setState(() => _link = _Link.off);
        return;
      }
      final ReticulumNode node;
      try {
        node = await widget.platform.loadNode();
      } catch (_) {
        await port.close();
        rethrow;
      }
      final radio = await RNode.start(port, settings);
      if (!mounted) {
        await radio.stop();
        return;
      }
      radio.packets.listen(
        _receive,
        onError: (Object error) => _lost(error.toString()),
      );
      setState(() {
        _radio = radio;
        _node = node;
        _link = _Link.on;
      });
    } on RNodeException catch (error) {
      _lost(error.message);
    } catch (_) {
      _lost('Could not open the radio');
    }
  }

  void _receive(RadioPacket packet) {
    final destination = _node?.readAnnounce(packet.data);
    if (destination == null || !mounted) return;
    final hex = _hex(destination);
    setState(() {
      _heard.removeWhere((heard) => heard.destination == hex);
      _heard.insert(0, (destination: hex, rssi: packet.rssi, snr: packet.snr));
      if (_heard.length > _heardLimit) _heard.removeLast();
    });
  }

  void _lost(String reason) {
    if (!mounted) return;
    setState(() {
      _radio = null;
      _link = _Link.off;
      _problem = reason;
    });
  }

  Future<void> _announce() async {
    try {
      await _radio!.send(_node!.announce(DateTime.now()));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Announce passed to the radio')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _problem = 'Could not send the announce');
    }
  }

  Future<void> _disconnect() async {
    final radio = _radio;
    setState(() {
      _radio = null;
      _link = _Link.off;
      _problem = null;
    });
    await radio?.stop();
  }

  static String _hex(Uint8List bytes) =>
      [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

  Widget _field(
    TextEditingController controller,
    String label, {
    bool whole = true,
  }) => TextFormField(
    controller: controller,
    enabled: _link == _Link.off,
    keyboardType: TextInputType.numberWithOptions(decimal: !whole),
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      final text = (value ?? '').trim();
      if (text.isEmpty) return 'Required';
      final number = whole ? int.tryParse(text) : double.tryParse(text);
      return number == null || !number.isFinite ? 'Enter a number' : null;
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final node = _node;
    return Scaffold(
      appBar: AppBar(title: const Text('Radio')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Connect an RNode by USB. Use only settings you are '
                    'allowed to transmit with where you are.',
                  ),
                  Form(
                    key: _form,
                    child: Column(
                      children: [
                        _field(_frequency, 'Frequency (MHz)', whole: false),
                        _field(_bandwidth, 'Bandwidth (kHz)', whole: false),
                        _field(_spreadingFactor, 'Spreading factor'),
                        _field(_codingRate, 'Coding rate (4/x)'),
                        _field(_txPower, 'TX power (dBm)'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_problem != null)
                    Text(
                      _problem!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (_link == _Link.on && node != null) ...[
                    const Text('Radio on'),
                    const SizedBox(height: 8),
                    const Text('Your destination for this session'),
                    SelectableText(_hex(node.destination)),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _announce,
                      child: const Text('Send announce'),
                    ),
                    TextButton(
                      onPressed: _disconnect,
                      child: const Text('Disconnect'),
                    ),
                  ] else
                    FilledButton(
                      onPressed: _link == _Link.off ? _connect : null,
                      child: Text(
                        _link == _Link.off ? 'Connect' : 'Connecting',
                      ),
                    ),
                  const SizedBox(height: 24),
                  Text('Announces heard', style: theme.textTheme.titleMedium),
                  if (_heard.isEmpty) const Text('None yet'),
                  for (final heard in _heard)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: SelectableText(heard.destination),
                      subtitle: heard.rssi == null || heard.snr == null
                          ? null
                          : Text(
                              'RSSI ${heard.rssi} dBm, '
                              'SNR ${heard.snr!.toStringAsFixed(1)} dB',
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
