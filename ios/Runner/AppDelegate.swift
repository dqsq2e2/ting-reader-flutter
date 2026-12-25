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
