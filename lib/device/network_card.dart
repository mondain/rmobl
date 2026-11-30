import 'dart:async';

import 'package:flutter/material.dart';

import '../network/announce_node.dart';
import '../network/network_session.dart';

/// Controls for a TCP connection to a Reticulum server. Hiding the app or
/// leaving the screen disconnects.
class NetworkCard extends StatefulWidget {
  const NetworkCard({required this.node, required this.connect, super.key});

  final AnnounceNode node;
  final Connect connect;

  @override
  State<NetworkCard> createState() => _NetworkCardState();
}

class _NetworkCardState extends State<NetworkCard> {
  late final _session = NetworkSession(widget.node, widget.connect);
  late final AppLifecycleListener _lifecycle;
  final _host = TextEditingController();
  // The port in Reticulum's example TCPServerInterface configuration.
  final _port = TextEditingController(text: '4242');

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _session.disconnect);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _session.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  void _connect() {
    FocusScope.of(context).unfocus();
    unawaited(_session.connect(_host.text, _port.text));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final idle = _session.state == NetworkState.disconnected;
        final connected = _session.state == NetworkState.connected;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Reticulum over TCP', style: text.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'Connects to a TCPServerInterface to exchange announces. '
              'It does not place calls.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _host,
              enabled: idle,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Host',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _port,
              enabled: idle,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Port',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: idle ? _connect : _session.disconnect,
              child: Text(idle ? 'Connect' : 'Disconnect'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: connected ? _session.announce : null,
              child: const Text('Send announce'),
            ),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(_session.message, textAlign: TextAlign.center),
            ),
            if (_session.destination case final destination?) ...[
              const SizedBox(height: 12),
              Text('This device', style: text.labelLarge),
              SelectableText(destination),
            ],
            if (_session.heard.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Announces heard', style: text.labelLarge),
              for (final destination in _session.heard)
                SelectableText(destination),
            ],
          ],
        );
      },
    );
  }
}
