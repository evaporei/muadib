import Foundation
import MuadibCore
import Testing

final class MockScrollController: ScrollControlling, @unchecked Sendable {
    var naturalScrolling: Bool
    var setCalls: [Bool] = []

    init(initialNaturalScrolling: Bool) {
        self.naturalScrolling = initialNaturalScrolling
    }

    func currentNaturalScrolling() -> Bool {
        naturalScrolling
    }

    func setNaturalScrolling(_ enabled: Bool) throws {
        setCalls.append(enabled)
        naturalScrolling = enabled
    }
}

@Suite("ScrollStateCoordinator Tests")
struct ScrollStateCoordinatorTests {
    private let usbMouse1 = HIDDeviceInfo(
        entryID: 101,
        product: "Logitech G Pro",
        transport: "USB",
        isBuiltIn: false,
        primaryUsagePage: 1,
        primaryUsage: 2
    )

    private let btMouse2 = HIDDeviceInfo(
        entryID: 102,
        product: "MX Anywhere 3",
        transport: "BluetoothLowEnergy",
        isBuiltIn: false,
        primaryUsagePage: 1,
        primaryUsage: 2
    )

    private let builtInTrackpad = HIDDeviceInfo(
        entryID: 100,
        product: "Apple Internal Keyboard / Trackpad",
        transport: "FIFO",
        isBuiltIn: true,
        primaryUsagePage: 1,
        primaryUsage: 2
    )

    @Test("Initial reconcile with no external mice enables Natural Scrolling if currently off")
    func reconcileNoMiceEnablesNatural() throws {
        let controller = MockScrollController(initialNaturalScrolling: false)
        let coordinator = ScrollStateCoordinator(scrollController: controller)

        let transition = try coordinator.reconcile(devices: [builtInTrackpad], reason: "startup")
        #expect(transition?.naturalScrollingEnabled == true)
        #expect(controller.naturalScrolling == true)
        #expect(controller.setCalls == [true])
    }

    @Test("Initial reconcile with external mouse disables Natural Scrolling")
    func reconcileWithMouseDisablesNatural() throws {
        let controller = MockScrollController(initialNaturalScrolling: true)
        let coordinator = ScrollStateCoordinator(scrollController: controller)

        let transition = try coordinator.reconcile(devices: [builtInTrackpad, usbMouse1], reason: "startup")
        #expect(transition?.naturalScrollingEnabled == false)
        #expect(controller.naturalScrolling == false)
        #expect(controller.setCalls == [false])
    }

    @Test("Multi-mouse connect and disconnect lifecycle avoids redundant toggles")
    func multiMouseLifecycle() throws {
        let controller = MockScrollController(initialNaturalScrolling: true)
        let coordinator = ScrollStateCoordinator(scrollController: controller)

        // Start with only built-in trackpad (already natural = true -> no write)
        #expect(try coordinator.reconcile(devices: [builtInTrackpad]) == nil)
        #expect(controller.setCalls.isEmpty)

        // First external mouse connects -> natural OFF
        let t1 = try coordinator.deviceMatched(usbMouse1)
        #expect(t1?.naturalScrollingEnabled == false)
        #expect(controller.setCalls == [false])

        // Second external mouse connects -> stays OFF, no redundant write
        let t2 = try coordinator.deviceMatched(btMouse2)
        #expect(t2 == nil)
        #expect(controller.setCalls == [false])

        // First mouse disconnects -> second still present -> stays OFF
        let t3 = try coordinator.deviceTerminated(entryID: usbMouse1.entryID)
        #expect(t3 == nil)
        #expect(controller.naturalScrolling == false)
        #expect(controller.setCalls == [false])

        // Unknown entryID disconnects -> no-op
        #expect(try coordinator.deviceTerminated(entryID: 9999) == nil)

        // Last mouse disconnects -> natural ON
        let t4 = try coordinator.deviceTerminated(entryID: btMouse2.entryID)
        #expect(t4?.naturalScrollingEnabled == true)
        #expect(controller.naturalScrolling == true)
        #expect(controller.setCalls == [false, true])
    }

    @Test("Wake reconciliation recovers when mouse was unplugged during sleep")
    func wakeReconcileRecoversState() throws {
        let controller = MockScrollController(initialNaturalScrolling: true)
        let coordinator = ScrollStateCoordinator(scrollController: controller)

        _ = try coordinator.reconcile(devices: [builtInTrackpad, usbMouse1], reason: "startup")
        #expect(controller.naturalScrolling == false)

        // Simulate wake after mouse was unplugged while sleeping
        let transition = try coordinator.reconcile(devices: [builtInTrackpad], reason: "wake")
        #expect(transition?.naturalScrollingEnabled == true)
        #expect(controller.naturalScrolling == true)
        #expect(coordinator.connectedExternalMice.isEmpty)
    }
}
