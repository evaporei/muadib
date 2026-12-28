import Darwin
import Foundation
import MachO
import MuadibCore

@main
struct MuadibCLI {
    static let version = "0.1.0"

    @MainActor
    static func main() {
        // Ensure logs flush promptly when stdout/stderr are redirected to a file by launchd.
        setlinebuf(stdout)
        setlinebuf(stderr)

        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            exit(0)
        }

        let rest = Array(args.dropFirst())

        do {
            switch subcommand {
            case "run":
                try handleRun(args: rest)
            case "status":
                try handleStatus()
            case "devices":
                try handleDevices(args: rest)
            case "set":
                try handleSet(args: rest)
            case "install":
                try handleInstall(args: rest)
            case "uninstall":
                try handleUninstall(args: rest)
            case "config":
                try handleConfig(args: rest)
            case "-h", "--help", "help":
                printUsage()
            case "-v", "--version", "version":
                print("muadib \(version)")
            default:
                fputs("Unknown command: \(subcommand)\n\n", stderr)
                printUsage()
                exit(2)
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    @MainActor
    private static func handleRun(args: [String]) throws {
        let store = ConfigStore()
        var transportOverride: TransportFilter?
        var includeTrackpadsOverride: Bool?
        var verbose = false

        for arg in args {
            switch arg {
            case "--usb-only":
                transportOverride = .usbOnly
            case "--bluetooth-only":
                transportOverride = .bluetoothOnly
            case "--all":
                transportOverride = .all
            case "--include-trackpads":
                includeTrackpadsOverride = true
            case "--verbose", "-v":
                verbose = true
            default:
                fputs("Unknown option for 'run': \(arg)\n", stderr)
                exit(2)
            }
        }

        let loadEffectiveConfig: () -> MuadibConfig = {
            var cfg = (try? store.load()) ?? .default
            if let transportOverride {
                cfg.transport = transportOverride
            }
            if let includeTrackpadsOverride {
                cfg.includeExternalTrackpads = includeTrackpadsOverride
            }
            return cfg
        }

        let daemon = IOKitHIDDaemon(
            config: loadEffectiveConfig(),
            configLoader: loadEffectiveConfig,
            scrollController: MacOSScrollController(),
            verbose: verbose,
            log: { message in
                let timestamp = ISO8601DateFormatter().string(from: Date())
                print("[\(timestamp)] \(message)")
            }
        )
        try daemon.run()
    }

    private static func handleStatus() throws {
        let store = ConfigStore()
        let config = try store.load()
        let classifier = DeviceClassifier(config: config)
        let scrollController = MacOSScrollController()
        let agentManager = LaunchAgentManager()

        let devices = IOKitHIDReader.enumerateHIDDevices()
        let externalMice = devices.filter { classifier.classify($0).isExternalMouse }
        let naturalScrolling = scrollController.currentNaturalScrolling()
        let agentStatus = agentManager.status()

        print("Muad'Dib \(version)")
        print("Natural Scrolling: \(naturalScrolling ? "ON (natural / trackpad)" : "OFF (standard / mouse)")")
        print("Transport Filter:  \(config.transport.description)")
        print("Config File:       \(store.configURL.path)\(FileManager.default.fileExists(atPath: store.configURL.path) ? "" : " (using defaults)")")
        print("External Mice:     \(externalMice.count)")
        for mouse in externalMice {
            let vidPid = mouse.vendorProductHex ?? "n/a"
            print("  - \(mouse.displayName) [transport=\(mouse.transport ?? "unknown"), id=\(vidPid)]")
        }

        let launchState: String
        if agentStatus.isLoaded {
            if let pid = agentStatus.pid {
                launchState = "running (pid \(pid))"
            } else {
                launchState = "loaded"
            }
        } else if agentStatus.plistInstalled {
            launchState = "installed (not running)"
        } else {
            launchState = "not installed"
        }
        print("LaunchAgent:       \(launchState)")
        if agentStatus.plistInstalled {
            print("  Plist:           \(agentManager.paths.plistURL.path)")
            print("  Binary:          \(agentManager.paths.binaryURL.path)")
            print("  Log:             \(agentManager.paths.logURL.path)")
        }
    }

    private static func handleDevices(args: [String]) throws {
        let showAll = args.contains("--all") || args.contains("-a")
        let store = ConfigStore()
        let config = try store.load()
        let classifier = DeviceClassifier(config: config)
        let devices = IOKitHIDReader.enumerateHIDDevices()

        let filtered = showAll ? devices : devices.filter { $0.hasMouseUsage || $0.hasTouchPadUsage }

        if filtered.isEmpty {
            print("No matching HID devices found.")
            return
        }

        for device in filtered {
            let classification = classifier.classify(device)
            let status: String
            switch classification {
            case .externalMouse:
                status = "EXTERNAL MOUSE (triggers Natural Scrolling OFF)"
            case .ignored(let reason):
                status = "ignored (\(reason))"
            }

            let transport = device.transport ?? "none"
            let vidPid = device.vendorProductHex ?? "n/a"
            let builtIn = device.isBuiltIn ? "yes" : "no"
            let entryHex = String(format: "0x%llx", device.entryID)
            print("- \(device.displayName)")
            print("    entryID=\(entryHex)  transport=\(transport)  vid:pid=\(vidPid)  builtIn=\(builtIn)  mouseUsage=\(device.hasMouseUsage)")
            print("    status: \(status)")
        }
    }

    private static func handleSet(args: [String]) throws {
        guard let mode = args.first?.lowercased() else {
            fputs("Usage: muadib set <natural|standard>\n", stderr)
            exit(2)
        }

        let enabled: Bool
        switch mode {
        case "natural", "on", "true", "1":
            enabled = true
        case "standard", "off", "false", "0":
            enabled = false
        default:
            fputs("Invalid mode '\(mode)'. Expected 'natural' or 'standard'.\n", stderr)
            exit(2)
        }

        let controller = MacOSScrollController()
        try controller.setNaturalScrolling(enabled)
        print("Natural Scrolling set to \(enabled ? "ON (natural)" : "OFF (standard)").")
    }

    private static func handleInstall(args: [String]) throws {
        var extraRunArgs: [String] = []
        var customBinaryPath: String?

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--usb-only", "--bluetooth-only", "--include-trackpads", "--verbose":
                extraRunArgs.append(arg)
            case "--binary":
                i += 1
                guard i < args.count else {
                    fputs("Missing path after --binary\n", stderr)
                    exit(2)
                }
                customBinaryPath = args[i]
            default:
                fputs("Unknown option for 'install': \(arg)\n", stderr)
                exit(2)
            }
            i += 1
        }

        let sourceURL: URL
        if let customBinaryPath {
            sourceURL = URL(fileURLWithPath: customBinaryPath)
        } else {
            sourceURL = try currentExecutableURL()
        }

        let manager = LaunchAgentManager()
        try manager.install(from: sourceURL, extraRunArguments: extraRunArgs)
        print("Installed Muad'Dib LaunchAgent:")
        print("  Binary: \(manager.paths.binaryURL.path)")
        print("  Plist:  \(manager.paths.plistURL.path)")
        print("  Log:    \(manager.paths.logURL.path)")
    }

