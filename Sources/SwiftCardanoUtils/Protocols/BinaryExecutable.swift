import Foundation
import Command
import SystemPackage
import Logging
import Path


public protocol BinaryExecutable: Sendable {
    static var binaryName: String { get }
    static var mininumSupportedVersion: String { get }
    
    var configuration: Config { get }
    var cardanoConfig: CardanoConfig { get }
    var logger: Logger { get }
    var commandRunner: any CommandRunning { get }
    
    func version() async throws -> String
}

extension BinaryExecutable {
    
    /// Get the path to the binary using `which ${binary}`
    /// - Returns: URL to the  binary or nil if not found
    /// - Note: This method relies on the system's PATH environment variable
    public static func getBinaryPath() throws -> FilePath {
        if let executablePath = try? Path.AbsolutePath(validating: Self.binaryName) {
            return FilePath(executablePath.pathString)
        }
        
        do {
            guard let path = try ExecutableLookup.path(of: Self.binaryName) else {
                throw SwiftCardanoUtilsError.binaryNotFound(Self.binaryName)
            }
            return FilePath(path)
        } catch {
            throw SwiftCardanoUtilsError.commandFailed([Self.binaryName], "Failed to run command: \(error.localizedDescription)")
        }
    }
    
    /// The absolute path of a configured binary, so that the file that is checked is the file
    /// that runs.
    ///
    /// A bare name such as `cardano-cli` is looked up in `PATH`. A relative path is taken from
    /// the current directory.
    static func resolveBinary(_ binary: FilePath) throws -> FilePath {
        if binary.isAbsolute { return binary }
        if binary.string.contains("/") {
            return FilePath(FileManager.default.currentDirectoryPath)
                .pushing(binary)
                .lexicallyNormalized()
        }
        guard let path = try ExecutableLookup.path(of: binary.string) else {
            throw SwiftCardanoUtilsError.binaryNotFound("\(Self.binaryName) binary not found in PATH: \(binary.string)")
        }
        return FilePath(path)
    }
    
    /// Create working directory if it doesn't exist
    public static func checkWorkingDirectory(workingDirectory: FilePath) throws -> Void {
        if !FileManager.default.fileExists(atPath: workingDirectory.string) {
            try FileManager.default.createDirectory(atPath: workingDirectory.string, withIntermediateDirectories: true)
        }
    }
    
    /// Check if the binary exists and is executable
    public static func checkBinary(binary: FilePath) throws -> Void {
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: binary.string, isDirectory: &isDirectory)
            || isDirectory.boolValue
        {
            throw SwiftCardanoUtilsError.binaryNotFound("\(Self.binaryName) binary file not found: \(binary.string)")
        }
        
        // Check if is executable
        if !FileManager.default.isExecutableFile(atPath: binary.string) {
            throw SwiftCardanoUtilsError.binaryNotFound("\(Self.binaryName) binary file is not executable: \(binary.string)")
        }
    }
    
    /// Check if the node version is compatible with minimum requirements
    public func checkVersion() async throws {        
        let currentVersion = try await version()
        logger.debug("\(Self.binaryName) version: \(currentVersion)")
        logger.debug("Minimum required version: \(Self.mininumSupportedVersion)")
        
        guard let current = ToolVersion(currentVersion),
              let minimum = ToolVersion(Self.mininumSupportedVersion) else {
            throw SwiftCardanoUtilsError.invalidOutput(
                "Could not read a \(Self.binaryName) version from: \(currentVersion)"
            )
        }
        if current < minimum {
            logger.warning("Unsupported \(Self.binaryName) version.")
            logger.warning("Current version: \(currentVersion)")
            logger.warning("Minimum supported version: \(Self.mininumSupportedVersion)")
            throw SwiftCardanoUtilsError.unsupportedVersion(currentVersion, Self.mininumSupportedVersion)
        }
    }
}

// MARK: - Tool Version

/// The numbers of a dotted version such as `10.8.0.0`.
struct ToolVersion: Comparable {
    private let numbers: [Int]

    /// Reads the version that `text` starts with, or returns `nil` when it starts with none.
    /// A suffix such as `-rc1` is not compared.
    init?(_ text: String) {
        guard let match = text.firstMatch(of: /^\s*(\d+(?:\.\d+)+)/) else { return nil }
        let numbers = match.1.split(separator: ".").map { Int($0) }
        guard !numbers.contains(nil) else { return nil }
        self.numbers = numbers.compactMap { $0 }
    }

    private func number(_ index: Int) -> Int { index < numbers.count ? numbers[index] : 0 }

    static func == (lhs: Self, rhs: Self) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count)
        where lhs.number(index) != rhs.number(index) {
            return lhs.number(index) < rhs.number(index)
        }
        return false
    }
}

// MARK: - Executable Lookup

enum ExecutableLookup {
    /// The path of the executable named `name` in `PATH`, or `nil` when there is none.
    static func path(of name: String) throws -> String? {
        let process = Process()
        #if os(Windows)
        process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\where.exe")
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        #endif
        process.arguments = [name]
        process.environment = Environment.all()

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.runWithSignals()

        // Read before waiting: a full pipe would block the child for ever.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let path = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return process.terminationStatus == 0 && !path.isEmpty ? path : nil
    }
}
