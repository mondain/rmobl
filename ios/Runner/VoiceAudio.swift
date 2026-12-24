import AVFoundation
import AudioToolbox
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
    let engine: AVAudioEngine
    let sink: FlutterEventSink
    var pending = [Int16]()
    var active = true
    init(engine: AVAudioEngine, sink: @escaping FlutterEventSink) {
      self.engine = engine
      self.sink = sink
    }
  }

  private final class Playback {
    let engine: AVAudioEngine
    let player = AVAudioPlayerNode()
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    var outstanding = 0
    var queuedSeconds = 0.0
    var finish: FlutterResult?
    var finishRequested = false
    var timeout: DispatchWorkItem?
    var done = false
    init(engine: AVAudioEngine) { self.engine = engine }
  }

  private let methods: FlutterMethodChannel
  private let frames: FlutterEventChannel
  private var foreground = UIApplication.shared.applicationState != .background
  private var capture: Capture?
  private var playback: Playback?
  private var observers = [NSObjectProtocol]()
  private let ringer = CallRinger()
  private var inCall = false
  private var speaker = false
  /// Capture and playback share one engine in a call, so that voice processing
  /// can cancel what is played from what the microphone hears.
  private var callEngine: AVAudioEngine?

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
    // A change of route stops an engine.
    observers.append(
      center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) {
        [weak self] note in
        if let engine = note.object as? AVAudioEngine, engine === self?.callEngine {
          self?.restartCall()
        }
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
    ringer.stop()
    endCall()
  }

  /// A call or an alarm took the audio hardware.
  private func interrupt() {
    if let sink = capture?.sink { sink(FlutterError(code: "microphone", message: "Audio was interrupted", details: nil)) }
    stopCapture()
    stopPlayback()
    ringer.stop()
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
    case "callStart":
      startCall(result)
    case "callSpeaker":
      speaker = call.arguments as? Bool ?? false
      if inCall { route() }
      result(nil)
    case "callEnd":
      endCall()
      result(nil)
    case "ringStart":
      if foreground { ringer.ring() }
      result(nil)
    case "ringBackStart":
      if foreground { ringer.ringBack() }
      result(nil)
    case "ringStop":
      ringer.stop()
      deactivateSessionIfIdle()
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
    // A call starts on the earpiece.
    try session.setCategory(
      .playAndRecord, mode: .voiceChat,
      options: inCall ? [.allowBluetooth] : [.defaultToSpeaker, .allowBluetooth])
    try session.setPreferredSampleRate(sampleRate)
    try session.setActive(true)
    if inCall && speaker { try session.overrideOutputAudioPort(.speaker) }
  }

  // MARK: Calls

  private func startCall(_ result: FlutterResult) {
    endCall()
    if !foreground {
      result(FlutterError(code: "background", message: "The app is not in the foreground", details: nil))
      return
    }
    inCall = true
    let engine = AVAudioEngine()
    do {
      try activateSession()
      // Only possible while the engine is stopped.
      try engine.inputNode.setVoiceProcessingEnabled(true)
      _ = engine.mainMixerNode
    } catch {
      endCall()
      result(FlutterError(code: "microphone", message: "Could not start the call audio", details: nil))
      return
    }
    callEngine = engine
    route()
    result(nil)
  }

  private func route() {
    try? AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
    UIDevice.current.isProximityMonitoringEnabled = !speaker
  }

  private func endCall() {
    speaker = false
    guard inCall else { return }
    inCall = false
    UIDevice.current.isProximityMonitoringEnabled = false
    stopCapture()
    stopPlayback()
    callEngine?.stop()
    callEngine = nil
    deactivateSessionIfIdle()
  }

  private func restartCall() {
    guard let engine = callEngine else { return }
    if !engine.isRunning {
      // The microphone's format may have changed with the route.
      if let current = capture, current.engine === engine {
        engine.inputNode.removeTap(onBus: 0)
        if !tap(current) {
          current.sink(FlutterError(code: "microphone", message: "Audio was interrupted", details: nil))
          stopCapture()
          return
        }
      }
      try? engine.start()
    }
    // After a change the player renders nothing until started afresh, though it
    // reports playing, even when the engine is already running again.
    if let current = playback, current.engine === engine, engine.isRunning {
      current.player.stop()
      current.player.play()
    }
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
    var opened: Capture?
    do {
      try activateSession()
      let started = Capture(engine: callEngine ?? AVAudioEngine(), sink: events)
      opened = started
      guard tap(started) else { throw NSError(domain: "rmobl", code: 1) }
      if !started.engine.isRunning { try started.engine.start() }
    } catch {
      opened?.engine.inputNode.removeTap(onBus: 0)
      return FlutterError(code: "microphone", message: "Could not start the microphone", details: nil)
    }
    capture = opened
    return nil
  }

  private func tap(_ target: Capture) -> Bool {
    let input = target.engine.inputNode
    let hardware = input.outputFormat(forBus: 0)
    guard hardware.sampleRate > 0,
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: hardware, to: format)
    else { return false }
    input.installTap(onBus: 0, bufferSize: 1024, format: hardware) {
      [weak self, weak target] buffer, _ in
      guard let target else { return }
      self?.convert(buffer, with: converter, target: format, capture: target)
    }
    return true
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
    if stopping.engine !== callEngine { stopping.engine.stop() }
    deactivateSessionIfIdle()
  }

  private func deactivateSessionIfIdle() {
    if capture == nil && playback == nil && !inCall && !ringer.isRinging {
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
    var opened: Playback?
    do {
      try activateSession()
      let started = Playback(engine: callEngine ?? AVAudioEngine())
      opened = started
      started.engine.attach(started.player)
      started.engine.connect(started.player, to: started.engine.mainMixerNode, format: started.format)
      if !started.engine.isRunning { try started.engine.start() }
      started.player.play()
    } catch {
      if let failed = opened { release(failed) }
      result(FlutterError(code: "speaker", message: "Could not start playback", details: nil))
      return
    }
    playback = opened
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
    release(current)
    deactivateSessionIfIdle()
    current.finish?(played)
  }

  /// The call's engine outlives any one playback.
  private func release(_ finished: Playback) {
    if finished.engine === callEngine {
      finished.engine.detach(finished.player)
    } else {
      finished.engine.stop()
    }
  }

  private func stopPlayback() {
    guard let stopping = playback else { return }
    complete(stopping, played: false)
  }
}

