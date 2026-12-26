import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'identity_text.dart';
import 'ptt_session.dart';

void _report(ScaffoldMessengerState messenger, String message) =>
    messenger.showSnackBar(SnackBar(content: Text(message)));

/// Shows the private key, after warning what it gives away.
Future<void> exportIdentity(BuildContext context, PttSession session) async {
  final messenger = ScaffoldMessenger.of(context);
  final show = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Export identity?'),
      scrollable: true,
      content: const Text(
        'The private key lets anyone who has it impersonate you and read what '
        'is sent to you. Keep it secret.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Show key'),
        ),
      ],
    ),
  );
  if (show != true) return;
  final String key;
  try {
    key = await session.exportIdentity();
  } catch (_) {
    _report(messenger, "Could not load this device's identity");
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Private key'),
      scrollable: true,
      content: SelectableText(key),
      actions: [
        TextButton(
          onPressed: () => unawaited(
            session.copyIdentity(key).onError((_, _) {
              _report(messenger, 'Could not copy the key');
            }),
          ),
          child: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Replaces this device's identity with a pasted private key or one in a file.
Future<void> importIdentity(BuildContext context, PttSession session) =>
    showDialog<void>(context: context, builder: (_) => _ImportDialog(session));

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(this.session);

  final PttSession session;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  String _text = '';
  // Read from a file; the key itself is never shown.
  Uint8List? _fromFile;
  String? _error;
  bool _saving = false;

  Future<void> _chooseFile() async {
    setState(() {
      _saving = true;
      _fromFile = null;
      _error = null;
    });
    Uint8List? identity;
    String? error;
    try {
      final picked = await widget.session.pickIdentity();
      identity = picked?.identity;
      if (picked != null && identity == null) {
        error = 'No identity was found in this file.';
      }
    } catch (_) {
      error = 'Could not read the file.';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _fromFile = identity;
      _error = error;
    });
  }

  /// The key that Replace identity would import.
  Uint8List? get _chosen => _fromFile ?? decodeIdentity(_text);

  Future<void> _import() async {
    final identity = _chosen;
    if (identity == null) {
      setState(() => _error = 'This is not a private identity key.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.session.importIdentity(identity);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save the identity.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    return AlertDialog(
      title: const Text('Import identity'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "This replaces this device's identity. Export it first if you "
            'want to keep it.',
          ),
          const SizedBox(height: 12),
          TextField(
            // A private key must not reach keyboard suggestions or learning.
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            decoration: InputDecoration(
              labelText: 'Private key',
              errorText: _error,
              errorMaxLines: 2,
            ),
            onChanged: (value) => setState(() {
              _text = value;
              _fromFile = null;
              _error = null;
            }),
          ),
          const SizedBox(height: 8),
          const Text('Or choose a Sideband backup or identity file.'),
          TextButton(
            onPressed: _saving ? null : _chooseFile,
            child: const Text('Choose file'),
          ),
          if (_fromFile != null) const Text('Identity read from the file.'),
          if (chosen != null) ...[
            const SizedBox(height: 8),
            Text(
              'Sideband address: ${widget.session.messagingAddress(chosen)}',
            ),
            const Text('Check that it matches the address Sideband shows.'),
            if (widget.session.messaging != null)
              const Text(
                'If Sideband keeps using this identity, both apps receive '
                'messages at that address, and one can reach either one.',
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _import,
          child: const Text('Replace identity'),
        ),
      ],
    );
  }
}
