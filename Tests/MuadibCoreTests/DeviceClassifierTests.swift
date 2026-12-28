import Foundation
import MuadibCore
import Testing

@Suite("DeviceClassifier Tests")
struct DeviceClassifierTests {
    @Test("Ignores Apple built-in trackpad")
    func ignoresBuiltInTrackpad() {
        let trackpad = HIDDeviceInfo(
            entryID: 0x100028c74,
            product: "Apple Internal Keyboard / Trackpad",
            manufacturer: "Apple",
            transport: "FIFO",
            isBuiltIn: true,
            primaryUsagePage: 1,
            primaryUsage: 2,
            usagePairs: [
                HIDUsagePair(page: 1, usage: 2),
                HIDUsagePair(page: 13, usage: 5),
            ],
            ioClass: "AppleHIDTransportHIDDevice"
        )

        let classifier = DeviceClassifier()
        #expect(classifier.classify(trackpad) == .ignored(reason: "built-in device"))
    }

    @Test("Matches external USB mouse")
    func matchesUSBMouse() {
        let mouse = HIDDeviceInfo(
            entryID: 1,
            product: "USB Optical Mouse",
            manufacturer: "Logitech",
            transport: "USB",
            vendorID: 0x046d,
            productID: 0xc077,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2
        )

        let classifier = DeviceClassifier()
        #expect(classifier.classify(mouse) == .externalMouse)
    }

    @Test("Matches Bluetooth and BluetoothLowEnergy mice when transport is all")
    func matchesBluetoothMice() {
        let btMouse = HIDDeviceInfo(
            entryID: 2,
            product: "MX Master 3S",
            manufacturer: "Logitech",
            transport: "BluetoothLowEnergy",
            vendorID: 0x046d,
            productID: 0xb034,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2
        )
        let classicBTMouse = HIDDeviceInfo(
            entryID: 3,
            product: "Bluetooth Travel Mouse",
            transport: "Bluetooth",
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2
        )

        let allClassifier = DeviceClassifier(config: MuadibConfig(transport: .all))
        #expect(allClassifier.classify(btMouse) == .externalMouse)
        #expect(allClassifier.classify(classicBTMouse) == .externalMouse)

        let usbOnlyClassifier = DeviceClassifier(config: MuadibConfig(transport: .usbOnly))
        #expect(!usbOnlyClassifier.classify(btMouse).isExternalMouse)
        #expect(!usbOnlyClassifier.classify(classicBTMouse).isExternalMouse)
    }

    @Test("Matches composite USB receiver advertising mouse in DeviceUsagePairs")
    func matchesCompositeReceiver() {
        let receiver = HIDDeviceInfo(
            entryID: 4,
            product: "USB Receiver",
            manufacturer: "Logitech",
            transport: "USB",
            vendorID: 0x046d,
            productID: 0xc548,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 6,
            usagePairs: [
                HIDUsagePair(page: 1, usage: 6),
                HIDUsagePair(page: 1, usage: 2),
            ]
        )

        let classifier = DeviceClassifier()
        #expect(classifier.classify(receiver) == .externalMouse)
    }

    @Test("Ignores external Magic Trackpad by default, matches if includeExternalTrackpads is true")
    func externalTrackpadHandling() {
        let magicTrackpad = HIDDeviceInfo(
            entryID: 5,
            product: "Magic Trackpad",
            manufacturer: "Apple",
            transport: "Bluetooth",
            vendorID: 0x004c,
            productID: 0x0265,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2,
            usagePairs: [
                HIDUsagePair(page: 1, usage: 2),
                HIDUsagePair(page: 13, usage: 5),
            ]
        )

        let defaultClassifier = DeviceClassifier()
        #expect(defaultClassifier.classify(magicTrackpad) == .ignored(reason: "external trackpad"))

        let includeClassifier = DeviceClassifier(config: MuadibConfig(includeExternalTrackpads: true))
        #expect(includeClassifier.classify(magicTrackpad) == .externalMouse)
    }

    @Test("Ignores Karabiner and virtual HID pointing devices")
    func ignoresVirtualDevices() {
        let karabiner = HIDDeviceInfo(
            entryID: 6,
            product: "Karabiner DriverKit VirtualHIDPointing 1.7.0",
            manufacturer: "pqrs.org",
            transport: "USB",
            vendorID: 0x16c0,
            productID: 0x27da,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2,
            ioClass: "IOHIDUserDevice"
        )

        let virtualTransport = HIDDeviceInfo(
            entryID: 7,
            product: "Synthetic Pointer",
            transport: "Virtual",
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2
        )

        let classifier = DeviceClassifier()
        #expect(classifier.classify(karabiner) == .ignored(reason: "virtual HID device"))
        #expect(classifier.classify(virtualTransport) == .ignored(reason: "virtual HID device"))
    }

    @Test("Applies ignoredDevices rules by VID:PID and name substring")
    func ignoredDevicesRules() {
        let qmkKeyboard = HIDDeviceInfo(
            entryID: 8,
            product: "Keychron Q1 Pro",
            manufacturer: "Keychron",
            transport: "USB",
            vendorID: 0x3434,
            productID: 0x0610,
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 2
        )

        let byVidPid = DeviceClassifier(config: MuadibConfig(ignoredDevices: ["0x3434:0x0610"]))
        #expect(!byVidPid.classify(qmkKeyboard).isExternalMouse)

        let byName = DeviceClassifier(config: MuadibConfig(ignoredDevices: ["keychron"]))
        #expect(!byName.classify(qmkKeyboard).isExternalMouse)
    }

    @Test("Ignores non-mouse USB devices")
    func ignoresNonMouseDevices() {
        let keyboard = HIDDeviceInfo(
            entryID: 9,
            product: "External USB Keyboard",
            transport: "USB",
            isBuiltIn: false,
            primaryUsagePage: 1,
            primaryUsage: 6
        )

        let classifier = DeviceClassifier()
        #expect(classifier.classify(keyboard) == .ignored(reason: "not a HID mouse"))
    }
}
