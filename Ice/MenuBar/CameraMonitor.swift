//
//  CameraMonitor.swift
//  Ice
//

import CoreMediaIO

/// The CoreMediaIO reads and listeners ``CameraMonitor`` uses, so tests can stand in for the
/// cameras.
struct CameraHardware {
    /// The video devices, or nil when the list can't be read.
    var devices: () -> [CMIOObjectID]?
    /// Whether a device runs in any process, or nil when that can't be read.
    var isRunning: (CMIOObjectID) -> Bool?
    /// Adds a listener for `selector` on an object; false when it couldn't.
    var addListener: (CMIOObjectID, Int, @escaping CMIOObjectPropertyListenerBlock) -> Bool
    var removeListener: (CMIOObjectID, Int, @escaping CMIOObjectPropertyListenerBlock) -> Void

    static let systemObject = CMIOObjectID(kCMIOObjectSystemObject)

    /// Reading these properties needs no camera permission, usage string or entitlement:
    /// macOS asks for camera access only when a process opens a capture stream.
    static let live = CameraHardware(
        devices: {
            var property = CameraHardware.address(kCMIOHardwarePropertyDevices)
            var size: UInt32 = 0
            guard CMIOObjectGetPropertyDataSize(systemObject, &property, 0, nil, &size) == kCMIOHardwareNoError else {
                return nil
            }
            guard size > 0 else {
                return []
            }
            var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
            var used: UInt32 = 0
            guard CMIOObjectGetPropertyData(systemObject, &property, 0, nil, size, &used, &devices) == kCMIOHardwareNoError else {
                return nil
            }
            return Array(devices.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
        },
        isRunning: { device in
            var property = CameraHardware.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var running: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            guard CMIOObjectGetPropertyData(device, &property, 0, nil, size, &used, &running) == kCMIOHardwareNoError else {
                return nil
            }
            return running != 0
        },
        addListener: { object, selector, listener in
            var property = CameraHardware.address(selector)
            return CMIOObjectAddPropertyListenerBlock(object, &property, .main, listener) == kCMIOHardwareNoError
        },
        removeListener: { object, selector, listener in
            var property = CameraHardware.address(selector)
            CMIOObjectRemovePropertyListenerBlock(object, &property, .main, listener)
        }
    )

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }
}

/// Reports whether any camera is in use, so hiding can pause while it is.
///
/// While an assessment-mode assertion is active, macOS 27 removes Control Center's camera
/// indicator from the menu bar, and no allowed system item or bundle brings it back. The
/// indicator can't be watched for directly (it is gone from MenuBarAgent's tree while hidden),
/// so this watches its cause instead: CoreMediaIO's "running somewhere" flag on each video
/// device. The indicator is a privacy signal, so the state is unknown, and counts as in use,
/// until every read and every listener has succeeded: a camera plugged in or turned on between
/// reads must never go unseen. Camera activity is never logged.
@MainActor
final class CameraMonitor {
    /// Whether a camera may be running in any process, as of the last check.
    private(set) var isCameraInUse = true

    /// Called on the main thread when ``isCameraInUse`` changes.
    var onChange: () -> Void = {}

    private let hardware: CameraHardware
    private var watchedDevices: [CMIOObjectID: CMIOObjectPropertyListenerBlock] = [:]
    private var devicesListener: CMIOObjectPropertyListenerBlock?
    /// After ``stop()``: listeners are gone, and a callback already queued does nothing.
    private var isStopped = false

    init(hardware: CameraHardware = .live) {
        self.hardware = hardware
    }

    /// Whether a camera may be in use, given the device list and each device's state; nil reads
    /// are unknown and count as in use.
    nonisolated static func isInUse(devices: [CMIOObjectID]?, isRunning: (CMIOObjectID) -> Bool?) -> Bool {
        guard let devices else {
            return true
        }
        return devices.contains { isRunning($0) ?? true }
    }

    /// Starts watching, from an unknown state (in use) until the first complete read. After
    /// ``stop()``, starts again (wake).
    func start() {
        isStopped = false
        update()
    }

    /// Removes every listener and goes back to unknown (in use), for sleep and quit. Callbacks
    /// already queued are ignored. Doesn't call ``onChange``: the controller is halted.
    func stop() {
        isStopped = true
        if let devicesListener {
            hardware.removeListener(CameraHardware.systemObject, kCMIOHardwarePropertyDevices, devicesListener)
        }
        devicesListener = nil
        for (device, listener) in watchedDevices {
            hardware.removeListener(device, kCMIODevicePropertyDeviceIsRunningSomewhere, listener)
        }
        watchedDevices = [:]
        isCameraInUse = true
    }

    /// Registers any listener still missing (one that failed before is tried again), then
    /// re-reads the devices and their state. Listeners call this; ``MenuBarController``'s
    /// periodic refresh calls it too, in case a notification was missed. Does nothing after
    /// ``stop()`` until ``start()``.
    func update() {
        guard !isStopped else {
            return
        }
        if devicesListener == nil {
            let listener = makeListener()
            if hardware.addListener(CameraHardware.systemObject, kCMIOHardwarePropertyDevices, listener) {
                devicesListener = listener
            }
        }
        let devices = hardware.devices()
        var isWatchingEveryDevice = false
        if let devices {
            for (device, listener) in watchedDevices where !devices.contains(device) {
                hardware.removeListener(device, kCMIODevicePropertyDeviceIsRunningSomewhere, listener)
                watchedDevices[device] = nil
            }
            for device in devices where watchedDevices[device] == nil {
                let listener = makeListener()
                if hardware.addListener(device, kCMIODevicePropertyDeviceIsRunningSomewhere, listener) {
                    watchedDevices[device] = listener
                }
            }
            isWatchingEveryDevice = devices.allSatisfy { watchedDevices[$0] != nil }
        }
        // Without every listener, a camera plugged in or a short session could go unseen until
        // the next refresh, so the state stays unknown.
        let isWatching = devicesListener != nil && isWatchingEveryDevice
        let inUse = !isWatching || Self.isInUse(devices: devices, isRunning: hardware.isRunning)
        guard inUse != isCameraInUse else {
            return
        }
        isCameraInUse = inUse
        onChange()
    }

    private func makeListener() -> CMIOObjectPropertyListenerBlock {
        { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }
}
