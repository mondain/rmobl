import 'dart:async';

import 'package:flutter/material.dart';

import '../call/call_controller.dart';
import '../network/packet_transport.dart';
import '../radio/serial_devices.dart';
import 'connection_settings.dart';
import 'identity_dialogs.dart';
import 'ptt_session.dart';
import 'radio_connection.dart';
import 'radio_fields.dart';

/// The network connection and peer list for live push-to-talk.
class PttPanel extends StatefulWidget {
  const PttPanel({
    required this.session,
    required this.onPeer,
    required this.names,
    required this.onAccept,
    required this.onAlwaysAccept,
    required this.store,
    this.serial,
    this.bluetooth,
    super.key,
  });

  /// Remembers how the last connection was made.
  final ConnectionStore store;

  /// USB radios, or null where there are none to offer.
  final SerialDevices? serial;

  /// Bluetooth radios, or null where there are none to offer.
  final SerialDevices? bluetooth;
  final PttSession session;
  final ValueChanged<String> onPeer;

  /// Contact names by destination.
  final Map<String, String> names;

  /// Asks to accept a caller now and from now on.
  final ValueChanged<String> onAccept;
  final ValueChanged<String> onAlwaysAccept;

  @override
  State<PttPanel> createState() => _PttPanelState();
}

class _PttPanelState extends State<PttPanel> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '4242');
  final _radio = RadioFieldControllers();
  final _form = GlobalKey<FormState>();
  ConnectionKind _kind = ConnectionKind.server;
  List<SerialDevice> _devices = [];
  SerialDevice? _device;
  // The name of the device chosen last for each kind, to choose it again.
  final _chosen = <ConnectionKind, String>{};
  bool _listing = false;
  // Why the devices could not be listed.
  String? _listProblem;
  String? _problem;
  // Set once the user has chosen or typed, so that nothing overwrites it.
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _radio.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await widget.store.read();
    if (!mounted) return;
    if (saved != null &&
        !_touched &&
        _host.text.isEmpty &&
        _radio.frequency.text.isEmpty) {
      setState(() {
        if (_source(saved.kind) != null) _kind = saved.kind;
        _host.text = saved.host;
        _port.text = saved.port;
        _chosen[ConnectionKind.usbRadio] = saved.device;
        _chosen[ConnectionKind.bluetoothRadio] = saved.bluetoothDevice;
        _radio.frequency.text = saved.frequency;
        _radio.bandwidth.text = saved.bandwidth;
        _radio.spreadingFactor.text = saved.spreadingFactor;
        _radio.codingRate.text = saved.codingRate;
        _radio.txPower.text = saved.txPower;
        _radio.airtimeShort.text = saved.airtimeShort;
        _radio.airtimeLong.text = saved.airtimeLong;
      });
    }
    if (_kind != ConnectionKind.server) await _look();
  }

  SerialDevices? _source(ConnectionKind kind) => switch (kind) {
    ConnectionKind.server => null,
    ConnectionKind.usbRadio => widget.serial,
    ConnectionKind.bluetoothRadio => widget.bluetooth,
  };

  /// Lists the devices of the chosen kind, choosing the remembered one if it
  /// is there.
  Future<void> _look() async {
    final kind = _kind;
    setState(() {
      _listing = true;
      _listProblem = null;
    });
    var devices = <SerialDevice>[];
    String? problem;
    try {
      devices = await _source(kind)!.list();
    } on ConnectionException catch (error) {
      problem = error.message;
    } catch (_) {
      // Shown as no devices.
    }
    // The list of another kind than the one now chosen is of no use.
    if (!mounted || kind != _kind) return;
    setState(() {
      _listing = false;
      _listProblem = problem;
      _devices = devices;
      final wanted = _device?.name ?? _chosen[kind];
      // The same device if it is still there, as two can share a name.
      _device = devices.contains(_device)
          ? _device
          : devices.where((d) => d.name == wanted).firstOrNull;
    });
  }

  void _choose(ConnectionKind kind) {
    setState(() {
      _touched = true;
      _kind = kind;
      _problem = null;
      _devices = [];
      _device = null;
      _listing = false;
      _listProblem = null;
    });
    if (kind != ConnectionKind.server) unawaited(_look());
  }

  Future<void> _save() => widget.store.write(
    ConnectionSettings(
      kind: _kind,
      host: _host.text,
      port: _port.text,
      device: _chosen[ConnectionKind.usbRadio] ?? '',
      bluetoothDevice: _chosen[ConnectionKind.bluetoothRadio] ?? '',
      frequency: _radio.frequency.text,
      bandwidth: _radio.bandwidth.text,
      spreadingFactor: _radio.spreadingFactor.text,
      codingRate: _radio.codingRate.text,
      txPower: _radio.txPower.text,
      airtimeShort: _radio.airtimeShort.text,
      airtimeLong: _radio.airtimeLong.text,
    ),
  );

  void _connect() {
    if (_kind == ConnectionKind.server) {
      unawaited(_save());
      unawaited(widget.session.connect(_host.text, _port.text));
      return;
    }
    // Nothing is opened, let alone transmitted, with a setting missing.
    if (!_form.currentState!.validate()) return;
    final settings = _radio.read();
    final device = _device;
    final bluetooth = _kind == ConnectionKind.bluetoothRadio;
    final problem = settings == null
        ? 'Check the radio settings.'
        : settings.problem ??
              (device != null
                  ? null
                  : bluetooth
                  ? 'Choose a Bluetooth radio.'
                  : 'Choose a USB device.');
    setState(() => _problem = problem);
    if (problem != null) return;
    FocusScope.of(context).unfocus();
    _chosen[_kind] = device!.name;
    unawaited(_save());
    final devices = _source(_kind)!;
    unawaited(
      widget.session.open(
        radioConnection(
          (cancelled) => openChosen(devices, device, cancelled: cancelled),
          settings!,
          // A board on USB may restart when its port is opened.
          settle: bluetooth ? Duration.zero : const Duration(seconds: 2),
          cancel: devices.cancel,
        ),
      ),
    );
  }

  List<Widget> _server(bool disconnected) => [
    Row(
      children: [
        Expanded(
          flex: 3,
          child: TextField(
            controller: _host,
            enabled: disconnected,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Host',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _port,
            enabled: disconnected,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Port',
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _radioChoice(bool disconnected) => [
    for (final device in _devices)
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        enabled: disconnected,
        selected: device == _device,
        leading: Icon(
          device == _device
              ? Icons.radio_button_checked
              : Icons.radio_button_unchecked,
        ),
        title: Text(device.name),
        onTap: () => setState(() {
          _touched = true;
          _device = device;
          _chosen[_kind] = device.name;
          _problem = null;
        }),
      ),
    if (_listProblem case final problem?)
      Text(
        problem,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      )
    else if (_devices.isEmpty && !_listing)
      Text(_source(_kind)!.noneFound),
    if (disconnected)
      TextButton(
        onPressed: () => unawaited(_look()),
        child: const Text('Refresh'),
      ),
    Form(
      key: _form,
      child: RadioFields(controllers: _radio, enabled: disconnected),
    ),
    if (_problem != null)
      Text(
        _problem!,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final disconnected = session.state == PttState.disconnected;
    // While connected, what is in use rather than what is selected.
    final radio = disconnected
        ? _kind != ConnectionKind.server
        : session.overRadio;
    final target = radio ? 'radio' : 'server';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.serial != null || widget.bluetooth != null) ...[
          SegmentedButton<ConnectionKind>(
            segments: [
              const ButtonSegment(
                value: ConnectionKind.server,
                label: Text('Server'),
              ),
              if (widget.serial != null)
                const ButtonSegment(
                  value: ConnectionKind.usbRadio,
                  label: Text('USB radio'),
                ),
              if (widget.bluetooth != null)
                const ButtonSegment(
                  value: ConnectionKind.bluetoothRadio,
                  label: Text('Bluetooth radio'),
                ),
            ],
            selected: {_kind},
            showSelectedIcon: false,
            onSelectionChanged: disconnected
                ? (selection) => _choose(selection.single)
                : null,
          ),
          const SizedBox(height: 8),
        ],
        if (_kind == ConnectionKind.server)
          ..._server(disconnected)
        else
          ..._radioChoice(disconnected),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: switch (session.state) {
            PttState.disconnected => _connect,
            PttState.disconnecting => null,
            _ => session.disconnect,
          },
          child: Text(switch (session.state) {
            PttState.disconnected => 'Connect to $target',
            PttState.disconnecting => 'Disconnecting',
            _ => 'Disconnect from $target',
          }),
        ),
        if (session.inCall)
          FilledButton.tonal(
            onPressed: session.hangUp,
            child: const Text('Disconnect from peer'),
          ),
        if (session.preparing)
          const Text(
            'Preparing to be discoverable. This takes a moment the first time.',
            textAlign: TextAlign.center,
          ),
        if (session.overRadio && session.state == PttState.connected) ...[
          if (session.radioVoice case final voice?) ...[
            Text(
              'Voice: ${voice.voice.label}, about '
              '${(session.radioDelay.inMilliseconds / 1000).toStringAsFixed(1)}'
              ' s behind',
              textAlign: TextAlign.center,
            ),
            if (!session.airtimeLimited)
              const Text(
                'No airtime limit is set: the radio may allow under a minute '
                'of talking an hour.',
                textAlign: TextAlign.center,
              ),
          ] else
            const Text(
              'Voice is not available at these settings.',
              textAlign: TextAlign.center,
            ),
          TextButton(
            onPressed: session.announce,
            child: const Text('Announce again'),
          ),
        ],
        if (disconnected)
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => unawaited(exportIdentity(context, session)),
                  child: const Text('Export identity'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => unawaited(importIdentity(context, session)),
                  child: const Text('Import identity'),
                ),
              ),
            ],
          ),
        if (!disconnected && session.destination != null) ...[
          const SizedBox(height: 12),
          const Text('Your destination'),
          SelectableText(session.destination!),
        ],
        if (session.caller case final caller?) ...[
          const SizedBox(height: 12),
          Semantics(liveRegion: true, child: const Text('Incoming caller')),
          if (widget.names[caller] case final name?) Text(name),
          SelectableText(caller),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => widget.onAccept(caller),
                  child: const Text('Accept'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => session.decline(caller),
                  child: const Text('Decline'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: () => widget.onAlwaysAccept(caller),
            child: const Text('Always accept'),
          ),
        ],
        for (final peer in session.peers)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              peer == session.linkedPeer ? Icons.link : Icons.person_outline,
            ),
            title: Text(widget.names[peer] ?? peer),
            subtitle: widget.names.containsKey(peer) ? Text(peer) : null,
            onTap:
                session.talking ||
                    (session.calls?.state ?? CallState.idle) != CallState.idle
                ? null
                : () => widget.onPeer(peer),
          ),
      ],
    );
  }
}
