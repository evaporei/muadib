import CoreGraphics
import Darwin
import Foundation

public enum ScrollControllerError: Error, LocalizedError, Sendable {
    case missingScrollSymbol
    case cgsFailed(Int32)
    case preferenceSyncFailed

    public var errorDescription: String? {
        switch self {
        case .missingScrollSymbol:
            return "Unable to load CGSSetSwipeScrollDirection / SLSSetSwipeScrollDirection symbols."
        case .cgsFailed(let code):
            return "WindowServer scroll direction update failed with CGError \(code)."
        case .preferenceSyncFailed:
            return "Failed to synchronize com.apple.swipescrolldirection preference."
        }
    }
}

public protocol ScrollControlling: Sendable {
    func currentNaturalScrolling() -> Bool
    func setNaturalScrolling(_ enabled: Bool) throws
}

public final class MacOSScrollController: ScrollControlling, @unchecked Sendable {
    private static let prefKey = "com.apple.swipescrolldirection"
    private static let didChangeNotification = Notification.Name("SwipeScrollDirectionDidChangeNotification")

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias SetSwipeScrollDirectionFn = @convention(c) (Int32, Bool) -> Int32

    private let lock = NSLock()
    private var loadedSymbols: (mainConnection: MainConnectionFn, setDirection: SetSwipeScrollDirectionFn)?

    public init() {}

    public func currentNaturalScrolling() -> Bool {
        if let value = CFPreferencesCopyValue(
            Self.prefKey as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) {
            if let boolVal = value as? Bool {
                return boolVal
            }
            if let numVal = value as? NSNumber {
                return numVal.boolValue
            }
        }
        // macOS defaults to Natural Scrolling enabled when the key is absent.
        return true
    }

    public func setNaturalScrolling(_ enabled: Bool) throws {
        CFPreferencesSetValue(
            Self.prefKey as CFString,
            enabled as CFBoolean,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )

        let synced = CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        guard synced else {
            throw ScrollControllerError.preferenceSyncFailed
        }

        let symbols = try resolveSymbols()
        let connectionID = symbols.mainConnection()
        let result = symbols.setDirection(connectionID, enabled)
        guard result == 0 else {
            throw ScrollControllerError.cgsFailed(result)
        }

        DistributedNotificationCenter.default().postNotificationName(
            Self.didChangeNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func resolveSymbols() throws -> (mainConnection: MainConnectionFn, setDirection: SetSwipeScrollDirectionFn) {
        lock.lock()
        defer { lock.unlock() }

        if let loadedSymbols {
            return loadedSymbols
        }

        let candidates: [(path: String, connSymbol: String, setSymbol: String)] = [
            (
                "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                "CGSMainConnectionID",
                "CGSSetSwipeScrollDirection"
            ),
            (
                "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                "SLSMainConnectionID",
                "SLSSetSwipeScrollDirection"
            ),
        ]

        for candidate in candidates {
            guard let handle = dlopen(candidate.path, RTLD_LAZY) else { continue }
            guard let connPtr = dlsym(handle, candidate.connSymbol),
                  let setPtr = dlsym(handle, candidate.setSymbol) else {
                continue
            }

            let mainConnection = unsafeBitCast(connPtr, to: MainConnectionFn.self)
            let setDirection = unsafeBitCast(setPtr, to: SetSwipeScrollDirectionFn.self)
            let pair = (mainConnection, setDirection)
            loadedSymbols = pair
            return pair
        }

        throw ScrollControllerError.missingScrollSymbol
    }
}
