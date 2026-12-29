import AVFoundation
import CoreTelephony
import Flutter
import UIKit

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  private let cellularData = CTCellularData()
  private var networkPromptTriggered = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "ting_reader/audio_decoder",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        AppleAudioPcmDecoder.handle(call: call, result: result)
      }
    }
    triggerNetworkPermissionIfNeeded()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// On mainland China iOS devices, BSD sockets targeting LAN IPs may fail
  /// without presenting the system WLAN & Cellular Data permission dialog or
  /// registering the app in Settings -> Cellular. Firing a lightweight native
  /// URLSession request when network state is restricted or unknown ensures
  /// iOS prompts the user and registers the app's network toggle.
  private func triggerNetworkPermissionIfNeeded() {
    let state = cellularData.restrictedState
    if state == .restrictedStateUnknown || state == .restricted {
      fireLightweightConnectivityProbe()
    }
    cellularData.cellularDataRestrictionDidUpdateNotifier = { [weak self] updatedState in
      if updatedState == .restrictedStateUnknown || updatedState == .restricted {
        self?.fireLightweightConnectivityProbe()
      }
    }
  }

  private func fireLightweightConnectivityProbe() {
    guard !networkPromptTriggered else { return }
    networkPromptTriggered = true
    guard let url = URL(string: "https://captive.apple.com/hotspot-detect.html") else {
      return
    }
    var request = URLRequest(url: url)
    request.httpMethod = "HEAD"
    request.timeoutInterval = 5
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
  }
}

private enum AppleAudioPcmDecoder {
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
