import Foundation
import Network
import UIKit

final class NetworkMonitor: ObservableObject {
  static let shared = NetworkMonitor()

  @Published private(set) var isOnline = true
  @Published private(set) var isServerReachable = true

  private let monitor = NWPathMonitor()
  private let monitorQueue = DispatchQueue(label: "net.faultables.flo.networkmonitor")
  private var serverProbe: NWConnection?

  /// Bumped every time a probe starts, times out, or the device goes offline.
  /// Probe callbacks capture the generation they belong to and ignore stale
  /// results, so an orphaned timeout (or a late `.ready`) can never overwrite
  /// the outcome of a newer probe.
  private var probeGeneration = 0

  private var probeTimer: Timer?
  private let probeTimeout: TimeInterval = 3
  private let probeInterval: TimeInterval = 30

  private init() {
    if ForceOffline.isOn {
      // Debug: `-FLOForceOffline YES` pretends the device has no network at all.
      isOnline = false
      isServerReachable = false
      return
    }

    monitor.pathUpdateHandler = { [weak self] path in
      DispatchQueue.main.async {
        guard let self = self else { return }

        let wasOnline = self.isOnline
        self.isOnline = path.status == .satisfied

        if !wasOnline && self.isOnline {
          self.probeServerReachability()
          NotificationCenter.default.post(name: .networkBecameOnline, object: nil)
        } else if wasOnline && !self.isOnline {
          // Device went offline: an in-flight probe result is meaningless,
          // and nothing outside this app can reach the server either.
          self.probeGeneration += 1
          self.serverProbe?.cancel()
          self.isServerReachable = false
        }
      }
    }

    monitor.start(queue: monitorQueue)

    NotificationCenter.default.addObserver(
      self, selector: #selector(handleAppDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification, object: nil)

    probeServerReachability()
    startPeriodicProbe()
  }

  deinit {
    monitor.cancel()
    probeTimer?.invalidate()
    serverProbe?.cancel()
  }

  @objc private func handleAppDidBecomeActive() {
    probeServerReachability()
  }

  private func startPeriodicProbe() {
    probeTimer = Timer.scheduledTimer(withTimeInterval: probeInterval, repeats: true) {
      [weak self] _ in
      self?.probeServerReachability()
    }
  }

  private func serverEndpoint() -> (host: String, port: UInt16)? {
    guard
      let url = URL(string: UserDefaultsManager.serverBaseURL),
      let host = url.host, !host.isEmpty
    else {
      return nil
    }

    let scheme = url.scheme?.lowercased() ?? ""
    let port = UInt16(url.port ?? (scheme == "https" ? 443 : 80))
    return (host, port)
  }

  /// Probes TCP reachability of the configured server host.
  ///
  /// When `completion` is provided it is invoked on the main queue exactly
  /// once with the final verdict — unless a newer probe superseded this one,
  /// in which case the newer probe owns the result.
  func probeServerReachability(completion: ((Bool) -> Void)? = nil) {
    if ForceOffline.isOn {
      isServerReachable = false
      completion?(false)
      return
    }

    let generation = probeGeneration + 1
    probeGeneration = generation

    serverProbe?.cancel()

    guard isOnline else {
      isServerReachable = false
      completion?(false)
      return
    }

    guard let endpoint = serverEndpoint() else {
      // No server configured yet: leave the previous verdict untouched.
      completion?(isServerReachable)
      return
    }

    let connection = NWConnection(
      host: NWEndpoint.Host(endpoint.host),
      port: NWEndpoint.Port(rawValue: endpoint.port) ?? .https,
      using: .tcp
    )
    serverProbe = connection

    connection.stateUpdateHandler = { [weak self] state in
      DispatchQueue.main.async {
        guard let self = self, self.probeGeneration == generation else { return }

        switch state {
        case .ready:
          // Settle this probe: bumping the generation disarms its timeout below,
          // which otherwise fired 3 s later and flipped a reachable server to
          // unreachable (status dot orange, story cards "Not saved for offline").
          self.probeGeneration += 1
          self.isServerReachable = true
          connection.cancel()
          completion?(true)
        case .failed:
          self.probeGeneration += 1
          self.isServerReachable = false
          connection.cancel()
          completion?(false)
        default:
          break
        }
      }
    }

    connection.start(queue: monitorQueue)

    DispatchQueue.main.asyncAfter(deadline: .now() + probeTimeout) { [weak self] in
      guard let self = self, self.probeGeneration == generation else { return }

      // Invalidate this probe so a late `.ready`/`.failed` from it can't
      // override the timeout verdict; the periodic/app-active probes will
      // re-check.
      self.probeGeneration += 1
      self.isServerReachable = false
      connection.cancel()
      completion?(false)
    }
  }
}

/// Debug: `-FLOForceOffline YES` makes the app behave as if it were offline:
/// `NetworkMonitor` reports no network and no server, and every remote request
/// fails (see `OfflineURLProtocol`, `AlbumService.buildRemoteStreamUrl`). Compiled
/// out of Release: there `isOn` is a constant `false`.
enum ForceOffline {
  #if DEBUG
    static let isOn = UserDefaults.standard.bool(forKey: "FLOForceOffline")

    /// Installs `OfflineURLProtocol` for `URLSession.shared`. Sessions with their own
    /// configuration (Alamofire, Nuke) add it through `protocolClasses`.
    static func install() {
      guard isOn else { return }
      URLProtocol.registerClass(OfflineURLProtocol.self)
    }

    static func apply(to configuration: URLSessionConfiguration) {
      guard isOn else { return }
      configuration.protocolClasses =
        [OfflineURLProtocol.self] + (configuration.protocolClasses ?? [])
    }
  #else
    static let isOn = false
    static func install() {}
    static func apply(to configuration: URLSessionConfiguration) {}
  #endif
}

#if DEBUG
  /// Fails every http(s) request as if there were no network.
  final class OfflineURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
      let scheme = request.url?.scheme?.lowercased()
      return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
  }
#endif

extension Notification.Name {
  static let networkBecameOnline = Notification.Name("net.faultables.flo.networkBecameOnline")
}