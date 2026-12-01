import 'dart:async';

import 'package:flutter/material.dart';

import 'identity_dialogs.dart';
import 'ptt_session.dart';

/// The network connection and peer list for live push-to-talk.
class PttPanel extends StatefulWidget {
  const PttPanel({
    required this.session,
    required this.onPeer,
    required this.names,
    required this.onAlwaysAccept,
    super.key,
  });

  final PttSession session;
  final ValueChanged<String> onPeer;

  /// Contact names by destination.
  final Map<String, String> names;

  /// Asks to accept a caller now and from now on.
  final ValueChanged<String> onAlwaysAccept;

  @override
  State<PttPanel> createState() => _PttPanelState();
}

class _PttPanelState extends State<PttPanel> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '4242');

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final disconnected = session.state == PttState.disconnected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: disconnected
              ? () => unawaited(session.connect(_host.text, _port.text))
              : session.disconnect,
          child: Text(
            disconnected ? 'Connect to server' : 'Disconnect from server',
          ),
        ),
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
                  onPressed: () => session.accept(caller),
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
            onTap: session.talking ? null : () => widget.onPeer(peer),
          ),
      ],
    );
  }
}
