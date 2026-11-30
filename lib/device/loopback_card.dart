import 'dart:async';

import 'package:flutter/material.dart';

import '../audio/loopback.dart';
import '../audio/voice_audio.dart';
import '../audio/voice_codec.dart';

/// Controls for the local audio loopback. Leaving the foreground or the screen
/// stops the microphone.
class LoopbackCard extends StatefulWidget {
  const LoopbackCard({
    required this.audio,
    required this.createCodec,
    super.key,
  });

  final VoiceAudio audio;
  final VoiceCodec Function() createCodec;

  @override
  State<LoopbackCard> createState() => _LoopbackCardState();
}

class _LoopbackCardState extends State<LoopbackCard> {
  late final _loopback = Loopback(widget.audio, widget.createCodec);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _loopback.cancel);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _loopback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _loopback,
      builder: (context, _) {
        final (label, icon, action) = switch (_loopback.state) {
          LoopbackState.idle => (
            'Record',
            Icons.mic,
            () => unawaited(_loopback.record()),
          ),
          LoopbackState.starting => ('Record', Icons.mic, null),
          LoopbackState.recording => (
            'Stop and play',
            Icons.play_arrow,
            () => unawaited(_loopback.stopAndPlay()),
          ),
          LoopbackState.playing => (
            'Stop playback',
            Icons.stop,
            _loopback.cancel,
          ),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Audio loopback',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Records up to 10 seconds through Opus on this device, '
              'then plays it back.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: action,
              icon: Icon(icon),
              label: Text(label),
            ),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(_loopback.message, textAlign: TextAlign.center),
            ),
          ],
        );
      },
    );
  }
}
