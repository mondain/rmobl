import 'package:flutter/material.dart';

import 'messaging.dart';

/// What has been said with one address, and a place to say more.
class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    required this.messaging,
    required this.address,
    required this.title,
    super.key,
  });

  final Messaging messaging;
  final String address;
  final String title;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Not during the build: it tells listeners.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.messaging.show(widget.address);
    });
  }

  @override
  void dispose() {
    widget.messaging.show(null);
    _text.dispose();
    super.dispose();
  }

  void _send() {
    widget.messaging.send(widget.address, _text.text);
    _text.clear();
  }

  static String _describe(BuildContext context, ChatMessage message) {
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(message.time));
    final note = switch (message.state) {
      MessageState.sending => 'Sending',
      MessageState.delivered => 'Delivered',
      MessageState.failed => message.reason ?? 'Not delivered',
      MessageState.received when !message.verified => 'Sender not verified',
      MessageState.received => null,
    };
    return note == null ? time : '$time · $note';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.messaging,
          builder: (context, _) {
            final messages = widget.messaging.conversation(widget.address);
            final connected = widget.messaging.connectedNow;
            return Column(
              children: [
                Expanded(
                  // Newest at the bottom, and there when it opens.
                  child: ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.all(12),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[messages.length - 1 - index];
                      final mine = message.outgoing;
                      return Align(
                        alignment: mine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 320),
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: mine
                                ? colors.primaryContainer
                                : colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SelectableText(
                                message.text,
                                style: TextStyle(
                                  color: mine
                                      ? colors.onPrimaryContainer
                                      : colors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _describe(context, message),
                                style: theme.textTheme.labelSmall!.copyWith(
                                  color: message.state == MessageState.failed
                                      ? colors.error
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (!connected)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Connect to send messages.'),
                  ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _text,
                          minLines: 1,
                          maxLines: 5,
                          maxLength: Messaging.maxText,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Message',
                            counterText: '',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      ListenableBuilder(
                        listenable: _text,
                        builder: (context, _) => IconButton(
                          tooltip: 'Send',
                          onPressed: connected && _text.text.trim().isNotEmpty
                              ? _send
                              : null,
                          icon: const Icon(Icons.send),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
