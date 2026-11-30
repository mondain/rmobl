import 'package:flutter/material.dart';

/// Checks of the device's audio and network paths, one section each.
class DeviceScreen extends StatelessWidget {
  const DeviceScreen({required this.sections, super.key});

  final List<Widget> sections;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Device tests')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, section) in sections.indexed) ...[
                    if (index > 0) const Divider(height: 48),
                    section,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
