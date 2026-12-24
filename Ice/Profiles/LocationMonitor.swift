import CoreLocation
import Foundation
import OSLog

@MainActor
protocol LocationMonitoring: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    var onEnter: ((UUID) -> Void)? { get set }
    var onExit: ((UUID) -> Void)? { get set }
    var onState: ((UUID, Bool) -> Void)? { get set }
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)? { get set }

    func requestAuthorization()
    func setConditions(_ conditions: [ProfileCondition])
    func requestStates()
    func requestCurrentLocation() async throws -> CLLocationCoordinate2D
    func stop()
}

enum LocationError: Error {
    case notAuthorized
    case unavailable
}

@MainActor
final class LocationMonitor: NSObject, LocationMonitoring {
    private let manager = CLLocationManager()
    private let logger = Logger(subsystem: Constants.bundleIdentifier, category: "Location")

    private var regionConditions: [String: UUID] = [:]
    private var conditions: [ProfileCondition] = []
    private var locationContinuations: [CheckedContinuation<CLLocationCoordinate2D, Error>] = []
    private var authorizationContinuation: CheckedContinuation<Void, Never>?
    private var authorizationTimeoutTask: Task<Void, Never>?
    private var locationTimeoutTask: Task<Void, Never>?
    private var stateRequestTask: Task<Void, Never>?

    var onEnter: ((UUID) -> Void)?
    var onExit: ((UUID) -> Void)?
    var onState: ((UUID, Bool) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    private var isAuthorized: Bool {
        authorizationStatus == .authorizedAlways
    }

    func requestAuthorization() {
        guard manager.authorizationStatus == .notDetermined else {
            return
        }
        manager.requestAlwaysAuthorization()
    }

    func setConditions(_ conditions: [ProfileCondition]) {
        self.conditions = conditions
        stateRequestTask?.cancel()
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        regionConditions.removeAll()
        guard isAuthorized else {
            logger.notice("Not monitoring locations: authorization is \(String(describing: self.authorizationStatus), privacy: .public)")
            return
        }
        var count = 0
        for condition in conditions {
            guard case .location(let location) = condition.kind else {
                continue
            }
            guard count < 20 else {
                logger.error("Not monitoring more than 20 regions; some trigger locations are inactive")
                return
            }
            let identifier = condition.id.uuidString
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(
                    latitude: location.latitude,
                    longitude: location.longitude
                ),
                radius: max(100, location.radius),
                identifier: identifier
            )
            region.notifyOnEntry = true
            region.notifyOnExit = true
            regionConditions[identifier] = condition.id
            manager.startMonitoring(for: region)
            manager.requestState(for: region)
            count += 1
        }
        logger.notice("Monitoring \(count, privacy: .public) location conditions; monitored regions: \(self.manager.monitoredRegions.count, privacy: .public)")
        requestStates()
        stateRequestTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else {
                return
            }
            self?.requestStates()
        }
    }

    func requestStates() {
        for region in manager.monitoredRegions {
            manager.requestState(for: region)
        }
    }

    func requestCurrentLocation() async throws -> CLLocationCoordinate2D {
        if authorizationStatus == .notDetermined {
            requestAuthorization()
            await waitForAuthorization()
        }
        guard isAuthorized else {
            throw LocationError.notAuthorized
        }
        return try await withCheckedThrowingContinuation { continuation in
            locationContinuations.append(continuation)
            locationTimeoutTask?.cancel()
            locationTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, !self.locationContinuations.isEmpty else {
                    return
                }
                let continuations = self.locationContinuations
                self.locationContinuations.removeAll()
                self.locationTimeoutTask = nil
                for continuation in continuations {
                    continuation.resume(throwing: LocationError.unavailable)
                }
            }
            manager.requestLocation()
        }
    }

    func stop() {
        stateRequestTask?.cancel()
        stateRequestTask = nil
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        regionConditions.removeAll()
        conditions.removeAll()
        manager.delegate = nil
        authorizationTimeoutTask?.cancel()
        authorizationTimeoutTask = nil
        authorizationContinuation?.resume()
        authorizationContinuation = nil
        locationTimeoutTask?.cancel()
        locationTimeoutTask = nil
        for continuation in locationContinuations {
            continuation.resume(throwing: LocationError.unavailable)
        }
        locationContinuations.removeAll()
    }

    private func waitForAuthorization() async {
        await withCheckedContinuation { continuation in
            authorizationContinuation = continuation
            authorizationTimeoutTask?.cancel()
            authorizationTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, let continuation = self.authorizationContinuation else {
                    return
                }
                self.authorizationContinuation = nil
                self.authorizationTimeoutTask = nil
                continuation.resume()
            }
        }
    }
}

extension LocationMonitor: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            let status = manager.authorizationStatus
            logger.notice("Location authorization changed: \(String(describing: status), privacy: .public)")
            onAuthorizationChange?(status)
            if status != .notDetermined {
                authorizationTimeoutTask?.cancel()
                authorizationTimeoutTask = nil
                authorizationContinuation?.resume()
                authorizationContinuation = nil
            }
            if status == .authorizedAlways {
                setConditions(conditions)
            } else if status == .denied || status == .restricted {
                for region in manager.monitoredRegions {
                    manager.stopMonitoring(for: region)
                }
                regionConditions.removeAll()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        MainActor.assumeIsolated {
            guard let id = regionConditions[region.identifier] else {
                logger.notice("Entered unknown region \(region.identifier, privacy: .public)")
                return
            }
            logger.notice("Entered region \(region.identifier, privacy: .public)")
            onEnter?(id)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        MainActor.assumeIsolated {
            guard let id = regionConditions[region.identifier] else {
                return
            }
            logger.notice("Exited region \(region.identifier, privacy: .public)")
            onExit?(id)
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didDetermineState state: CLRegionState,
        for region: CLRegion
    ) {
        MainActor.assumeIsolated {
            guard state != .unknown, let id = regionConditions[region.identifier] else {
                return
            }
            logger.notice("Region \(region.identifier, privacy: .public) state: \(String(describing: state), privacy: .public)")
            onState?(id, state == .inside)
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        monitoringDidFailFor region: CLRegion?,
        withError error: Error
    ) {
        MainActor.assumeIsolated {
            logger.error("Region monitoring failed for \(region?.identifier ?? "nil", privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last, !locationContinuations.isEmpty else {
                return
            }
            locationTimeoutTask?.cancel()
            locationTimeoutTask = nil
            let continuations = locationContinuations
            locationContinuations.removeAll()
            for continuation in continuations {
                continuation.resume(returning: location.coordinate)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            guard !locationContinuations.isEmpty else {
                return
            }
            locationTimeoutTask?.cancel()
            locationTimeoutTask = nil
            let continuations = locationContinuations
            locationContinuations.removeAll()
            for continuation in continuations {
                continuation.resume(throwing: error)
            }
        }
    }
}
