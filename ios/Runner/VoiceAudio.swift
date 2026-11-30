import AVFoundation
import Flutter
import UIKit

private let sampleRate = 16000.0
private let frameSamples = 320

/// Microphone capture and speaker playback of mono 16-bit PCM at 16 kHz, the
/// same contract as VoiceAudio.kt.
///
/// Listening to the capture stream records and cancelling it stops. Capture and
/// playback both stop when the app goes to the background. All entry points run
/// on the main thread.
final class VoiceAudio: NSObject, FlutterStreamHandler {
  private final class Capture {
    let engine = AVAudioEngine()
    let sink: FlutterEventSink
    var pending = [Int16]()
    var active = true
    init(sink: @escaping FlutterEventSink) { self.sink = sink }
  }

  private final class Playback {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    var outstanding = 0
    var queuedSeconds = 0.0
    var finish: FlutterResult?
    var finishRequested = false
    var timeout: DispatchWorkItem?
    var done = false
  }

  private let methods: FlutterMethodChannel
  private let frames: FlutterEventChannel
  private var foreground = UIApplication.shared.applicationState != .background
  private var capture: Capture?
  private var playback: Playback?
  private var observers = [NSObjectProtocol]()

  init(messenger: FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "org.gregoire.rmobl/audio", binaryMessenger: messenger)
    frames = FlutterEventChannel(
      name: "org.gregoire.rmobl/audio/capture", binaryMessenger: messenger)
    super.init()
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    frames.setStreamHandler(self)

    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.pause() })
    observers.append(
      center.addObserver(
        forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.foreground = true })
    observers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] note in
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if raw == AVAudioSession.InterruptionType.began.rawValue { self?.interrupt() }
      })
  }

  func dispose() {
    pause()
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    methods.setMethodCallHandler(nil)
    frames.setStreamHandler(nil)
  }

  private func pause() {
    foreground = false
    if let sink = capture?.sink { sink(FlutterEndOfEventStream) }
    stopCapture()
    stopPlayback()
  }

  /// A call or an alarm took the audio hardware.
  private func interrupt() {
    if let sink = capture?.sink { sink(FlutterError(code: "microphone", message: "Audio was interrupted", details: nil)) }
    stopCapture()
    stopPlayback()
  }

  // MARK: Methods

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "hasPermission":
      result(permission() == .granted)
    case "requestPermission":
      requestPermission(result)
    case "playbackStart":
      startPlayback(result)
    case "playbackWrite":
      if let data = (call.arguments as? FlutterStandardTypedData)?.data, !data.isEmpty {
        write(data)
      }
      result(nil)
    case "playbackFinish":
      finishPlayback(result)
    case "playbackStop":
      stopPlayback()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private enum Permission { case granted, denied, undetermined }

  private func permission() -> Permission {
    if #available(iOS 17.0, *) {
      switch AVAudioApplication.shared.recordPermission {
      case .granted: return .granted
      case .denied: return .denied
      default: return .undetermined
      }
    }
    switch AVAudioSession.sharedInstance().recordPermission {
    case .granted: return .granted
    case .denied: return .denied
    default: return .undetermined
    }
  }

  private func requestPermission(_ result: @escaping FlutterResult) {
    if permission() != .undetermined {
      result(permission() == .granted)
      return
    }
    let answer: (Bool) -> Void = { granted in
      DispatchQueue.main.async { result(granted) }
    }
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: answer)
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission(answer)
    }
  }

  private func activateSession() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
    try session.setPreferredSampleRate(sampleRate)
    try session.setActive(true)
  }

  // MARK: Capture

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stopCapture()
    if !foreground {
      return FlutterError(code: "background", message: "The app is not in the foreground", details: nil)
    }
    if permission() != .granted {
      return FlutterError(code: "permission", message: "Microphone permission is not granted", details: nil)
    }
    let started = Capture(sink: events)
    do {
      try activateSession()
      let input = started.engine.inputNode
      let hardware = input.outputFormat(forBus: 0)
      guard hardware.sampleRate > 0,
        let target = AVAudioFormat(
          commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
        let converter = AVAudioConverter(from: hardware, to: target)
      else { throw NSError(domain: "rmobl", code: 1) }
      input.installTap(onBus: 0, bufferSize: 1024, format: hardware) { [weak self] buffer, _ in
        self?.convert(buffer, with: converter, target: target, capture: started)
      }
      try started.engine.start()
    } catch {
      started.engine.inputNode.removeTap(onBus: 0)
      return FlutterError(code: "microphone", message: "Could not start the microphone", details: nil)
    }
    capture = started
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stopCapture()
    return nil
  }

  /// Runs on the audio thread.
  private func convert(
    _ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, target: AVAudioFormat,
    capture: Capture
  ) {
    let ratio = sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
    var supplied = false
    var failure: NSError?
    converter.convert(to: output, error: &failure) { _, status in
      if supplied {
        status.pointee = .noDataNow
        return nil
      }
      supplied = true
      status.pointee = .haveData
      return buffer
    }
    guard failure == nil, let samples = output.int16ChannelData?[0] else { return }
    let converted = UnsafeBufferPointer(start: samples, count: Int(output.frameLength))
    DispatchQueue.main.async { [weak self] in
      guard let self, self.capture === capture, capture.active else { return }
      capture.pending.append(contentsOf: converted)
      while capture.pending.count >= frameSamples {
        let frame = capture.pending.prefix(frameSamples).withUnsafeBufferPointer { Data(buffer: $0) }
        capture.pending.removeFirst(frameSamples)
        capture.sink(FlutterStandardTypedData(bytes: frame))
      }
    }
  }

  private func stopCapture() {
    guard let stopping = capture else { return }
    capture = nil
    stopping.active = false
    stopping.engine.inputNode.removeTap(onBus: 0)
    stopping.engine.stop()
    deactivateSessionIfIdle()
  }

  private func deactivateSessionIfIdle() {
    if capture == nil && playback == nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  // MARK: Playback

  private func startPlayback(_ result: FlutterResult) {
    stopPlayback()
    if !foreground {
      result(FlutterError(code: "background", message: "The app is not in the foreground", details: nil))
      return
    }
    let started = Playback()
    do {
      try activateSession()
      started.engine.attach(started.player)
      started.engine.connect(started.player, to: started.engine.mainMixerNode, format: started.format)
      try started.engine.start()
      started.player.play()
    } catch {
      started.engine.stop()
      result(FlutterError(code: "speaker", message: "Could not start playback", details: nil))
      return
    }
    playback = started
    result(nil)
  }

  private func write(_ data: Data) {
    guard let current = playback, !current.finishRequested else { return }
    let count = data.count / 2
    guard count > 0,
      let buffer = AVAudioPCMBuffer(pcmFormat: current.format, frameCapacity: AVAudioFrameCount(count)),
      let channel = buffer.floatChannelData?[0]
    else { return }
    data.withUnsafeBytes { raw in
      let samples = raw.bindMemory(to: Int16.self)
      for i in 0..<count { channel[i] = Float(Int16(littleEndian: samples[i])) / 32768 }
    }
    buffer.frameLength = AVAudioFrameCount(count)
    current.outstanding += 1
    current.queuedSeconds += Double(count) / sampleRate
    current.player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) {
      [weak self, weak current] _ in
      DispatchQueue.main.async {
        guard let self, let current else { return }
        current.outstanding -= 1
        self.completeIfPlayed(current)
      }
    }
  }

  private func finishPlayback(_ result: @escaping FlutterResult) {
    guard let current = playback, current.finish == nil else {
      result(false)
      return
    }
    current.finish = result
    current.finishRequested = true
    // A limit for outputs that stall.
    let timeout = DispatchWorkItem { [weak self, weak current] in
      guard let self, let current else { return }
      self.complete(current, played: true)
    }
    current.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + current.queuedSeconds + 2, execute: timeout)
    completeIfPlayed(current)
  }

  private func completeIfPlayed(_ current: Playback) {
    if current.finishRequested && current.outstanding <= 0 { complete(current, played: true) }
  }

  private func complete(_ current: Playback, played: Bool) {
    guard !current.done else { return }
    current.done = true
    current.timeout?.cancel()
    if playback === current { playback = nil }
    current.player.stop()
    current.engine.stop()
    deactivateSessionIfIdle()
    current.finish?(played)
  }

  private func stopPlayback() {
    guard let stopping = playback else { return }
    complete(stopping, played: false)
  }
}
