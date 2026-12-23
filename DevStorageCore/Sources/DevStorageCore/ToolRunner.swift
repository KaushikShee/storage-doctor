import Foundation

public struct ToolResult: Sendable, Equatable {
    public var status: Int32
    public var output: Data
    public var errors: String
    public var timedOut: Bool
    public init(status: Int32, output: Data = Data(), errors: String = "", timedOut: Bool = false) {
        self.status = status; self.output = output; self.errors = errors; self.timedOut = timedOut
    }
    var succeeded: Bool { status == 0 && !timedOut }
}

public struct ToolCall: Sendable, Hashable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String] = [:]
    public var timeout: TimeInterval = 30
}

/// Runs one trusted tool by absolute path: no shell, a minimal environment,
/// a neutral working directory, a time limit and bounded output.
enum ToolRunner {
    private static let outputLimit = 8_000_000

    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 30) -> Data? {
        let result = execute(ToolCall(executable: executable, arguments: arguments, timeout: timeout))
        return result?.succeeded == true ? result?.output : nil
    }

    /// Nil when the tool could not be started at all.
    static func execute(_ call: ToolCall) -> ToolResult? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: call.executable)
        process.arguments = call.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
            .merging(call.environment) { $1 }
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let expired = Flag()
        let watchdog = DispatchWorkItem {
            guard process.isRunning else { return }
            expired.set()
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + call.timeout, execute: watchdog)
        // Both pipes are drained at once, so neither can fill up and stall the tool.
        let errorText = Box()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) { errorText.data = read(errors.fileHandleForReading) }
        let data = read(output.fileHandleForReading)
        group.wait()
        process.waitUntilExit()
        watchdog.cancel()
        return ToolResult(status: process.terminationStatus, output: data,
                          errors: String(decoding: errorText.data, as: UTF8.self), timedOut: expired.isSet)
    }

    private static func read(_ handle: FileHandle) -> Data {
        var result = Data()
        while let chunk = try? handle.read(upToCount: 65_536), !chunk.isEmpty {
            if result.count < outputLimit { result.append(chunk) }
        }
        return result
    }

    private final class Box: @unchecked Sendable { var data = Data() }
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }
}
