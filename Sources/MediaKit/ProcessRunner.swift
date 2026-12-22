import Foundation

/// Splits a byte stream into lines on "\n" or "\r" (progress bars use "\r").
private final class LineSplitter {
    private var pending = Data()

    func feed(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let index = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let chunk = pending[pending.startIndex..<index]
            pending.removeSubrange(pending.startIndex...index)
            if let line = String(data: chunk, encoding: .utf8), !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    func flush() -> [String] {
        defer { pending.removeAll() }
        guard let line = String(data: pending, encoding: .utf8), !line.isEmpty else { return [] }
        return [line]
    }
}

/// Runs one external tool (yt-dlp, ffmpeg…), streams its output line by line
/// and keeps the last lines so a failure can be explained to the user.
final class ProcessRunner: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var lastLines: [String] = []
    private var cancelled = false

    var wasCancelled: Bool { lock.withLock { cancelled } }

    var tail: [String] { lock.withLock { lastLines } }

    func cancel() {
        lock.withLock { cancelled = true }
        if process.isRunning { process.terminate() }
    }

    /// Returns the exit status. `onLine` is called from a background queue.
    func run(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String]? = nil,
        onLine: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> Int32 {
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice

        let group = DispatchGroup()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        try process.run()

        for pipe in [output, errors] {
            group.enter()
            let splitter = LineSplitter()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    for line in splitter.flush() { self?.record(line, onLine) }
                    group.leave()
                    return
                }
                for line in splitter.feed(data) { self?.record(line, onLine) }
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { continuation.resume() }
        }
        return process.terminationStatus
    }

    private func record(_ line: String, _ onLine: @Sendable (String) -> Void) {
        lock.withLock {
            lastLines.append(line)
            if lastLines.count > 40 { lastLines.removeFirst() }
        }
        onLine(line)
    }

    /// The most useful line to show when a tool fails.
    var errorSummary: String {
        let lines = tail
        if let error = lines.last(where: { $0.localizedCaseInsensitiveContains("error") }) {
            return error.replacingOccurrences(of: "ERROR: ", with: "")
        }
        return lines.last ?? ""
    }
}
