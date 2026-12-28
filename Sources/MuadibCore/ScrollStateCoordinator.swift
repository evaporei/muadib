import Foundation

public struct StateTransition: Equatable, Sendable {
    public let naturalScrollingEnabled: Bool
    public let connectedExternalMice: [HIDDeviceInfo]
    public let reason: String

    public init(naturalScrollingEnabled: Bool, connectedExternalMice: [HIDDeviceInfo], reason: String) {
        self.naturalScrollingEnabled = naturalScrollingEnabled
        self.connectedExternalMice = connectedExternalMice
        self.reason = reason
    }
}

public final class ScrollStateCoordinator {
    private var classifier: DeviceClassifier
    private let scrollController: any ScrollControlling
    private let logger: (String) -> Void
    private var connectedMiceByID: [UInt64: HIDDeviceInfo] = [:]

    public init(
        config: MuadibConfig = .default,
        scrollController: any ScrollControlling,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.classifier = DeviceClassifier(config: config)
        self.scrollController = scrollController
        self.logger = logger
    }

    public var connectedExternalMice: [HIDDeviceInfo] {
        connectedMiceByID.values.sorted {
            if $0.displayName != $1.displayName {
                return $0.displayName < $1.displayName
            }
            return $0.entryID < $1.entryID
        }
    }

    public var desiredNaturalScrolling: Bool {
        connectedMiceByID.isEmpty
    }

    public func updateConfig(_ config: MuadibConfig) {
        self.classifier = DeviceClassifier(config: config)
    }

    @discardableResult
    public func reconcile(devices: [HIDDeviceInfo], reason: String = "reconcile") throws -> StateTransition? {
        var rebuilt: [UInt64: HIDDeviceInfo] = [:]
        for device in devices {
            if classifier.classify(device).isExternalMouse {
                rebuilt[device.entryID] = device
            }
        }
        connectedMiceByID = rebuilt
        return try applyDesiredStateIfNeeded(reason: reason)
    }

    @discardableResult
    public func deviceMatched(_ device: HIDDeviceInfo) throws -> StateTransition? {
        switch classifier.classify(device) {
        case .externalMouse:
            let wasNew = connectedMiceByID[device.entryID] == nil
            connectedMiceByID[device.entryID] = device
            if wasNew {
                logger("External mouse connected: \(device.displayName) [transport=\(device.transport ?? "unknown"), id=\(String(format: "0x%llx", device.entryID))]")
            }
            return try applyDesiredStateIfNeeded(reason: "mouse connected: \(device.displayName)")
        case .ignored:
            return nil
        }
    }

    @discardableResult
    public func deviceTerminated(entryID: UInt64) throws -> StateTransition? {
        guard let removed = connectedMiceByID.removeValue(forKey: entryID) else {
            return nil
        }
        logger("External mouse disconnected: \(removed.displayName) [id=\(String(format: "0x%llx", entryID))]")
        return try applyDesiredStateIfNeeded(reason: "mouse disconnected: \(removed.displayName)")
    }

    private func applyDesiredStateIfNeeded(reason: String) throws -> StateTransition? {
        let desired = desiredNaturalScrolling
        let current = scrollController.currentNaturalScrolling()

        guard current != desired else {
            return nil
        }

        try scrollController.setNaturalScrolling(desired)
        let mode = desired ? "ENABLED (trackpad/natural)" : "DISABLED (external mouse/standard)"
        logger("Natural Scrolling -> \(mode) [reason: \(reason), external mice: \(connectedMiceByID.count)]")
        return StateTransition(
            naturalScrollingEnabled: desired,
            connectedExternalMice: connectedExternalMice,
            reason: reason
        )
    }
}