    private static func handleUninstall(args: [String]) throws {
        let removeBinary = args.contains("--remove-binary")
        let manager = LaunchAgentManager()
        try manager.uninstall(removeBinary: removeBinary)
        print("Uninstalled Muad'Dib LaunchAgent (\(manager.paths.label)).")
        if removeBinary {
            print("Removed binary at \(manager.paths.binaryURL.path).")
        } else {
            print("Binary kept at \(manager.paths.binaryURL.path) (pass --remove-binary to delete it).")
        }
    }

    private static func handleConfig(args: [String]) throws {
        let store = ConfigStore()
        if args.first == "init" {
            let config = (try? store.load()) ?? .default
            try store.save(config)
            print("Wrote config to \(store.configURL.path)")
            return
        }

        let config = try store.load()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        print("Path: \(store.configURL.path)")
        if let json = String(data: data, encoding: .utf8) {
            print(json)
        }
    }

    private static func currentExecutableURL() throws -> URL {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: Int(size))
            if _NSGetExecutablePath(&buffer, &size) == 0 {
                let path = buffer.withUnsafeBufferPointer { ptr -> String in
                    guard let baseAddress = ptr.baseAddress else { return "" }
                    return String(cString: baseAddress)
                }
                if !path.isEmpty {
                    return URL(fileURLWithPath: path).resolvingSymlinksInPath()
                }
            }
        }
        if let url = Bundle.main.executableURL {
            return url.resolvingSymlinksInPath()
        }
        throw LaunchAgentError.binaryNotFound(CommandLine.arguments[0])
    }

    private static func printUsage() {
        print("""
        Muad'Dib \(version) — Automatic macOS Natural Scrolling switcher for external mice

        USAGE:
          muadib <command> [options]

        COMMANDS:
          run [--usb-only | --bluetooth-only] [--include-trackpads] [--verbose]
              Run the event-driven IOKit mouse monitor in the foreground.

          status
              Show current Natural Scrolling state, detected external mice, and LaunchAgent status.

          devices [--all]
              List HID pointing devices (or all IOHIDDevices with --all) and how Muad'Dib classifies them.

          set <natural|standard>
              Manually toggle macOS Natural Scrolling immediately.

          install [--usb-only | --bluetooth-only] [--include-trackpads] [--verbose]
              Install binary to ~/.local/bin/muadib and start the LaunchAgent (com.muadib.agent).

          uninstall [--remove-binary]
              Stop and remove the LaunchAgent (optionally removing ~/.local/bin/muadib).

          config [init]
              Show active configuration (or write defaults to ~/.config/muadib/config.json).
        """)
    }
}