/// The ringtone and vibration of an incoming call, and the tone a caller hears.
/// Both tones are made here, so there are no sound files.
private final class CallRinger {
  private var player: AVAudioPlayer?
  private var buzz: Timer?

  var isRinging: Bool { player != nil }

  /// Follows the silent switch for sound, and the system's setting for
  /// vibration.
  func ring() {
    stop()
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.soloAmbient)
    try? session.setActive(true)
    // Two short bursts, then quiet.
    play(
      tone([(880, 0.4), (0, 0.2), (880, 0.4), (0, 2.0)]))
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    buzz = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
      AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }
  }

  func ringBack() {
    stop()
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
    try? session.setActive(true)
    play(tone([(440, 2.0), (0, 4.0)]))
  }

  func stop() {
    buzz?.invalidate()
    buzz = nil
    player?.stop()
    player = nil
  }

  private func play(_ data: Data) {
    player = try? AVAudioPlayer(data: data)
    player?.numberOfLoops = -1
    player?.play()
  }

  /// A mono 16-bit WAV file of the parts, each a pitch in hertz and seconds.
  private func tone(_ parts: [(Double, Double)]) -> Data {
    var samples = Data()
    for (pitch, seconds) in parts {
      for i in 0..<Int(seconds * sampleRate) {
        let value = Int16(sin(2 * .pi * pitch * Double(i) / sampleRate) * 9000)
        withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
      }
    }
    var data = Data()
    func text(_ value: String) { data.append(contentsOf: value.utf8) }
    func number<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    text("RIFF")
    number(UInt32(36 + samples.count))
    text("WAVEfmt ")
    number(UInt32(16))
    number(UInt16(1))
    number(UInt16(1))
    number(UInt32(sampleRate))
    number(UInt32(sampleRate) * 2)
    number(UInt16(2))
    number(UInt16(16))
    text("data")
    number(UInt32(samples.count))
    data.append(samples)
    return data
  }
}
