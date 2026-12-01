import CoreBluetooth
import Flutter

private let scanSeconds = 3.0
private let openSeconds = 60.0
private let writeSeconds = 5.0

/// RNodes, stock and Reticulum-C, name themselves "RNode XXXX".
private let namePrefix = "RNode"

/// The Nordic UART service: the host writes to RX and is notified on TX.
private let uartService = CBUUID(string: "6e400001-b5a3-f393-e0a9-e50e24dcca9e")
private let rxCharacteristic = CBUUID(string: "6e400002-b5a3-f393-e0a9-e50e24dcca9e")
private let txCharacteristic = CBUUID(string: "6e400003-b5a3-f393-e0a9-e50e24dcca9e")

/// The KISS frame delimiter, which a radio ignores on its own. Writing it
/// proves that the link is paired.
private let probe = Data([0xC0])

/// ATT statuses that mean the link is not paired well enough.
private let pairingStatuses: Set<Int> = [
  CBATTError.insufficientAuthentication.rawValue,
  CBATTError.insufficientAuthorization.rawValue,
  CBATTError.insufficientEncryption.rawValue,
  CBATTError.insufficientEncryptionKeySize.rawValue,
]

/// Moves bytes to and from one RNode over Bluetooth LE. The same contract as
/// BleSerial.kt: listening to the data stream receives, and the stream ends
/// when the radio is lost. Writes are sent in order, one at a time, and closing
/// waits for them. All state belongs to the main queue.
final class BleSerial: NSObject, FlutterStreamHandler, CBCentralManagerDelegate,
  CBPeripheralDelegate
{
  private final class Write {
    var rest: Data
    let result: FlutterResult
    init(_ bytes: Data, _ result: @escaping FlutterResult) {
      rest = bytes
      self.result = result
    }
  }

  /// One connection to a radio. Only the one in `link` is listened to.
  private final class Link {
    let peripheral: CBPeripheral
    var opening: FlutterResult?
    var receive: CBCharacteristic?
    var notify: CBCharacteristic?
    var probing = false
    /// Set once the connection has been asked for.
    var connecting = false
    var cancelWait: DispatchWorkItem?
    var ready = false
    var writes: [Write] = []
    var sending = false
    var closing: [FlutterResult] = []
    var connectTimeout: DispatchWorkItem?
    var writeTimeout: DispatchWorkItem?

    init(_ peripheral: CBPeripheral, _ opening: @escaping FlutterResult) {
      self.peripheral = peripheral
      self.opening = opening
    }
  }

  private let methods: FlutterMethodChannel
  private let data: FlutterEventChannel
  private var central: CBCentralManager?
  private var sink: FlutterEventSink?
  private var link: Link?

  /// Work waiting for Bluetooth to report a state other than unknown.
  private var settling: [(CBManagerState) -> Void] = []

  /// What the last scan found, kept because a peripheral must be held to be used.
  private var known: [UUID: CBPeripheral] = [:]
  private var names: [UUID: String] = [:]
  private var listing: [FlutterResult] = []
  private var scanEnd: DispatchWorkItem?

  /// Peripherals we cancelled, whose disconnect has yet to be reported. That
  /// report belongs to the link that was ended, not to one opened since.
  private var cancelled: Set<UUID> = []

  /// Identifies the open that may still go ahead once Bluetooth has settled.
  private var pendingOpen: UUID?

  init(messenger: FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "org.gregoire.rmobl/ble", binaryMessenger: messenger)
    data = FlutterEventChannel(name: "org.gregoire.rmobl/ble/data", binaryMessenger: messenger)
    super.init()
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    data.setStreamHandler(self)
  }

  func dispose() {
    methods.setMethodCallHandler(nil)
    data.setStreamHandler(nil)
    sink = nil
    pendingOpen = nil
    if let current = link { end(current) }
  }

  // MARK: Calls

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "list":
      list(result)
    case "open":
      guard let id = (call.arguments as? [String: Any])?["id"] as? String,
        let uuid = UUID(uuidString: id)
      else {
        result(FlutterError(code: "open", message: "Expected a device", details: nil))
        return
      }
      open(uuid, result)
    case "write":
      guard let bytes = (call.arguments as? FlutterStandardTypedData)?.data else {
        result(FlutterError(code: "open", message: "Expected bytes", details: nil))
        return
      }
      guard let current = link, current.ready else {
        result(FlutterError(code: "gone", message: "No radio is open", details: nil))
        return
      }
      write(current, bytes, result)
    case "close":
      close(result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func refusal(_ state: CBManagerState) -> String? {
    switch state {
    case .poweredOn: return nil
    case .unauthorized: return "permission"
    case .poweredOff: return "off"
    default: return "unsupported"
    }
  }

  private func failure(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }

  /// Runs `action` once Bluetooth has a state. The first call makes the central
  /// manager, which is when iOS asks for permission.
  private func whenSettled(_ action: @escaping (CBManagerState) -> Void) {
    let manager =
      central
      ?? {
        let made = CBCentralManager(delegate: self, queue: .main)
        central = made
        return made
      }()
    switch manager.state {
    case .unknown, .resetting:
      settling.append(action)
    default:
      action(manager.state)
    }
  }

  // MARK: Listing

  private func list(_ result: @escaping FlutterResult) {
    whenSettled { [self] state in
      if let code = refusal(state) {
        result(failure(code, "Bluetooth cannot be used"))
        return
      }
      listing.append(result)
      if listing.count == 1 { scan() }
    }
  }

  private func scan() {
    guard let manager = central else { return }
    // Only what this scan finds: a radio seen before may since have gone.
    known = [:]
    names = [:]
    manager.scanForPeripherals(withServices: [uartService], options: nil)
    let end = DispatchWorkItem { [weak self] in self?.finishScan() }
    scanEnd = end
    DispatchQueue.main.asyncAfter(deadline: .now() + scanSeconds, execute: end)
  }

  private func finishScan() {
    guard let manager = central else { return }
    scanEnd = nil
    manager.stopScan()
    for held in manager.retrieveConnectedPeripherals(withServices: [uartService]) {
      known[held.identifier] = known[held.identifier] ?? held
    }
    var radios: [(id: String, name: String)] = []
    for (id, peripheral) in known {
      guard let name = names[id] ?? peripheral.name, name.hasPrefix(namePrefix) else { continue }
      radios.append((id.uuidString, name))
    }
    let found = radios.sorted { $0.name < $1.name }.map { ["id": $0.id, "name": $0.name] }
    let waiting = listing
    listing = []
    for result in waiting { result(found) }
  }

  private func abandonScan(_ code: String) {
    scanEnd?.cancel()
    scanEnd = nil
    central?.stopScan()
    let waiting = listing
    listing = []
    for result in waiting { result(failure(code, "Bluetooth cannot be used")) }
  }

  // MARK: Opening

  private func open(_ id: UUID, _ result: @escaping FlutterResult) {
    let token = UUID()
    pendingOpen = token
    // A new attempt ends what came before, finished or not.
    if let previous = link { fail(previous, "open") }
    whenSettled { [self] state in
      guard pendingOpen == token else {
        result(failure("open", "The connection was given up"))
        return
      }
      pendingOpen = nil
      if let code = refusal(state) {
        result(failure(code, "Bluetooth cannot be used"))
        return
      }
      guard let manager = central,
        let peripheral = known[id] ?? manager.retrievePeripherals(withIdentifiers: [id]).first
      else {
        result(failure("unreachable", "The radio was not found"))
        return
      }
      known[id] = peripheral
      let current = Link(peripheral, result)
      link = current
      peripheral.delegate = self
      let timeout = DispatchWorkItem { [weak self] in self?.fail(current, "unreachable") }
      current.connectTimeout = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + openSeconds, execute: timeout)
      connect(current)
    }
  }

  /// Asks for the connection. A cancel still being reported for this peripheral
  /// is waited for first, because its report would otherwise be taken for this
  /// connection's, which would fail at once.
  private func connect(_ current: Link) {
    guard link === current, !current.connecting else { return }
    let id = current.peripheral.identifier
    if cancelled.contains(id) {
      let fallback = DispatchWorkItem { [weak self] in
        self?.cancelled.remove(id)
        self?.connect(current)
      }
      current.cancelWait = fallback
      DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: fallback)
      return
    }
    current.connecting = true
    central?.connect(current.peripheral, options: nil)
  }

  /// A cancel was reported: if a connection was waiting for it, it goes ahead.
  private func cancelReported(_ peripheral: CBPeripheral) -> Bool {
    guard cancelled.remove(peripheral.identifier) != nil else { return false }
    if let current = link, current.peripheral === peripheral {
      current.cancelWait?.cancel()
      current.cancelWait = nil
      connect(current)
    }
    return true
  }

  private func code(for error: Error?, otherwise: String) -> String {
    guard let error = error as NSError? else { return otherwise }
    if error.domain == CBATTErrorDomain && pairingStatuses.contains(error.code) {
      return "unpaired"
    }
    if error.domain == CBErrorDomain
      && (error.code == CBError.peerRemovedPairingInformation.rawValue
        || error.code == CBError.encryptionTimedOut.rawValue)
    {
      return "unpaired"
    }
    return otherwise
  }

  // MARK: Writing and closing

  private func write(_ current: Link, _ bytes: Data, _ result: @escaping FlutterResult) {
    if bytes.isEmpty {
      result(nil)
      return
    }
    current.writes.append(Write(bytes, result))
    send(current)
  }

  /// Sends the next chunk, unless one is on its way.
  private func send(_ current: Link) {
    guard !current.sending, let next = current.writes.first, let target = current.receive else {
      return
    }
    let size = max(1, current.peripheral.maximumWriteValueLength(for: .withoutResponse))
    let chunk = next.rest.prefix(size)
    next.rest = Data(next.rest.dropFirst(chunk.count))
    current.sending = true
    let timeout = DispatchWorkItem { [weak self] in self?.fail(current, "open") }
    current.writeTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + writeSeconds, execute: timeout)
    current.peripheral.writeValue(Data(chunk), for: target, type: .withResponse)
  }

  private func sent(_ current: Link, _ error: Error?) {
    current.writeTimeout?.cancel()
    current.writeTimeout = nil
    if error != nil {
      fail(current, "open")
      return
    }
    current.sending = false
    guard let head = current.writes.first else { return }
    if head.rest.isEmpty {
      current.writes.removeFirst()
      head.result(nil)
    }
    if current.writes.isEmpty && !current.closing.isEmpty {
      end(current)
    } else {
      send(current)
    }
  }

  private func close(_ result: @escaping FlutterResult) {
    // An open still waiting for Bluetooth to settle is given up too.
    pendingOpen = nil
    guard let current = link else {
      result(nil)
      return
    }
    if current.opening != nil {
      // Given up while connecting: the open fails, and nothing waits.
      fail(current, "open")
      result(nil)
      return
    }
    current.closing.append(result)
    if current.writes.isEmpty { end(current) }
  }

  /// Ends the link because of `code`, telling whoever is waiting.
  private func fail(_ current: Link, _ code: String) {
    guard link === current else { return }
    let attempt = current.opening
    current.opening = nil
    attempt?(failure(code, "The radio did not open"))
    if current.ready {
      sink?(FlutterEndOfEventStream)
      sink = nil
    }
    end(current)
  }

  /// Lets the connection go. Writes still waiting have failed.
  private func end(_ current: Link) {
    guard link === current else { return }
    link = nil
    current.ready = false
    current.connectTimeout?.cancel()
    current.writeTimeout?.cancel()
    let writes = current.writes
    current.writes = []
    for waiting in writes { waiting.result(failure("gone", "The radio was lost")) }
    if let notify = current.notify, current.peripheral.state == .connected {
      current.peripheral.setNotifyValue(false, for: notify)
    }
    current.cancelWait?.cancel()
    if current.peripheral.state != .disconnected {
      cancelled.insert(current.peripheral.identifier)
    }
    central?.cancelPeripheralConnection(current.peripheral)
    let closing = current.closing
    current.closing = []
    for result in closing { result(nil) }
  }

  // MARK: Data stream

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    guard link?.ready == true else {
      events(FlutterEndOfEventStream)
      return nil
    }
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  // MARK: CBCentralManagerDelegate

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    let state = central.state
    // Any state but this one has lost the connection, a reset included.
    if state != .poweredOn, let current = link {
      fail(current, state == .poweredOff ? "off" : "unreachable")
    }
    // Still to settle, so what is waiting goes on waiting.
    if state == .unknown || state == .resetting { return }
    let waiting = settling
    settling = []
    for action in waiting { action(state) }
    if state != .poweredOn, let code = refusal(state) { abandonScan(code) }
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    known[peripheral.identifier] = peripheral
    // The advertised name is current; the cached one may be from an older radio.
    if let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String {
      names[peripheral.identifier] = advertised
    }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard let current = link, current.peripheral === peripheral, current.connecting else {
      return
    }
    peripheral.discoverServices([uartService])
  }

  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    if cancelReported(peripheral) { return }
    guard let current = link, current.peripheral === peripheral else { return }
    fail(current, code(for: error, otherwise: "unreachable"))
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    if cancelReported(peripheral) { return }
    guard let current = link, current.peripheral === peripheral else { return }
    fail(current, code(for: error, otherwise: "unreachable"))
  }

  // MARK: CBPeripheralDelegate

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let current = link, current.peripheral === peripheral else { return }
    if error != nil {
      fail(current, code(for: error, otherwise: "unreachable"))
      return
    }
    guard let service = peripheral.services?.first(where: { $0.uuid == uartService }) else {
      fail(current, "service")
      return
    }
    peripheral.discoverCharacteristics([rxCharacteristic, txCharacteristic], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard let current = link, current.peripheral === peripheral else { return }
    if error != nil {
      fail(current, code(for: error, otherwise: "unreachable"))
      return
    }
    let found = service.characteristics ?? []
    current.receive = found.first { $0.uuid == rxCharacteristic }
    current.notify = found.first { $0.uuid == txCharacteristic }
    guard current.receive != nil, let notify = current.notify else {
      fail(current, "service")
      return
    }
    peripheral.setNotifyValue(true, for: notify)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard let current = link, current.peripheral === peripheral,
      characteristic.uuid == txCharacteristic, current.opening != nil, !current.probing
    else { return }
    if error != nil {
      fail(current, code(for: error, otherwise: "open"))
      return
    }
    guard let target = current.receive else { return }
    // Succeeds only once this write does, so that the link is known to be paired.
    current.probing = true
    peripheral.writeValue(probe, for: target, type: .withResponse)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard let current = link, current.peripheral === peripheral else { return }
    if current.probing {
      current.probing = false
      if error != nil {
        fail(current, code(for: error, otherwise: "open"))
        return
      }
      current.connectTimeout?.cancel()
      current.connectTimeout = nil
      current.ready = true
      let attempt = current.opening
      current.opening = nil
      attempt?(nil)
    } else {
      sent(current, error)
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard let current = link, current.peripheral === peripheral, current.ready, error == nil,
      characteristic.uuid == txCharacteristic, let value = characteristic.value
    else { return }
    sink?(FlutterStandardTypedData(bytes: value))
  }
}
