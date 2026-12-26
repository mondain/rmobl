import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'call/call_controller.dart';
import 'call/call_panel.dart';
import 'contacts/contact.dart';
import 'contacts/contacts_screen.dart';
import 'contacts/contacts_store.dart';
import 'device/device_tests.dart';
import 'messaging/conversation_screen.dart';
import 'messaging/conversations_screen.dart';
import 'messaging/messaging.dart';
import 'native/native_check.dart';
import 'native_licenses.dart';
import 'ptt/connection_settings.dart';
import 'ptt/ptt_panel.dart';
import 'ptt/ptt_platform.dart';
import 'ptt/ptt_session.dart';
import 'radio/radio_platform.dart';
import 'radio/radio_screen.dart';
import 'radio/serial_devices.dart';
import 'storage/app_storage.dart';
import 'storage/file_app_storage.dart'
    if (dart.library.js_interop) 'storage/web_app_storage.dart';
import 'voice_session.dart';

void main() {
  registerNativeLicenses();
  runApp(
    RmoblApp(
      radio: defaultRadioPlatform(),
      createPtt: defaultPtt(),
      serialDevices: defaultSerialDevices(),
      bluetoothDevices: defaultBluetoothDevices(),
    ),
  );
}

class RmoblApp extends StatefulWidget {
  const RmoblApp({
    this.contactsStore,
    this.storage,
    this.nativeCheck = checkNativeLibraries,
    this.radio,
    this.createPtt,
    this.serialDevices,
    this.bluetoothDevices,
    super.key,
  });

  /// USB radios, where the platform can reach them.
  final SerialDevices? serialDevices;

