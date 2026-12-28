import Foundation

public struct HIDUsagePair: Equatable, Hashable, Codable, Sendable {
    public let page: Int
    public let usage: Int

    public init(page: Int, usage: Int) {
        self.page = page
        self.usage = usage
    }

    public static let genericDesktopMouse = HIDUsagePair(page: 0x01, usage: 0x02)
    public static let digitizerTouchPad = HIDUsagePair(page: 0x0D, usage: 0x05)
}

public struct HIDDeviceInfo: Equatable, Hashable, Codable, Sendable {
    public let entryID: UInt64
    public let product: String?
    public let manufacturer: String?
    public let transport: String?
    public let vendorID: Int?
    public let productID: Int?
    public let locationID: Int?
    public let isBuiltIn: Bool
    public let primaryUsagePage: Int?
    public let primaryUsage: Int?
    public let usagePairs: [HIDUsagePair]
    public let ioClass: String?

    public init(
        entryID: UInt64,
        product: String? = nil,
        manufacturer: String? = nil,
        transport: String? = nil,
        vendorID: Int? = nil,
        productID: Int? = nil,
        locationID: Int? = nil,
        isBuiltIn: Bool = false,
        primaryUsagePage: Int? = nil,
        primaryUsage: Int? = nil,
        usagePairs: [HIDUsagePair] = [],
        ioClass: String? = nil
    ) {
        self.entryID = entryID
        self.product = product
        self.manufacturer = manufacturer
        self.transport = transport
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.isBuiltIn = isBuiltIn
        self.primaryUsagePage = primaryUsagePage
        self.primaryUsage = primaryUsage
        self.usagePairs = usagePairs
        self.ioClass = ioClass
    }

    public var displayName: String {
        if let product, !product.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return product
        }
        if let manufacturer, !manufacturer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(manufacturer) HID Device"
        }
        return ioClass ?? "Unknown HID Device"
    }

    public var vendorProductHex: String? {
        guard let vendorID, let productID else { return nil }
        return String(format: "0x%04x:0x%04x", vendorID, productID)
    }

    public var hasMouseUsage: Bool {
        if primaryUsagePage == HIDUsagePair.genericDesktopMouse.page &&
            primaryUsage == HIDUsagePair.genericDesktopMouse.usage {
            return true
        }
        return usagePairs.contains(.genericDesktopMouse)
    }

    public var hasTouchPadUsage: Bool {
        if primaryUsagePage == HIDUsagePair.digitizerTouchPad.page &&
            primaryUsage == HIDUsagePair.digitizerTouchPad.usage {
            return true
        }
        return usagePairs.contains(.digitizerTouchPad)
    }
}

public enum TransportFilter: String, Codable, CaseIterable, Sendable {
    case all
    case usbOnly = "usb"
    case bluetoothOnly = "bluetooth"

    public var description: String {
        switch self {
        case .all:
            return "USB and Bluetooth"
        case .usbOnly:
            return "USB only"
        case .bluetoothOnly:
            return "Bluetooth only"
        }
    }
}

public enum DeviceClassification: Equatable, Sendable {
    case externalMouse
    case ignored(reason: String)

    public var isExternalMouse: Bool {
        if case .externalMouse = self { return true }
        return false
    }
}

public struct MuadibConfig: Equatable, Codable, Sendable {
    public var transport: TransportFilter
    public var includeExternalTrackpads: Bool
    public var ignoredDevices: [String]
    public var debounceMilliseconds: Int

    public init(
        transport: TransportFilter = .all,
        includeExternalTrackpads: Bool = false,
        ignoredDevices: [String] = [],
        debounceMilliseconds: Int = 150
    ) {
        self.transport = transport
        self.includeExternalTrackpads = includeExternalTrackpads
        self.ignoredDevices = ignoredDevices
        self.debounceMilliseconds = debounceMilliseconds
    }

    public static let `default` = MuadibConfig()

    private enum CodingKeys: String, CodingKey {
        case transport
        case includeExternalTrackpads
        case ignoredDevices
        case debounceMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.transport = try container.decodeIfPresent(TransportFilter.self, forKey: .transport) ?? .all
        self.includeExternalTrackpads = try container.decodeIfPresent(Bool.self, forKey: .includeExternalTrackpads) ?? false
        self.ignoredDevices = try container.decodeIfPresent([String].self, forKey: .ignoredDevices) ?? []
        self.debounceMilliseconds = max(0, try container.decodeIfPresent(Int.self, forKey: .debounceMilliseconds) ?? 150)
    }
}
