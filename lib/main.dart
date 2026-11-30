import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'contacts/contact.dart';
import 'contacts/contacts_screen.dart';
import 'contacts/contacts_store.dart';
import 'device/device_tests.dart';
import 'native/native_check.dart';
import 'native_licenses.dart';
import 'radio/radio_platform.dart';
import 'radio/radio_screen.dart';
import 'storage/app_storage.dart';
import 'storage/file_app_storage.dart'
    if (dart.library.js_interop) 'storage/web_app_storage.dart';
import 'voice_session.dart';

void main() {
  registerNativeLicenses();
  runApp(RmoblApp(radio: defaultRadioPlatform()));
}

class RmoblApp extends StatefulWidget {
  const RmoblApp({
    this.contactsStore,
    this.storage,
    this.nativeCheck = checkNativeLibraries,
    this.radio,
    super.key,
  });

  final ContactsStore? contactsStore;
  final AppStorage? storage;
  final Future<NativeStatus?> Function() nativeCheck;
  final RadioPlatform? radio;

  @override
  State<RmoblApp> createState() => _RmoblAppState();
}

class _RmoblAppState extends State<RmoblApp> {
  late final _storage = widget.storage ?? defaultAppStorage;
  late final _contacts = widget.contactsStore ?? ContactsStore(_storage);
  ThemeMode _themeMode = ThemeMode.system;
  bool _appearanceBusy = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAppearance());
  }

  Future<void> _loadAppearance() async {
    ThemeMode mode = ThemeMode.system;
    try {
      final saved = await _storage.read(StorageEntry.theme);
      mode = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      // System appearance is available even when local storage is unavailable.
    }
    if (!mounted) return;
    setState(() {
      _themeMode = mode;
      _appearanceBusy = false;
    });
  }

  Future<void> _selectAppearance(ThemeMode mode) async {
    if (_appearanceBusy || _themeMode == mode) return;
    setState(() {
      _themeMode = mode;
      _appearanceBusy = true;
    });
    try {
      await _storage.write(StorageEntry.theme, mode.name);
    } finally {
      if (mounted) setState(() => _appearanceBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF006B57);
    return MaterialApp(
      title: 'RMobl',
      theme: ThemeData(colorSchemeSeed: seed),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
      themeMode: _themeMode,
      home: VoiceScreen(
        contactsStore: _contacts,
        themeMode: _themeMode,
        appearanceEnabled: !_appearanceBusy,
        onAppearanceSelected: _selectAppearance,
        nativeCheck: widget.nativeCheck,
        radio: widget.radio,
      ),
    );
  }
}

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({
    required this.contactsStore,
    required this.themeMode,
    required this.appearanceEnabled,
    required this.onAppearanceSelected,
    required this.nativeCheck,
    this.radio,
    super.key,
  });

  final ContactsStore contactsStore;
  final ThemeMode themeMode;
  final bool appearanceEnabled;
  final Future<void> Function(ThemeMode) onAppearanceSelected;
  final Future<NativeStatus?> Function() nativeCheck;
  final RadioPlatform? radio;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  final _session = VoiceSession();
  final _destination = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  int? _talkPointer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _stopSession);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _destination.dispose();
    super.dispose();
  }

  Future<void> _openContacts() async {
    FocusScope.of(context).unfocus();
    final contact = await Navigator.of(context).push<Contact>(
      MaterialPageRoute(
        builder: (_) => ContactsScreen(store: widget.contactsStore),
      ),
    );
    if (!mounted || contact == null || !_session.isIdle) return;
    setState(() {
      _destination.text = contact.destination;
      _session.setDestination(contact.destination);
    });
  }

  void _openRadio(RadioPlatform radio) {
    FocusScope.of(context).unfocus();
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => RadioScreen(platform: radio)),
      ),
    );
  }

  void _openDeviceTests(WidgetBuilder builder) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push<void>(MaterialPageRoute(builder: builder));
  }

  Future<void> _selectAppearance(ThemeMode mode) async {
    try {
      await widget.onAppearanceSelected(mode);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save appearance preference')),
      );
    }
  }

  Future<void> _showAbout() async {
    String? version;
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version} (${info.buildNumber})';
    } catch (_) {
      // About and the licenses remain available without the version.
    }
    final native = await widget.nativeCheck();
    if (!mounted) return;
    String describe(bool working) => working ? 'working' : 'failed';
    showAboutDialog(
      context: context,
      applicationName: 'RMobl',
      applicationVersion: version,
      children: [
        const Text('Voice calls and push-to-talk over Reticulum.'),
        const SizedBox(height: 12),
        const Text('This preview simulates voice sessions on your device.'),
        if (native != null) ...[
          const SizedBox(height: 12),
          Text('Reticulum-C: ${describe(native.reticulum)}'),
          Text('libopus: ${describe(native.opus)}'),
        ],
      ],
    );
  }

  void _startCall() {
    FocusScope.of(context).unfocus();
    setState(_session.start);
  }

  void _stopSession() {
    if (_session.isIdle) return;
    setState(() {
      _talkPointer = null;
      _session.stop();
    });
  }

  void _startTalking(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton || !_session.start()) return;
    FocusScope.of(context).unfocus();
    setState(() => _talkPointer = event.pointer);
  }

  void _stopTalking(PointerEvent event) {
    if (event.pointer == _talkPointer) _stopSession();
  }

  @override
  Widget build(BuildContext context) {
    final mode = _session.mode;
    final isCall = mode == VoiceMode.call;
    final status = switch (_session.activity) {
      VoiceActivity.calling => 'Demo call active',
      VoiceActivity.transmitting => 'Demo transmission active',
      VoiceActivity.idle when !_session.hasDestination => 'Enter a destination',
      VoiceActivity.idle => isCall ? 'Ready to call' : 'Ready to talk',
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('RMobl'),
        actions: [
          if (widget.radio case final radio?)
            IconButton(
              tooltip: 'Radio',
              onPressed: _session.isIdle ? () => _openRadio(radio) : null,
              icon: const Icon(Icons.settings_input_antenna),
            ),
          IconButton(
            tooltip: 'Contacts',
            onPressed: _session.isIdle ? _openContacts : null,
            icon: const Icon(Icons.contacts_outlined),
          ),
          if (deviceTestsBuilder() case final builder?)
            IconButton(
              tooltip: 'Device tests',
              onPressed: _session.isIdle
                  ? () => _openDeviceTests(builder)
                  : null,
              icon: const Icon(Icons.build_outlined),
            ),
          PopupMenuButton<ThemeMode>(
            tooltip: 'Appearance',
            icon: const Icon(Icons.brightness_6_outlined),
            enabled: widget.appearanceEnabled,
            onSelected: _selectAppearance,
            itemBuilder: (_) => [
              for (final mode in ThemeMode.values)
                CheckedPopupMenuItem(
                  value: mode,
                  checked: widget.themeMode == mode,
                  child: Text(switch (mode) {
                    ThemeMode.system => 'System',
                    ThemeMode.light => 'Light',
                    ThemeMode.dark => 'Dark',
                  }),
                ),
            ],
          ),
          IconButton(
            tooltip: 'About RMobl',
            onPressed: _showAbout,
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Local preview · calls are simulated',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 20),
                  SegmentedButton<VoiceMode>(
                    segments: const [
                      ButtonSegment(value: VoiceMode.call, label: Text('Call')),
                      ButtonSegment(
                        value: VoiceMode.pushToTalk,
                        label: Text('Push to talk'),
                      ),
                    ],
                    selected: {mode},
                    showSelectedIcon: false,
                    onSelectionChanged: _session.isIdle
                        ? (selection) => setState(
                            () => _session.selectMode(selection.single),
                          )
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _destination,
                    enabled: _session.isIdle,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onChanged: (value) =>
                        setState(() => _session.setDestination(value)),
                    decoration: const InputDecoration(
                      labelText: 'Reticulum destination',
                      helperText: '32 hexadecimal characters',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (isCall)
                    FilledButton.icon(
                      onPressed: _session.isIdle
                          ? (_session.hasDestination ? _startCall : null)
                          : _stopSession,
                      icon: Icon(_session.isIdle ? Icons.call : Icons.call_end),
                      label: Text(_session.isIdle ? 'Start call' : 'End call'),
                    )
                  else
                    _PushToTalkButton(
                      enabled: _session.hasDestination,
                      transmitting:
                          _session.activity == VoiceActivity.transmitting,
                      onPress: _startTalking,
                      onRelease: _stopTalking,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PushToTalkButton extends StatelessWidget {
  const _PushToTalkButton({
    required this.enabled,
    required this.transmitting,
    required this.onPress,
    required this.onRelease,
  });

  final bool enabled;
  final bool transmitting;
  final PointerDownEventListener onPress;
  final ValueChanged<PointerEvent> onRelease;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      enabled: enabled,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? onPress : null,
        onPointerUp: onRelease,
        onPointerCancel: onRelease,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: transmitting
                ? colors.primary
                : enabled
                ? colors.primaryContainer
                : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              transmitting ? 'Release to stop' : 'Hold to talk',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelLarge!.copyWith(
                color: transmitting
                    ? colors.onPrimary
                    : enabled
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