  /// Paired Bluetooth radios, where the platform can reach them.
  final SerialDevices? bluetoothDevices;
  final ContactsStore? contactsStore;
  final AppStorage? storage;
  final Future<NativeStatus?> Function() nativeCheck;
  final RadioPlatform? radio;
  final PttSession Function()? createPtt;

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
        createPtt: widget.createPtt,
        connectionStore: ConnectionStore(_storage),
        serialDevices: widget.serialDevices,
        bluetoothDevices: widget.bluetoothDevices,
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
    required this.connectionStore,
    this.radio,
    this.createPtt,
    this.serialDevices,
    this.bluetoothDevices,
    super.key,
  });

  final ConnectionStore connectionStore;
  final SerialDevices? serialDevices;

  /// Paired Bluetooth radios, where the platform can reach them.
  final SerialDevices? bluetoothDevices;
  final ContactsStore contactsStore;
  final ThemeMode themeMode;
  final bool appearanceEnabled;
  final Future<void> Function(ThemeMode) onAppearanceSelected;
  final Future<NativeStatus?> Function() nativeCheck;
  final RadioPlatform? radio;
  final PttSession Function()? createPtt;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  final _session = VoiceSession();
  final _destination = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  int? _talkPointer;
  PttSession? _ptt;
  PttState _pttState = PttState.disconnected;
  String? _linkedPeer;
  // Who this side is calling, until the call is answered or ends.
  String? _called;
  bool _offering = false;
  bool _learning = false;
  Map<String, String> _names = {};
  // Set while the destination is one a caller put there.
  String? _callerDestination;

  // Set when the destination was chosen in Call mode, where choosing does not
  // link.
  bool _chosenForCall = false;

  /// Whether the controls of the present mode carry real audio.
  bool get _live =>
      _ptt != null &&
      (_session.mode == VoiceMode.pushToTalk || _ptt!.calls != null);

  CallController? get _calls => _live ? _ptt!.calls : null;

  bool get _inCall => (_calls?.state ?? CallState.idle) != CallState.idle;

  @override
  void initState() {
    super.initState();
    _ptt = widget.createPtt?.call()?..addListener(_pttChanged);
    if (_messaging case final messaging?) {
      messaging.addListener(_messagesChanged);
      unawaited(messaging.load());
    }
    _lifecycle = AppLifecycleListener(
      onInactive: () {
        _stopSession();
        _ptt?.stopTalking();
      },
      onHide: () => _ptt?.disconnect(),
    );
    unawaited(_loadContacts());
  }

  Messaging? get _messaging => _ptt?.messaging;

  void _messagesChanged() {
    if (mounted) setState(() {});
  }

  /// Fills in where to write to the contacts that have been heard.
  Future<void> _learnAddresses() async {
    final messaging = _messaging;
    if (messaging == null || _learning) return;
    final heard = _ptt!.peers.toSet();
    if (heard.isEmpty) return;
    _learning = true;
    try {
      final contacts = await widget.contactsStore.read();
      // An address belongs to the contact that has it already.
      final taken = {for (final c in contacts) ?c.messageAddress};
      var found = false;
      for (var i = 0; i < contacts.length; i++) {
        final contact = contacts[i];
        if (contact.messageAddress != null ||
            !heard.contains(contact.destination)) {
          continue;
        }
        final address = messaging.addressOf(contact.destination!);
        if (address == null || !taken.add(address)) continue;
        contacts[i] = contact.withMessageAddress(address);
        found = true;
      }
      if (!found) return;
      await widget.contactsStore.write(contacts);
      if (mounted) _applyContacts(contacts);
    } catch (_) {
      // Writing to them looks again.
    } finally {
      _learning = false;
    }
  }

  /// Opens the conversation with [contact], where they can be written to.
  Future<void> _message(Contact contact) async {
    final messaging = _messaging!;
    var address = contact.messageAddress;
    if (address == null) {
      address = messaging.addressOf(contact.destination!);
      if (address == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${contact.name} has not been heard yet. Connect while they are '
              'connected, or add their messaging address.',
            ),
          ),
        );
        return;
      }
      try {
        final contacts = await widget.contactsStore.read();
        if (!contacts.any((c) => c.messageAddress == address)) {
          await _saveContact(contact.withMessageAddress(address));
        }
      } catch (_) {
        _contactsNotSaved();
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConversationScreen(
          messaging: messaging,
          address: address!,
          title: contact.name,
        ),
      ),
    );
  }

  void _openMessages() {
    FocusScope.of(context).unfocus();
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConversationsScreen(
            messaging: _messaging!,
            store: widget.contactsStore,
            askName: _askCallerName,
            onSaved: (contacts) {
              if (mounted) _applyContacts(contacts);
            },
          ),
        ),
      ),
    );
  }

  Future<void> _loadContacts() async {
    try {
      final contacts = await widget.contactsStore.read();
      if (mounted) _applyContacts(contacts);
    } catch (_) {
      // Without the address book, every caller is asked about.
    }
  }

  void _applyContacts(List<Contact> contacts) {
    setState(() {
      _names = {
        for (final contact in contacts) ?contact.destination: contact.name,
      };
    });
    _ptt?.contactNames = _names;
    _ptt?.trust({
      for (final contact in contacts)
        if (contact.autoAccept) ?contact.destination,
    });
  }

  /// Offers to save a peer who answers a call from this device.
  void _noteCall() {
    final calls = _calls;
    switch (calls?.state) {
      case CallState.calling || CallState.ringingBack:
        _called = calls!.peer;
      case CallState.active:
        final called = _called;
        _called = null;
        if (called != null && called == calls!.peer) {
          unawaited(_offerToSave(called));
        }
      case CallState.idle || null:
        _called = null;
      // Both called at once: answering is still to come.
      case CallState.ringingIn:
        break;
    }
  }

  Future<void> _answer() async {
    final calls = _calls;
    final caller = calls?.peer;
    if (calls == null || caller == null) return;
    // Asked here, not as the peer who answered this device's call.
    _called = null;
    await calls.answer();
    // Not for a call that could not be answered.
    if (mounted && calls.state == CallState.active) await _offerToSave(caller);
  }

  Future<void> _offerToSave(String destination) async {
    if (_offering) return;
    _offering = true;
    try {
      final contacts = await widget.contactsStore.read();
      if (!mounted ||
          contacts.any((contact) => contact.destination == destination)) {
        return;
      }
      final name = await _askCallerName();
      if (!mounted || name == null) return;
      await _saveContact(Contact(name: name, destination: destination));
    } catch (_) {
      _contactsNotSaved();
    } finally {
      _offering = false;
    }
  }

  Future<String?> _askCallerName() => showDialog<String>(
    context: context,
    builder: (_) => const _CallerNameDialog(),
  );

  /// Saves [saved] in place of any contact with one of its addresses.
  Future<void> _saveContact(Contact saved) async {
    // Read again: the contacts may have changed while a name was typed.
    final contacts = [
      for (final contact in await widget.contactsStore.read())
        if (!_same(contact.destination, saved.destination) &&
            !_same(contact.messageAddress, saved.messageAddress))
          contact,
      saved,
    ];
    await widget.contactsStore.write(contacts);
    if (mounted) _applyContacts(contacts);
  }

  static bool _same(String? one, String? other) => one != null && one == other;

  void _contactsNotSaved() {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Could not save contacts')));
  }

  Future<void> _alwaysAccept(String destination) async {
    try {
      final contacts = await widget.contactsStore.read();
      if (!mounted) return;
      final known = contacts
          .where((contact) => contact.destination == destination)
          .firstOrNull;
      final name = known?.name ?? await _askCallerName();
      if (!mounted || name == null) return;
      // Applying this accepts the caller too, if it is still waiting.
      await _saveContact(
        Contact(
          name: name,
          destination: destination,
          messageAddress: known?.messageAddress,
          autoAccept: true,
        ),
      );
    } catch (_) {
      _contactsNotSaved();
    }
  }

  void _pttChanged() {
    final ptt = _ptt!;
    final connected = ptt.state == PttState.connected;
    final newlyConnected = connected && _pttState != PttState.connected;
    _pttState = ptt.state;
    final peer = ptt.linkedPeer;
    final newPeer = peer != null && peer != _linkedPeer;
    _linkedPeer = peer;
    // Either side of a new link may want to keep the other.
    if (newPeer) unawaited(_offerToSave(peer));
    _noteCall();
    // An incoming caller becomes the destination, so that a reply reaches it.
    if (newPeer && peer != _destination.text.trim().toLowerCase()) {
      _setDestination(peer);
      _callerDestination = peer;
    }
    // Left there, the next connection would call and so accept it unasked.
    if (ptt.state == PttState.disconnected && _callerDestination != null) {
      if (_destination.text == _callerDestination) _setDestination('');
      _callerDestination = null;
    }
    setState(() {});
    unawaited(_learnAddresses());
    if (newlyConnected &&
        _session.mode == VoiceMode.pushToTalk &&
        _session.hasDestination) {
      ptt.select(_destination.text.trim());
    }
  }

  void _setDestination(String value) {
    _destination.text = value;
    _session.setDestination(value);
  }

  void _chooseDestination(String value) {
    _callerDestination = null;
    setState(() => _session.setDestination(value));
    if (_session.mode == VoiceMode.call) {
      _chosenForCall = true;
    } else if (_live && _session.hasDestination) {
      _ptt!.select(value.trim());
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _messaging?.removeListener(_messagesChanged);
    _ptt?.removeListener(_pttChanged);
    _ptt?.dispose();
    _destination.dispose();
    super.dispose();
  }

  Future<void> _chooseContact() async {
    FocusScope.of(context).unfocus();
    final List<Contact> contacts;
    try {
      contacts = await widget.contactsStore.read();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not load contacts')));
      return;
    }
    if (!mounted) return;
    _applyContacts(contacts);
    final callable = [
      for (final contact in contacts)
        if (contact.destination != null) contact,
    ];
    final contact = await showModalBottomSheet<Contact>(
      context: context,
      builder: (context) => SafeArea(
        child: callable.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No contacts yet'),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final contact in callable)
                    ListTile(
                      title: Text(contact.name),
                      subtitle: Text(contact.destination!),
                      onTap: () => Navigator.pop(context, contact),
                    ),
                ],
              ),
      ),
    );
    if (!mounted || contact == null || !_session.isIdle || _inCall) return;
    _destination.text = contact.destination!;
    _chooseDestination(contact.destination!);
  }

  Future<void> _openContacts() async {
    FocusScope.of(context).unfocus();
    final contact = await Navigator.of(context).push<Contact>(
      MaterialPageRoute(
        builder: (_) => ContactsScreen(
          store: widget.contactsStore,
          offerAutoAccept: _ptt != null,
          onMessage: _messaging == null ? null : _message,
          onSaved: (contacts) {
            if (mounted) _applyContacts(contacts);
          },
        ),
      ),
    );
    if (!mounted || contact == null || !_session.isIdle || _inCall) return;
    final destination = contact.destination;
    // There is no one to call, only to write to.
    if (destination == null) {
      if (_messaging != null) await _message(contact);
      return;
    }
    _destination.text = destination;
    _chooseDestination(destination);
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
        Text(
          widget.createPtt == null
              ? 'This preview simulates voice sessions on your device.'
              : 'Calls and push-to-talk send live audio to another RMobl.',
        ),
        const SizedBox(height: 12),
        const Text(
          'Privacy: RMobl has no accounts, ads or analytics, and its developer '
          'collects no data. Voice and messages go only to the person you '
          'call or write to, through the server or radio you choose. Message '
          'history is kept on this device. The full policy:',
        ),
        const SelectableText('https://mondain.github.io/rmobl/privacy.html'),
        const SizedBox(height: 12),
        const Text(
          'RMobl is open source under the MIT license. View licenses lists '
          'the libraries it uses. Source:',
        ),
        const SelectableText('https://github.com/mondain/rmobl'),
        if (native != null) ...[
          const SizedBox(height: 12),
          Text('Reticulum-C: ${describe(native.reticulum)}'),
          Text('libopus: ${describe(native.opus)}'),
          if (native.codec2 case final codec2?)
            Text('Codec2: ${describe(codec2)}'),
        ],
      ],
    );
  }

  void _selectMode(VoiceMode mode) {
    setState(() => _session.selectMode(mode));
    if (!_live) {
      _ptt?.disconnect();
    } else if (mode == VoiceMode.pushToTalk && _chosenForCall) {
      _chosenForCall = false;
      final destination = _destination.text.trim();
      if (_session.hasDestination &&
          _ptt!.linkedPeer != destination.toLowerCase()) {
        _ptt!.select(destination);
      }
    }
  }

  void _startCall() {
    FocusScope.of(context).unfocus();
    if (_calls case final calls?) {
      unawaited(calls.start(_destination.text.trim()));
      return;
    }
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
    if (event.buttons != kPrimaryButton) return;
    if (_live) {
      _talkPointer = event.pointer;
      FocusScope.of(context).unfocus();
      unawaited(_ptt!.startTalking());
      return;
    }
    if (!_session.start()) return;
    FocusScope.of(context).unfocus();
    setState(() => _talkPointer = event.pointer);
  }

  void _stopTalking(PointerEvent event) {
    if (event.pointer != _talkPointer) return;
    if (_live) {
      _talkPointer = null;
      _ptt!.stopTalking();
    } else {
      _stopSession();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = _session.mode;
    final isCall = mode == VoiceMode.call;
    final ptt = _live ? _ptt : null;
    final talking = ptt?.talking ?? false;
    final calls = _calls;
    final inCall = _inCall;
    final idle = _session.isIdle && !talking && !inCall;
    // Radio and device tests use the same hardware or network as a connection.
    final offline = ptt == null || ptt.state == PttState.disconnected;
    final status = ptt != null
        ? ptt.talking && !ptt.fallingBehind
              ? 'Talking'
              : ptt.receiving
              ? 'Receiving'
              : isCall && ptt.overRadio && ptt.state == PttState.connected
              ? 'Calls need a server connection.'
              : ptt.message.isEmpty
              ? 'Not connected'
              : ptt.message
        : switch (_session.activity) {
            VoiceActivity.calling => 'Demo call active',
            VoiceActivity.transmitting => 'Demo transmission active',
            VoiceActivity.idle when !_session.hasDestination =>
              'Enter a destination',
            VoiceActivity.idle => isCall ? 'Ready to call' : 'Ready to talk',
          };
    final canTalk = ptt == null
        ? _session.hasDestination
        : ptt.linkedPeer == _destination.text.trim().toLowerCase() &&
              !(ptt.overRadio && ptt.radioVoice == null) &&
              !ptt.receiving;

    // In a call this stays at the bottom of the screen, wherever it is scrolled.
    final callPanel = calls == null
        ? null
        : CallPanel(
            calls: calls,
            name: _names[calls.peer] ?? calls.peer,
            onStart:
                ptt!.state == PttState.connected &&
                    !ptt.overRadio &&
                    _session.hasDestination &&
                    ptt.destination != _destination.text.trim().toLowerCase()
                ? _startCall
                : null,
            onAnswer: () => unawaited(_answer()),
          );

    return Scaffold(
      bottomNavigationBar: inCall
          ? Material(
              elevation: 3,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: callPanel,
                ),
              ),
            )
          : null,
      appBar: AppBar(
        title: const Text('RMobl'),
        actions: [
          if (widget.radio case final radio?)
            IconButton(
              tooltip: 'Radio',
              onPressed: idle && offline ? () => _openRadio(radio) : null,
              icon: const Icon(Icons.settings_input_antenna),
            ),
          if (_messaging case final messaging?)
            IconButton(
              tooltip: 'Messages',
              onPressed: idle ? _openMessages : null,
              icon: Badge.count(
                count: messaging.totalUnread,
                isLabelVisible: messaging.totalUnread > 0,
                child: const Icon(Icons.chat_outlined),
              ),
            ),
          IconButton(
            tooltip: 'Contacts',
            onPressed: idle ? _openContacts : null,
            icon: const Icon(Icons.contacts_outlined),
          ),
          if (deviceTestsBuilder() case final builder?)
            IconButton(
              tooltip: 'Device tests',
              onPressed: idle && offline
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
                    ptt == null
                        ? 'Local preview · calls are simulated'
                        : isCall
                        ? 'Live calls over Reticulum'
                        : 'Live push-to-talk over Reticulum',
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
                    onSelectionChanged: idle
                        ? (selection) => _selectMode(selection.single)
                        : null,
                  ),
                  const SizedBox(height: 16),
                  if (ptt != null) ...[
                    PttPanel(
                      session: ptt,
                      store: widget.connectionStore,
                      serial: widget.serialDevices,
                      bluetooth: widget.bluetoothDevices,
                      names: _names,
                      onAccept: (caller) => _ptt?.accept(caller),
                      onAlwaysAccept: (caller) =>
                          unawaited(_alwaysAccept(caller)),
                      onPeer: (peer) {
                        _destination.text = peer;
                        _chooseDestination(peer);
                      },
                    ),
                    const SizedBox(height: 16),
                  ],
                  TextField(
                    controller: _destination,
                    enabled: idle,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onChanged: _chooseDestination,
                    decoration: InputDecoration(
                      labelText: 'Reticulum destination',
                      helperText:
                          _names[_destination.text.trim().toLowerCase()] ??
                          '32 hexadecimal characters',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: 'Choose contact',
                        icon: const Icon(Icons.contacts_outlined),
                        onPressed: idle
                            ? () => unawaited(_chooseContact())
                            : null,
                      ),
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
                  if (inCall)
                    const SizedBox.shrink()
                  else if (isCall && callPanel != null)
                    callPanel
                  else if (isCall)
                    FilledButton.icon(
                      onPressed: _session.isIdle
                          ? (_session.hasDestination ? _startCall : null)
                          : _stopSession,
                      icon: Icon(_session.isIdle ? Icons.call : Icons.call_end),
                      label: Text(_session.isIdle ? 'Start call' : 'End call'),
                    )
                  else
                    _PushToTalkButton(
                      enabled: canTalk,
                      transmitting:
                          talking ||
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

/// Names a caller being saved as a contact.
class _CallerNameDialog extends StatefulWidget {
  const _CallerNameDialog();

  @override
  State<_CallerNameDialog> createState() => _CallerNameDialogState();
}

class _CallerNameDialogState extends State<_CallerNameDialog> {
  String _name = '';

  void _save() {
    final name = _name.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save contact'),
      scrollable: true,
      content: TextField(
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Name'),
        onChanged: (value) => _name = value,
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
