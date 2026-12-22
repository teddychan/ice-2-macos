import AppKit
import Combine
import CoreLocation
import Observation

@MainActor
@Observable
final class ProfileController {
    private let model: SettingsModel
    private let locationMonitor: LocationMonitoring
    private let powerMonitor: PowerMonitoring

    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    var isLocationAuthorized: Bool {
        authorizationStatus == .authorizedAlways
    }

    private(set) var entered: Set<UUID> = []

    private(set) var power = PowerState(batteryLevel: nil, isConnected: true, wifiSSID: nil)

    @ObservationIgnored private var checkTimer: AnyCancellable?
    @ObservationIgnored private var wakeObserver: AnyCancellable?
    @ObservationIgnored private var appObservers = Set<AnyCancellable>()
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private var focusResolveTask: Task<Void, Never>?
    @ObservationIgnored private var frontmostBundle: String?
    @ObservationIgnored private var frontmostSince = Date()

    init(model: SettingsModel) {
        self.model = model
        self.locationMonitor = LocationMonitor()
        self.powerMonitor = PowerMonitor()
    }

    init(
        model: SettingsModel,
        locationMonitor: LocationMonitoring,
        powerMonitor: PowerMonitoring
    ) {
        self.model = model
        self.locationMonitor = locationMonitor
        self.powerMonitor = powerMonitor
    }

    func start() {
        model.onAutomationChange = { [weak self] in self?.reload() }
        locationMonitor.onEnter = { [weak self] id in
            guard let self else {
                return
            }
            entered.insert(id)
            resolve()
        }
        locationMonitor.onExit = { [weak self] id in
            guard let self else {
                return
            }
            entered.remove(id)
            resolve()
        }
        locationMonitor.onState = { [weak self] id, isInside in
            guard let self else {
                return
            }
            if isInside {
                entered.insert(id)
            } else {
                entered.remove(id)
            }
            scheduleResolve()
        }
        locationMonitor.onAuthorizationChange = { [weak self] status in
            guard let self else {
                return
            }
            authorizationStatus = status
            refreshPower()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else {
                    return
                }
                power = powerMonitor.read()
                locationMonitor.requestStates()
                scheduleResolve()
            }
        frontmostBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        frontmostSince = Date()
        let center = NSWorkspace.shared.notificationCenter
        appObservers = [
            center.publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.applicationActivated() },
            center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.scheduleResolve() },
            center.publisher(for: NSWorkspace.didTerminateApplicationNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.scheduleResolve() },
        ]
        authorizationStatus = locationMonitor.authorizationStatus
        power = powerMonitor.read()
        restartTimer()
        reload()
    }

    func stop() {
        checkTimer?.cancel()
        checkTimer = nil
        wakeObserver?.cancel()
        wakeObserver = nil
        appObservers.removeAll()
        focusResolveTask?.cancel()
        focusResolveTask = nil
        resolveTask?.cancel()
        resolveTask = nil
        model.onAutomationChange = {}
        locationMonitor.stop()
    }

    func requestLocationAuthorization() {
        locationMonitor.requestAuthorization()
    }

    func requestCurrentLocation() async throws -> CLLocationCoordinate2D {
        let coordinate = try await locationMonitor.requestCurrentLocation()
        refreshPower()
        return coordinate
    }

    func refreshPower() {
        power = powerMonitor.read()
        resolve()
    }

    func resolveNow() {
        resolve()
    }

    private func reload() {
        let conditions = model.triggers.flatMap(\.conditions)
        let conditionIDs = Set(conditions.map(\.id))
        entered = entered.intersection(conditionIDs)
        locationMonitor.setConditions(conditions)
        locationMonitor.requestStates()
        restartTimer()
        resolve()
    }

    private func restartTimer() {
        checkTimer?.cancel()
        checkTimer = Timer.publish(
            every: model.triggerCheckInterval.seconds,
            on: .main,
            in: .common
        )
        .autoconnect()
        .sink { [weak self] _ in self?.poll() }
    }

    private func poll() {
        power = powerMonitor.read()
        resolve()
    }

    private func refreshFrontmost() {
        let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if bundle != frontmostBundle {
            frontmostBundle = bundle
            frontmostSince = Date()
        }
    }

    private var appState: AppState {
        AppState(
            runningBundles: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
            frontmostBundle: frontmostBundle,
            frontmostSince: frontmostSince
        )
    }

    private func applicationActivated() {
        refreshFrontmost()
        scheduleResolve()
        focusResolveTask?.cancel()
        let frontmost = frontmostBundle
        let delay = model.triggers
            .flatMap(\.conditions)
            .compactMap { condition -> Int? in
                guard case .appFocused(let bundle, let delay) = condition.kind,
                      bundle == frontmost
                else {
                    return nil
                }
                return delay
            }
            .max() ?? 0
        guard delay > 0 else {
            return
        }
        focusResolveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else {
                return
            }
            self?.resolve()
        }
    }

    func availableWiFiNetworks() async -> [String] {
        power = powerMonitor.read()
        let scanned = await Task.detached(priority: .userInitiated) {
            PowerMonitor.scanWiFiNetworks()
        }.value
        var names = Set(scanned)
        if let current = power.wifiSSID, !current.isEmpty {
            names.insert(current)
        }
        return names.sorted()
    }

    func availableApplications() async -> [AppChoice] {
        await Task.detached(priority: .userInitiated) {
            AppCatalog.installedApps()
        }.value
    }

    private func resolve() {
        refreshFrontmost()
        let resolution = ProfileResolver.resolve(
            triggers: model.triggers,
            profiles: model.profiles,
            defaultID: model.defaultProfileID,
            fallback: model.fallbackBehavior,
            inside: entered,
            manualID: model.manualProfileID,
            power: power,
            apps: appState,
            now: Date(),
            calendar: .current
        )
        if resolution.clearManual {
            model.clearManualProfile()
        }
        guard let id = resolution.profileID,
              let profile = model.profiles.first(where: { $0.id == id })
        else {
            model.clearActiveProfile()
            return
        }
        model.apply(profile)
    }

    private func scheduleResolve() {
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else {
                return
            }
            self?.resolve()
        }
    }
}
