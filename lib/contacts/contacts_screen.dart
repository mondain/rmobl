import 'package:flutter/material.dart';

import '../reticulum_destination.dart';
import 'contact.dart';
import 'contacts_store.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({
    required this.store,
    this.offerAutoAccept = false,
    this.onSaved,
    this.onMessage,
    super.key,
  });

  final ContactsStore store;

  /// Whether this platform has live calls that a contact could be let into.
  final bool offerAutoAccept;
  final ValueChanged<List<Contact>>? onSaved;

  /// Opens the conversation with a contact. Null where there are no messages.
  final Future<void> Function(Contact)? onMessage;

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

enum _ContactAction { edit, delete }

class _ContactsScreenState extends State<ContactsScreen> {
  List<Contact>? _contacts;
  bool _loadFailed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadFailed = false);
    try {
      final contacts = await widget.store.read();
      if (mounted) setState(() => _contacts = contacts);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _save(List<Contact> contacts) async {
    setState(() => _saving = true);
    try {
      await widget.store.write(contacts);
      widget.onSaved?.call(contacts);
      if (mounted) setState(() => _contacts = contacts);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not save contacts')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([Contact? previous]) async {
    final contacts = _contacts!;
    final others = contacts.where((contact) => contact != previous);
    final updated = await showDialog<Contact>(
      context: context,
      builder: (_) => _ContactEditor(
        contact: previous,
        savedDestinations: {for (final contact in others) ?contact.destination},
        savedAddresses: {for (final contact in others) ?contact.messageAddress},
        offerMessaging: widget.onMessage != null,
        offerAutoAccept: widget.offerAutoAccept,
      ),
    );
    if (!mounted || updated == null) return;
    await _save([
      for (final contact in contacts) contact == previous ? updated : contact,
      if (previous == null) updated,
    ]);
  }

  Future<void> _message(Contact contact) async {
    await widget.onMessage!(contact);
    // Writing to someone can fill in their messaging address.
    if (mounted) await _load();
  }

  Future<void> _delete(Contact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete contact?'),
        content: Text('Remove ${contact.name} from your contacts?'),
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
    if (!mounted || confirmed != true) return;
    await _save(_contacts!.where((saved) => saved != contact).toList());
  }

  @override
  Widget build(BuildContext context) {
    final contacts = _contacts;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Contacts')),
        body: SafeArea(
          child: switch (contacts) {
            null when _loadFailed => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load contacts'),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            ),
            null => const Center(child: CircularProgressIndicator()),
            [] => const Center(child: Text('No contacts yet')),
            _ => ListView.builder(
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                return ListTile(
                  enabled: !_saving,
                  title: Text(contact.name),
                  subtitle: Text(
                    contact.destination ?? contact.messageAddress!,
                  ),
                  onTap: _saving ? null : () => Navigator.pop(context, contact),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onMessage != null)
                        IconButton(
                          tooltip: 'Message ${contact.name}',
                          onPressed: _saving ? null : () => _message(contact),
                          icon: const Icon(Icons.chat_outlined),
                        ),
                      PopupMenuButton<_ContactAction>(
                        enabled: !_saving,
                        tooltip: 'Manage ${contact.name}',
                        onSelected: (action) => switch (action) {
                          _ContactAction.edit => _edit(contact),
                          _ContactAction.delete => _delete(contact),
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: _ContactAction.edit,
                            child: Text('Edit'),
                          ),
                          PopupMenuItem(
                            value: _ContactAction.delete,
                            child: Text('Delete'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          },
        ),
        floatingActionButton: contacts == null
            ? null
            : FloatingActionButton.extended(
                onPressed: _saving ? null : _edit,
                icon: const Icon(Icons.add),
                label: const Text('Add contact'),
              ),
      ),
    );
  }
}

class _ContactEditor extends StatefulWidget {
  const _ContactEditor({
    required this.contact,
    required this.savedDestinations,
    required this.savedAddresses,
    required this.offerAutoAccept,
    required this.offerMessaging,
  });

  final bool offerMessaging;
  final Set<String> savedAddresses;

  final bool offerAutoAccept;

  final Contact? contact;
  final Set<String> savedDestinations;

  @override
  State<_ContactEditor> createState() => _ContactEditorState();
}

class _ContactEditorState extends State<_ContactEditor> {
  final _form = GlobalKey<FormState>();
  late String _name;
  late String _destination;
  late String? _address = widget.contact?.messageAddress;
  // What is typed there, without which a call address is required.
  late var _typedAddress = widget.contact?.messageAddress ?? '';
  late bool _autoAccept = widget.contact?.autoAccept ?? false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.contact == null ? 'Add contact' : 'Edit contact'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: widget.contact?.name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'Enter a name' : null,
              onSaved: (value) => _name = value!,
            ),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: widget.contact?.destination,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Reticulum destination',
                hintText: '32 hexadecimal characters',
              ),
              validator: (value) {
                final destination = (value ?? '').trim().toLowerCase();
                if (destination.isEmpty && _typedAddress.trim().isNotEmpty) {
                  return null;
                }
                if (!isReticulumDestination(destination)) {
                  return 'Enter 32 hexadecimal characters';
                }
                if (widget.savedDestinations.contains(destination)) {
                  return 'Destination already saved';
                }
                return null;
              },
              onSaved: (value) => _destination = value!,
            ),
            if (widget.offerMessaging) ...[
              const SizedBox(height: 12),
              TextFormField(
                initialValue: widget.contact?.messageAddress,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Messaging address (LXMF)',
                  helperText: 'Optional for RMobl users',
                ),
                onChanged: (value) => _typedAddress = value,
                validator: (value) {
                  final address = (value ?? '').trim().toLowerCase();
                  if (address.isEmpty) return null;
                  if (!isReticulumDestination(address)) {
                    return 'Enter 32 hexadecimal characters';
                  }
                  if (widget.savedAddresses.contains(address)) {
                    return 'Address already saved';
                  }
                  return null;
                },
                onSaved: (value) => _address = value,
              ),
            ],
            if (widget.offerAutoAccept)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Accept calls automatically'),
                value: _autoAccept,
                onChanged: (value) => setState(() => _autoAccept = value),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final form = _form.currentState!;
            if (!form.validate()) return;
            form.save();
            Navigator.pop(
              context,
              Contact(
                name: _name,
                destination: _destination,
                messageAddress: _address,
                autoAccept: _autoAccept,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
