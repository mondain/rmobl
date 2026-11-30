import Flutter
import Security
import UIKit
import UniformTypeIdentifiers

private let service = "org.gregoire.rmobl"
private let account = "ptt.identity"
private let fileLimit = 64 * 1024 * 1024

/// Keeps the push-to-talk identity in the Keychain, readable only while the
/// device is unlocked and never moved to another device or into a backup. Also
/// reads the file the user chooses to import an identity from. The same contract
/// as IdentityStore.kt.
final class IdentityStore: NSObject, UIDocumentPickerDelegate {
  private let methods: FlutterMethodChannel
  // One queue, so that reads and writes happen in order.
  private let worker = DispatchQueue(label: "org.gregoire.rmobl.identity")
  private var picking: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "org.gregoire.rmobl/identity", binaryMessenger: messenger)
    super.init()
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  func dispose() {
    methods.setMethodCallHandler(nil)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "read":
      run(result) { try self.read().map { FlutterStandardTypedData(bytes: $0) } }
    case "write":
      guard let secret = (call.arguments as? FlutterStandardTypedData)?.data else {
        result(FlutterError(code: "argument", message: "Expected bytes", details: nil))
        return
      }
      run(result) {
        try self.write(secret)
        return nil
      }
    case "copy":
      guard let text = call.arguments as? String else {
        result(FlutterError(code: "argument", message: "Expected text", details: nil))
        return
      }
      copy(text)
      result(nil)
    case "pick":
      pick(result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func run(_ result: @escaping FlutterResult, work: @escaping () throws -> Any?) {
    worker.async {
      let outcome = Result { try work() }
      DispatchQueue.main.async {
        switch outcome {
        case .success(let value): result(value)
        case .failure(let error):
          result(FlutterError(code: "identity", message: String(describing: error), details: nil))
        }
      }
    }
  }

  // MARK: Keychain

  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private func read() throws -> Data? {
    var request = query
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var found: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &found)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = found as? Data else { throw keychainError(status) }
    return data
  }

  private func write(_ secret: Data) throws {
    let status = SecItemUpdate(
      query as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
    if status == errSecSuccess { return }
    guard status == errSecItemNotFound else { throw keychainError(status) }
    var item = query
    item[kSecValueData as String] = secret
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let added = SecItemAdd(item as CFDictionary, nil)
    guard added == errSecSuccess else { throw keychainError(added) }
  }

  private func keychainError(_ status: OSStatus) -> NSError {
    NSError(
      domain: NSOSStatusErrorDomain, code: Int(status),
      userInfo: [NSLocalizedDescriptionKey: "Keychain error \(status)"])
  }

  // MARK: Clipboard and files

  /// Copies an exported key. It stays on this device and expires.
  private func copy(_ text: String) {
    UIPasteboard.general.setItems(
      [[UTType.utf8PlainText.identifier: text]],
      options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
  }

  private func pick(_ result: @escaping FlutterResult) {
    guard picking == nil else {
      result(FlutterError(code: "busy", message: "A file is already being chosen", details: nil))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(FlutterError(code: "picker", message: "Nothing to show the picker on", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    picker.delegate = self
    picking = result
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = picking else { return }
    picking = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    run(result) {
      defer { try? FileManager.default.removeItem(at: url) }
      let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      guard size <= fileLimit else {
        throw NSError(
          domain: "rmobl", code: 2, userInfo: [NSLocalizedDescriptionKey: "The file is too large"])
      }
      return FlutterStandardTypedData(bytes: try Data(contentsOf: url))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = picking
    picking = nil
    result?(nil)
  }

  private static func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
