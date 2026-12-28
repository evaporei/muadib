import Foundation
import MuadibCore
import Testing

@Suite("Config and LaunchAgent Tests")
struct ConfigAndLaunchAgentTests {
    @Test("ConfigStore returns defaults when file does not exist and round-trips saved config")
    func configStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("muadib-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConfigStore(configURL: tempDir.appendingPathComponent("config.json"))
        #expect(try store.load() == .default)

        let custom = MuadibConfig(
            transport: .usbOnly,
            includeExternalTrackpads: true,
            ignoredDevices: ["0x3434:0x0610", "Keychron"],
            debounceMilliseconds: 250
        )
        try store.save(custom)
        #expect(try store.load() == custom)
    }

    @Test("Partial JSON config decodes missing keys with defaults")
    func partialConfigDecode() throws {
        let json = #"{"transport": "usb"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MuadibConfig.self, from: json)
        #expect(decoded.transport == .usbOnly)
        #expect(decoded.includeExternalTrackpads == false)
        #expect(decoded.ignoredDevices.isEmpty)
        #expect(decoded.debounceMilliseconds == 150)
    }

    @Test("LaunchAgentManager generates valid plist XML with expected keys")
    func launchAgentPlistGeneration() throws {
        let fakeHome = URL(fileURLWithPath: "/Users/testuser", isDirectory: true)
        let paths = LaunchAgentPaths(homeDirectory: fakeHome)
        let manager = LaunchAgentManager(paths: paths)

        let data = try manager.makePlistData(extraRunArguments: ["--usb-only"])
        let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]

        #expect(parsed?["Label"] as? String == "com.muadib.agent")
        #expect(parsed?["ProgramArguments"] as? [String] == ["/Users/testuser/.local/bin/muadib", "run", "--usb-only"])
        #expect(parsed?["RunAtLoad"] as? Bool == true)
        #expect(parsed?["KeepAlive"] as? Bool == true)
        #expect(parsed?["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(parsed?["ProcessType"] as? String == "Background")
        #expect(parsed?["StandardOutPath"] as? String == "/Users/testuser/Library/Logs/muadib.log")
        #expect(parsed?["StandardErrorPath"] as? String == "/Users/testuser/Library/Logs/muadib.log")
    }
}
