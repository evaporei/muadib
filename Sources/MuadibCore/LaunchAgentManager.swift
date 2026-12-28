import Foundation

public struct LaunchAgentPaths: Equatable, Sendable {
    public let binaryURL: URL
    public let plistURL: URL
    public let logURL: URL
    public let label: String

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        label: String = "com.muadib.agent"
    ) {
        self.label = label
        self.binaryURL = homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("muadib", isDirectory: false)
        self.plistURL = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist", isDirectory: false)
        self.logURL = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("muadib.log", isDirectory: false)
    }
}

public enum LaunchAgentError: Error, LocalizedError, Sendable {
    case binaryNotFound(String)
    case commandFailed(command: String, status: Int32, output: String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let path):
            return "Executable not found at \(path)."
        case .commandFailed(let command, let status, let output):
            return "Command '\(command)' failed with exit code \(status): \(output)"
        }
    }
}

public struct LaunchAgentStatus: Equatable, Sendable {
    public let plistInstalled: Bool
    public let binaryInstalled: Bool
    public let isLoaded: Bool
    public let pid: Int?

    public init(plistInstalled: Bool, binaryInstalled: Bool, isLoaded: Bool, pid: Int?) {
        self.plistInstalled = plistInstalled
        self.binaryInstalled = binaryInstalled
        self.isLoaded = isLoaded
        self.pid = pid
    }
}

public struct LaunchAgentManager: Sendable {
    public let paths: LaunchAgentPaths

    public init(paths: LaunchAgentPaths = LaunchAgentPaths()) {
        self.paths = paths
    }

    public func makePlistData(extraRunArguments: [String] = []) throws -> Data {
        var programArguments = [paths.binaryURL.path, "run"]
        programArguments.append(contentsOf: extraRunArguments)

        let dict: [String: Any] = [
            "Label": paths.label,
            "ProgramArguments": programArguments,
            "RunAtLoad": true,
            "KeepAlive": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Background",
            "StandardOutPath": paths.logURL.path,
            "StandardErrorPath": paths.logURL.path,
        ]

        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    public func install(from sourceBinaryURL: URL, extraRunArguments: [String] = []) throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: sourceBinaryURL.path) else {
            throw LaunchAgentError.binaryNotFound(sourceBinaryURL.path)
        }

        try fm.createDirectory(at: paths.binaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Unload existing instance if loaded before replacing binary/plist.
        let domainTarget = "gui/\(getuid())"
        let serviceTarget = "\(domainTarget)/\(paths.label)"
        _ = try? runLaunchctl(["bootout", serviceTarget])

        let resolvedSource = sourceBinaryURL.resolvingSymlinksInPath()
        let resolvedDest = paths.binaryURL.resolvingSymlinksInPath()
        if resolvedSource != resolvedDest {
            let tempURL = paths.binaryURL.appendingPathExtension("tmp.\(ProcessInfo.processInfo.processIdentifier)")
            if fm.fileExists(atPath: tempURL.path) {
                try fm.removeItem(at: tempURL)
            }
            try fm.copyItem(at: resolvedSource, to: tempURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempURL.path)
            if fm.fileExists(atPath: paths.binaryURL.path) {
                _ = try fm.replaceItemAt(paths.binaryURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: paths.binaryURL)
            }
        }

        let plistData = try makePlistData(extraRunArguments: extraRunArguments)
        try plistData.write(to: paths.plistURL, options: .atomic)

        try runLaunchctl(["bootstrap", domainTarget, paths.plistURL.path])
    }

    public func uninstall(removeBinary: Bool = false) throws {
        let fm = FileManager.default
        let serviceTarget = "gui/\(getuid())/\(paths.label)"
        _ = try? runLaunchctl(["bootout", serviceTarget])

        if fm.fileExists(atPath: paths.plistURL.path) {
            try fm.removeItem(at: paths.plistURL)
        }
        if removeBinary && fm.fileExists(atPath: paths.binaryURL.path) {
            try fm.removeItem(at: paths.binaryURL)
        }
    }

    public func status() -> LaunchAgentStatus {
        let fm = FileManager.default
        let plistInstalled = fm.fileExists(atPath: paths.plistURL.path)
        let binaryInstalled = fm.isExecutableFile(atPath: paths.binaryURL.path)
        let serviceTarget = "gui/\(getuid())/\(paths.label)"

        let result = runProcess(executable: "/bin/launchctl", arguments: ["print", serviceTarget])
        guard result.status == 0 else {
            return LaunchAgentStatus(
                plistInstalled: plistInstalled,
                binaryInstalled: binaryInstalled,
                isLoaded: false,
                pid: nil
            )
        }

        var pid: Int?
        for line in result.output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("pid = ") {
                pid = Int(trimmed.dropFirst("pid = ".count))
                break
            }
        }

        return LaunchAgentStatus(
            plistInstalled: plistInstalled,
            binaryInstalled: binaryInstalled,
            isLoaded: true,
            pid: pid
        )
    }

    @discardableResult
    private func runLaunchctl(_ arguments: [String]) throws -> String {
        let result = runProcess(executable: "/bin/launchctl", arguments: arguments)
        guard result.status == 0 else {
            throw LaunchAgentError.commandFailed(
                command: "launchctl " + arguments.joined(separator: " "),
                status: result.status,
                output: result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return result.output
    }

    private func runProcess(executable: String, arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (-1, error.localizedDescription)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }
}
