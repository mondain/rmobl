import 'dart:async';

import 'package:flutter/material.dart';

import '../contacts/contact.dart';
import '../contacts/contacts_store.dart';
import 'conversation_screen.dart';
import 'messaging.dart';

/// Every conversation, with those from strangers listed apart.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    required this.messaging,
    required this.store,
    required this.askName,
    this.onSaved,
    super.key,
  });

  final Messaging messaging;
  final ContactsStore store;

  /// Asks what to call someone being saved. Null if it is not to be.
  final Future<String?> Function() askName;
  final ValueChanged<List<Contact>>? onSaved;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

enum _Action { save, delete }

class _ConversationsScreenState extends State<ConversationsScreen> {
  // Contact names by messaging address.
  Map<String, String> _names = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final contacts = await widget.store.read();
      if (mounted) _apply(contacts);
    } catch (_) {
      // Everyone is then listed by address.
    }
  }

  void _apply(List<Contact> contacts) => setState(() {
    _names = {
      for (final contact in contacts) ?contact.messageAddress: contact.name,
    };
  });

  Future<void> _save(String address) async {
    final name = await widget.askName();
    if (name == null) return;
    try {
      final contacts = [
        ...await widget.store.read(),
        Contact(name: name, messageAddress: address),
      ];
      await widget.store.write(contacts);
      widget.onSaved?.call(contacts);
      if (mounted) _apply(contacts);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not save contacts')));
    }
  }

  Future<void> _delete(String address) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: const Text('Its messages are removed from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.messaging.delete(address);
  }

  Widget _tile(String address) {
    final name = _names[address];
    final latest = widget.messaging.conversation(address).last;
    final unread = widget.messaging.unread(address);
    return ListTile(
      title: Text(name ?? address, overflow: TextOverflow.ellipsis),
      subtitle: Text(latest.text, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConversationScreen(
            messaging: widget.messaging,
            address: address,
            title: name ?? address,
          ),
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread > 0) Badge.count(count: unread),
          PopupMenuButton<_Action>(
            tooltip: 'Manage ${name ?? address}',
            onSelected: (action) => switch (action) {
              _Action.save => _save(address),
              _Action.delete => _delete(address),
            },
            itemBuilder: (context) => [
              if (name == null)
                const PopupMenuItem(
                  value: _Action.save,
                  child: Text('Save contact'),
                ),
              const PopupMenuItem(
                value: _Action.delete,
                child: Text('Delete conversation'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages'),
        actions: [
          PopupMenuButton<MessageFormat>(
            tooltip: 'Message format',
            icon: const Icon(Icons.tune),
            onSelected: (format) => widget.messaging.format = format,
            itemBuilder: (context) => [
              for (final format in MessageFormat.values)
                CheckedPopupMenuItem(
                  value: format,
                  checked: widget.messaging.format == format,
                  child: Text(switch (format) {
                    MessageFormat.lxmf => 'LXMF (Sideband and RMobl)',
                    MessageFormat.compact => 'rmobl.pm (RMobl only, smaller)',
                  }),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.messaging,
          builder: (context, _) {
            final addresses = widget.messaging.addresses;
            final known = addresses.where(_names.containsKey);
            final strangers = addresses.where((a) => !_names.containsKey(a));
            return ListView(
              children: [
                if (widget.messaging.ownAddress case final own?)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText('Your messaging address: $own'),
                  ),
                if (addresses.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No messages yet'),
                  ),
                for (final address in known) _tile(address),
                if (strangers.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      'Not in your contacts',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                for (final address in strangers) _tile(address),
              ],
            );
          },
        ),
      ),
    );
  }
}
