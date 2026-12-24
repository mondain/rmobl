import 'package:flutter/material.dart';

import 'call_controller.dart';

/// The controls of a call: placing one, being asked about one, and the call.
class CallPanel extends StatelessWidget {
  const CallPanel({
    required this.calls,
    required this.name,
    required this.onStart,
    required this.onAnswer,
    super.key,
  });

  final CallController calls;

  /// Who the call is with, as a contact name or a destination.
  final String? name;

  /// Null when a call cannot be placed.
  final VoidCallback? onStart;
  final VoidCallback onAnswer;

  static String _time(Duration duration) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(duration.inMinutes)}:${two(duration.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final state = calls.state;
    return Column(
      // As the screen's bottom bar, it must not fill the screen.
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state != CallState.idle && name != null) ...[
          if (state == CallState.ringingIn)
            Semantics(
              liveRegion: true,
              child: const Text('Incoming call', textAlign: TextAlign.center),
            ),
          Text(name!, textAlign: TextAlign.center),
          const SizedBox(height: 8),
        ],
        ...switch (state) {
          CallState.idle => [
            FilledButton.icon(
              onPressed: onStart,
              icon: const Icon(Icons.call),
              label: const Text('Start call'),
            ),
          ],
          CallState.calling || CallState.ringingBack => [
            FilledButton.icon(
              onPressed: calls.hangUp,
              icon: const Icon(Icons.call_end),
              label: const Text('Cancel'),
            ),
          ],
          CallState.ringingIn => [
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onAnswer,
                    icon: const Icon(Icons.call),
                    label: const Text('Answer'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: calls.decline,
                    icon: const Icon(Icons.call_end),
                    label: const Text('Decline'),
                  ),
                ),
              ],
            ),
          ],
          CallState.active => [
            Text(
              _time(calls.duration),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('Mute'),
                  selected: calls.muted,
                  onSelected: (value) => calls.muted = value,
                ),
                FilterChip(
                  label: const Text('Speaker'),
                  selected: calls.speaker,
                  onSelected: (value) => calls.speaker = value,
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: calls.hangUp,
              icon: const Icon(Icons.call_end),
              label: const Text('Hang up'),
            ),
          ],
        },
      ],
    );
  }
}
