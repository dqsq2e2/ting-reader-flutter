import AVFoundation
import Cocoa
import FlutterMacOS

// macOS 窗口通道基于 fork。官方版补最大化和全屏前退出小窗。
// 来源 sliencio/ting-reader-flutter@48d9c19
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var windowChannel: FlutterMethodChannel?
  private var audioDecoderChannel: FlutterMethodChannel?
  private var normalFrame: NSRect?
  private var normalMinSize = NSSize.zero
  private var normalLevel = NSWindow.Level.normal
  private var closeBehavior = "exit"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    delegate = self
    let channel = FlutterMethodChannel(
      name: "ting_reader/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "setMiniMode":
        self.setMiniMode(call.arguments as? Bool ?? false)
      case "setCloseBehavior":
        self.closeBehavior = call.arguments as? String ?? "ask"
      case "minimize": self.miniaturize(nil)
      case "close": self.performClose(nil)
      case "exit": NSApp.terminate(nil)
      case "toggleMaximize":
        let force = call.arguments as? Bool ?? false
        let wasMini = self.normalFrame != nil
        if wasMini { self.setMiniMode(false) }
        if !(force || wasMini) || !self.isZoomed { self.zoom(nil) }
        result(self.isZoomed)
        return
      case "startDragging":
        if let event = NSApp.currentEvent { self.performDrag(with: event) }
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }

    let decoderChannel = FlutterMethodChannel(
      name: "ting_reader/audio_decoder",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    audioDecoderChannel = decoderChannel
    decoderChannel.setMethodCallHandler { call, result in
      MacAudioPcmDecoder.handle(call: call, result: result)
    }

    super.awakeFromNib()
  }

  private func setMiniMode(_ enabled: Bool) {
    if enabled {
      guard normalFrame == nil else { return }
      normalFrame = frame
      normalMinSize = minSize
      normalLevel = level
      minSize = NSSize(width: 420, height: 174)
      setContentSize(NSSize(width: 560, height: 174))
      level = .floating
    } else if let previous = normalFrame {
      normalFrame = nil
      minSize = normalMinSize
      level = normalLevel
      setFrame(previous, display: true)
    }
    windowChannel?.invokeMethod("miniModeChanged", arguments: enabled)
  }

  func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    if normalFrame != nil { setMiniMode(false) }
    return true
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    if normalFrame != nil { setMiniMode(false) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if closeBehavior == "exit" { NSApp.terminate(nil) }
    else if closeBehavior == "minimize" { miniaturize(nil) }
    else { windowChannel?.invokeMethod("closeRequested", arguments: nil) }
    return false
  }
}

private enum MacAudioPcmDecoder {
  private static let targetSampleRate: Double = 16000.0
  private static let queue = DispatchQueue(label: "cn.tingreader.audio_pcm_decoder", qos: .userInitiated)

  static func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "decodeWindow" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          !path.isEmpty else {
      result(FlutterError(code: "invalid_args", message: "Audio path is required", details: nil))
      return
    }
    let startSeconds = max(0.0, (args["startSeconds"] as? NSNumber)?.doubleValue ?? 0.0)
    let durationSeconds = max(0.5, (args["durationSeconds"] as? NSNumber)?.doubleValue ?? 20.0)

    queue.async {
      do {
        let payload = try decodeWindow(path: path, startSeconds: startSeconds, durationSeconds: durationSeconds)
        DispatchQueue.main.async { result(payload) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "decode_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private static func decodeWindow(
    path: String,
    startSeconds: Double,
    durationSeconds: Double
  ) throws -> [String: Any] {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .audio).first else {
      throw NSError(domain: "AudioPcmDecoder", code: -1, userInfo: [NSLocalizedDescriptionKey: "No audio track found"])
    }
    let totalSeconds = CMTimeGetSeconds(asset.duration)
    if totalSeconds.isFinite && totalSeconds > 0 && startSeconds >= totalSeconds {
      return [
        "pcmBytes": FlutterStandardTypedData(bytes: Data()),
        "sampleRate": Int(targetSampleRate),
        "reachedEnd": true,
        "actualStartSeconds": startSeconds,
        "durationSeconds": 0.0,
      ]
    }

    let reader = try AVAssetReader(asset: asset)
    let startTime = CMTime(seconds: startSeconds, preferredTimescale: 600)
    let requestedDuration = CMTime(seconds: durationSeconds, preferredTimescale: 600)
    reader.timeRange = CMTimeRange(start: startTime, duration: requestedDuration)

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: targetSampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      throw NSError(domain: "AudioPcmDecoder", code: -2, userInfo: [NSLocalizedDescriptionKey: "Cannot attach audio track output"])
    }
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? NSError(domain: "AudioPcmDecoder", code: -3, userInfo: [NSLocalizedDescriptionKey: "Failed to start AVAssetReader"])
    }

    var pcmData = Data()
    while reader.status == .reading {
      guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
      if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        if CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
           let ptr = pointer, length > 0 {
          pcmData.append(UnsafeBufferPointer(start: ptr, count: length))
        }
      }
      CMSampleBufferInvalidate(sampleBuffer)
    }

    if reader.status == .failed {
      throw reader.error ?? NSError(domain: "AudioPcmDecoder", code: -4, userInfo: [NSLocalizedDescriptionKey: "AVAssetReader failed"])
    }

    let sampleCount = pcmData.count / MemoryLayout<Float>.size
    let actualDuration = Double(sampleCount) / targetSampleRate
    let reachedEnd = (totalSeconds.isFinite && totalSeconds > 0 && (startSeconds + durationSeconds) >= (totalSeconds - 0.1))
      || actualDuration < (durationSeconds - 0.35)

    return [
      "pcmBytes": FlutterStandardTypedData(bytes: pcmData),
      "sampleRate": Int(targetSampleRate),
      "reachedEnd": reachedEnd,
      "actualStartSeconds": startSeconds,
      "durationSeconds": actualDuration,
    ]
  }
}
