import Foundation

public struct DeviceClassifier: Sendable {
    public let config: MuadibConfig

    public init(config: MuadibConfig = .default) {
        self.config = config
    }

    public func classify(_ device: HIDDeviceInfo) -> DeviceClassification {
        if device.isBuiltIn {
            return .ignored(reason: "built-in device")
        }

        guard device.hasMouseUsage else {
            return .ignored(reason: "not a HID mouse")
        }

        if isVirtualDevice(device) {
            return .ignored(reason: "virtual HID device")
        }

        guard let normalizedTransport = normalizedTransportCategory(device.transport) else {
            let label = device.transport ?? "none"
            return .ignored(reason: "unsupported transport (\(label))")
        }

        switch (config.transport, normalizedTransport) {
        case (.all, .usb), (.all, .bluetooth):
            break
        case (.usbOnly, .usb):
            break
        case (.bluetoothOnly, .bluetooth):
            break
        case (.usbOnly, .bluetooth):
            return .ignored(reason: "Bluetooth filtered out (--usb-only)")
        case (.bluetoothOnly, .usb):
            return .ignored(reason: "USB filtered out (--bluetooth-only)")
        }

        if !config.includeExternalTrackpads && isTrackpad(device) {
            return .ignored(reason: "external trackpad")
        }

        if let matchedRule = matchingIgnoreRule(for: device) {
            return .ignored(reason: "ignored by rule '\(matchedRule)'")
        }

        return .externalMouse
    }

    private enum TransportCategory {
        case usb
        case bluetooth
    }

    private func normalizedTransportCategory(_ transport: String?) -> TransportCategory? {
        guard let raw = transport?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower == "usb" {
            return .usb
        }
        if lower == "bluetooth" || lower == "bluetoothlowenergy" || lower == "bluetooth le" || lower == "bluetoothle" {
            return .bluetooth
        }
        return nil
    }

    private func isVirtualDevice(_ device: HIDDeviceInfo) -> Bool {
        if let transport = device.transport?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if transport == "virtual" || transport == "fifo" {
                return true
            }
        }

        let virtualIndicators = ["karabiner", "virtualhid", "virtual pointing", "virtual mouse"]
        let fields = [device.ioClass, device.product, device.manufacturer].compactMap { $0?.lowercased() }
        for field in fields {
            if virtualIndicators.contains(where: { field.contains($0) }) {
                return true
            }
        }

        return false
    }

    private func isTrackpad(_ device: HIDDeviceInfo) -> Bool {
        if device.hasTouchPadUsage {
            return true
        }
        if let product = device.product?.lowercased(), product.contains("trackpad") {
            return true
        }
        return false
    }

    private func matchingIgnoreRule(for device: HIDDeviceInfo) -> String? {
        for rawRule in config.ignoredDevices {
            let rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isEmpty else { continue }

            if let (ruleVID, rulePID) = parseVendorProduct(rule) {
                if device.vendorID == ruleVID && device.productID == rulePID {
                    return rule
                }
                continue
            }

            let needle = rule.lowercased()
            if let product = device.product?.lowercased(), product.contains(needle) {
                return rule
            }
            if let manufacturer = device.manufacturer?.lowercased(), manufacturer.contains(needle) {
                return rule
            }
        }
        return nil
    }

    private func parseVendorProduct(_ rule: String) -> (Int, Int)? {
        let parts = rule.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        guard let vid = parseHexOrDecimal(String(parts[0])),
              let pid = parseHexOrDecimal(String(parts[1])) else {
            return nil
        }
        return (vid, pid)
    }

    private func parseHexOrDecimal(_ value: String) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("0x") {
            return Int(trimmed.dropFirst(2), radix: 16)
        }
        if let hex = Int(trimmed, radix: 16), trimmed.contains(where: { "abcdef".contains($0) }) {
            return hex
        }
        return Int(trimmed, radix: 10)
    }
}
