import AppKit
import Foundation
import IOKit
import IOKit.hid

public enum IOKitHIDReader {
    public static func enumerateHIDDevices() -> [HIDDeviceInfo] {
        guard let matching = IOServiceMatching("IOHIDDevice") else {
            return []
        }

        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var devices: [HIDDeviceInfo] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let info = readDeviceInfo(service: service) {
                devices.append(info)
            }
        }
        return devices
    }

    public static func readDeviceInfo(service: io_service_t) -> HIDDeviceInfo? {
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS else {
            return nil
        }

        var classNameBuffer = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
        let ioClass: String? = classNameBuffer.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress,
                  IOObjectGetClass(service, baseAddress) == KERN_SUCCESS else {
                return nil
            }
            return String(cString: baseAddress)
        }

        var propertiesRef: Unmanaged<CFMutableDictionary>?
        let propResult = IORegistryEntryCreateCFProperties(service, &propertiesRef, kCFAllocatorDefault, 0)
        let properties: [String: Any]
        if propResult == KERN_SUCCESS, let dict = propertiesRef?.takeRetainedValue() as? [String: Any] {
            properties = dict
        } else {
            properties = [:]
        }

        let product = properties[kIOHIDProductKey] as? String
        let manufacturer = properties[kIOHIDManufacturerKey] as? String
        let transport = properties[kIOHIDTransportKey] as? String
        let vendorID = (properties[kIOHIDVendorIDKey] as? NSNumber)?.intValue
        let productID = (properties[kIOHIDProductIDKey] as? NSNumber)?.intValue
        let locationID = (properties[kIOHIDLocationIDKey] as? NSNumber)?.intValue
        let isBuiltIn = (properties[kIOHIDBuiltInKey] as? NSNumber)?.boolValue ?? false
        let primaryUsagePage = (properties[kIOHIDPrimaryUsagePageKey] as? NSNumber)?.intValue
        let primaryUsage = (properties[kIOHIDPrimaryUsageKey] as? NSNumber)?.intValue

        var usagePairs: [HIDUsagePair] = []
        if let rawPairs = properties[kIOHIDDeviceUsagePairsKey] as? [[String: Any]] {
            for pair in rawPairs {
                if let page = (pair[kIOHIDDeviceUsagePageKey] as? NSNumber)?.intValue,
                   let usage = (pair[kIOHIDDeviceUsageKey] as? NSNumber)?.intValue {
                    usagePairs.append(HIDUsagePair(page: page, usage: usage))
                }
            }
        }

        return HIDDeviceInfo(
            entryID: entryID,
            product: product,
            manufacturer: manufacturer,
            transport: transport,
            vendorID: vendorID,
            productID: productID,
            locationID: locationID,
            isBuiltIn: isBuiltIn,
            primaryUsagePage: primaryUsagePage,
            primaryUsage: primaryUsage,
            usagePairs: usagePairs,
            ioClass: ioClass
        )
    }
}

public enum DaemonError: Error, LocalizedError, Sendable {
    case notificationPortCreationFailed
    case matchingNotificationRegistrationFailed(kern_return_t)

    public var errorDescription: String? {
        switch self {
        case .notificationPortCreationFailed:
            return "Failed to create IOKit IONotificationPort."
        case .matchingNotificationRegistrationFailed(let kr):
            return "Failed to register IOKit matching notification (kern_return_t=\(kr))."
        }
    }
}

@MainActor
public final class IOKitHIDDaemon {
    private var config: MuadibConfig
    private let configLoader: () -> MuadibConfig
    private let coordinator: ScrollStateCoordinator
    private let verbose: Bool
    private let log: (String) -> Void

    private var notificationPort: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = 0
    private var terminatedIterator: io_iterator_t = 0
    private var wakeObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var pendingReconcileWorkItem: DispatchWorkItem?
    private var shouldStop = false

    public init(
        config: MuadibConfig,
        configLoader: @escaping () -> MuadibConfig,
        scrollController: any ScrollControlling = MacOSScrollController(),
        verbose: Bool = false,
        log: @escaping (String) -> Void
    ) {
        self.config = config
        self.configLoader = configLoader
        self.verbose = verbose
        self.log = log
        self.coordinator = ScrollStateCoordinator(
            config: config,
            scrollController: scrollController,
            logger: log
        )
    }

    public func run() throws {
        log("Muad'Dib daemon starting (transport=\(config.transport.description), debounce=\(config.debounceMilliseconds)ms)")

        try registerIOKitNotifications()
        registerWakeNotification()
        registerSignalHandlers()

        performReconcile(reason: "startup")

        while !shouldStop {
            RunLoop.main.run(mode: .default, before: .distantFuture)
        }

        cleanup()
        log("Muad'Dib daemon stopped.")
    }

    private func registerIOKitNotifications() throws {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            throw DaemonError.notificationPortCreationFailed
        }
        self.notificationPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let refCon = Unmanaged.passUnretained(self).toOpaque()

