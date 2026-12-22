import CoreWLAN
import Foundation
import IOKit.ps

@MainActor
protocol PowerMonitoring: AnyObject {
    func read() -> PowerState
}

@MainActor
final class PowerMonitor: PowerMonitoring {
    private let wifi = CWWiFiClient.shared()

    func read() -> PowerState {
        var batteryLevel: Int?
        var providing: String?

        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            if let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() {
                providing = type as String
            }
            let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] ?? []
            for source in sources {
                guard
                    let description = IOPSGetPowerSourceDescription(snapshot, source)?
                        .takeUnretainedValue() as? [String: Any],
                    description[kIOPSTypeKey as String] as? String == (kIOPSInternalBatteryType as String)
                else {
                    continue
                }
                let current = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
                let maximum = description[kIOPSMaxCapacityKey as String] as? Int ?? 100
                if maximum > 0 {
                    batteryLevel = Int((Double(current) / Double(maximum) * 100).rounded())
                }
            }
        }

        let isConnected: Bool
        if let providing {
            isConnected = providing == (kIOPSACPowerValue as String)
        } else {
            isConnected = batteryLevel == nil
        }

        return PowerState(
            batteryLevel: batteryLevel,
            isConnected: isConnected,
            wifiSSID: wifi.interface()?.ssid()
        )
    }

    nonisolated static func scanWiFiNetworks() -> [String] {
        let client = CWWiFiClient()
        guard let interface = client.interface(), interface.powerOn() else {
            return []
        }
        let networks = (try? interface.scanForNetworks(withSSID: nil)) ?? []
        return Set(networks.compactMap { $0.ssid }).sorted()
    }
}