        guard let matchDict = IOServiceMatching("IOHIDDevice") else {
            throw DaemonError.matchingNotificationRegistrationFailed(KERN_FAILURE)
        }
        let matchKR = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            matchDict,
            { refCon, iterator in
                guard let refCon else { return }
                let daemon = Unmanaged<IOKitHIDDaemon>.fromOpaque(refCon).takeUnretainedValue()
                MainActor.assumeIsolated {
                    daemon.handleMatchedIterator(iterator, isInitialDrain: false)
                }
            },
            refCon,
            &matchedIterator
        )
        guard matchKR == KERN_SUCCESS else {
            throw DaemonError.matchingNotificationRegistrationFailed(matchKR)
        }
        handleMatchedIterator(matchedIterator, isInitialDrain: true)

        guard let termDict = IOServiceMatching("IOHIDDevice") else {
            throw DaemonError.matchingNotificationRegistrationFailed(KERN_FAILURE)
        }
        let termKR = IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            termDict,
            { refCon, iterator in
                guard let refCon else { return }
                let daemon = Unmanaged<IOKitHIDDaemon>.fromOpaque(refCon).takeUnretainedValue()
                MainActor.assumeIsolated {
                    daemon.handleTerminatedIterator(iterator, isInitialDrain: false)
                }
            },
            refCon,
            &terminatedIterator
        )
        guard termKR == KERN_SUCCESS else {
            throw DaemonError.matchingNotificationRegistrationFailed(termKR)
        }
        handleTerminatedIterator(terminatedIterator, isInitialDrain: true)
    }

    private func handleMatchedIterator(_ iterator: io_iterator_t, isInitialDrain: Bool) {
        var sawEvent = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard !isInitialDrain else { continue }
            sawEvent = true
            if verbose, let info = IOKitHIDReader.readDeviceInfo(service: service) {
                log("HID matched: \(info.displayName) [transport=\(info.transport ?? "none"), builtIn=\(info.isBuiltIn), mouseUsage=\(info.hasMouseUsage)]")
            }
        }
        if sawEvent {
            scheduleDebouncedReconcile(reason: "HID device connected")
        }
    }

    private func handleTerminatedIterator(_ iterator: io_iterator_t, isInitialDrain: Bool) {
        var sawEvent = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard !isInitialDrain else { continue }
            sawEvent = true
            if verbose {
                var entryID: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(service, &entryID)
                log("HID terminated: id=\(String(format: "0x%llx", entryID))")
            }
        }
        if sawEvent {
            scheduleDebouncedReconcile(reason: "HID device disconnected")
        }
    }

    private func scheduleDebouncedReconcile(reason: String) {
        pendingReconcileWorkItem?.cancel()
        let delay = Double(config.debounceMilliseconds) / 1000.0
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.performReconcile(reason: reason)
            }
        }
        pendingReconcileWorkItem = workItem
        if delay <= 0 {
            DispatchQueue.main.async(execute: workItem)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    private func performReconcile(reason: String) {
        let devices = IOKitHIDReader.enumerateHIDDevices()
        let previousMice = Set(coordinator.connectedExternalMice.map(\.entryID))
        do {
            let transition = try coordinator.reconcile(devices: devices, reason: reason)
            let currentMice = coordinator.connectedExternalMice
            let currentIDs = Set(currentMice.map(\.entryID))
            if verbose || previousMice != currentIDs || transition != nil {
                let names = currentMice.isEmpty ? "none" : currentMice.map(\.displayName).joined(separator: ", ")
                let desired = coordinator.desiredNaturalScrolling ? "ON" : "OFF"
                log("Reconciled (\(reason)): external mice=\(currentMice.count) [\(names)], natural scrolling=\(desired)")
            }
        } catch {
            log("ERROR updating scroll direction during \(reason): \(error.localizedDescription)")
        }
    }

    private func registerWakeNotification() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.scheduleDebouncedReconcile(reason: "system wake")
            }
        }
    }

    private func registerSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        signal(SIGHUP, SIG_IGN)

        for sig in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.requestStop()
                }
            }
            source.resume()
            signalSources.append(source)
        }

        let hupSource = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .main)
        hupSource.setEventHandler { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.config = self.configLoader()
                self.coordinator.updateConfig(self.config)
                self.log("Reloaded configuration (transport=\(self.config.transport.description))")
                self.performReconcile(reason: "SIGHUP reload")
            }
        }
        hupSource.resume()
        signalSources.append(hupSource)
    }

    private func requestStop() {
        shouldStop = true
        CFRunLoopStop(CFRunLoopGetMain())
    }

    private func cleanup() {
        pendingReconcileWorkItem?.cancel()
        pendingReconcileWorkItem = nil

        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }

        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()

        if matchedIterator != 0 {
            IOObjectRelease(matchedIterator)
            matchedIterator = 0
        }
        if terminatedIterator != 0 {
            IOObjectRelease(terminatedIterator)
            terminatedIterator = 0
        }
        if let notificationPort {
            IONotificationPortDestroy(notificationPort)
            self.notificationPort = nil
        }
    }
}
