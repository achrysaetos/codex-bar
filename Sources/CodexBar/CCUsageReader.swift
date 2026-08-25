import Darwin
import Foundation

struct TokenUsageSnapshot: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case local
        case account
    }

    let tokens: Int64
    let source: Source

    static func preferred(localTokens: Int64?, accountTokens: Int64?) -> TokenUsageSnapshot? {
        switch (localTokens, accountTokens) {
        case let (.some(localTokens), .some(accountTokens)) where accountTokens > localTokens:
            TokenUsageSnapshot(tokens: accountTokens, source: .account)
        case let (.some(localTokens), _):
            TokenUsageSnapshot(tokens: localTokens, source: .local)
        case let (nil, .some(accountTokens)):
            TokenUsageSnapshot(tokens: accountTokens, source: .account)
        case (nil, nil):
            nil
        }
    }
}

struct CCUsageReport: Decodable {
    private struct Totals: Decodable {
        let totalTokens: Int64
    }

    private let totals: Totals

    static func tokens(from data: Data) throws -> Int64 {
        guard
            let report = try? JSONDecoder().decode(CCUsageReport.self, from: data),
            report.totals.totalTokens >= 0
        else { throw CCUsageReader.Failure.invalidOutput }
        return report.totals.totalTokens
    }
}

final class CCUsageReader: @unchecked Sendable {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case couldNotStart
        case exitFailure(status: Int32)
        case invalidOutput
        case timedOut

        var description: String {
            switch self {
            case .couldNotStart:
                "ccusage could not start"
            case let .exitFailure(status):
                "ccusage exited with status \(status)"
            case .invalidOutput:
                "ccusage returned invalid output"
            case .timedOut:
                "ccusage timed out"
            }
        }
    }

    private let executableURL: URL
    private let arguments: [String]
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "com.codexbar.ccusage", qos: .utility)
    private let stateLock = NSLock()
    private var isScheduled = false
    private var process: Process?

    init(
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/env"),
        arguments: [String]? = nil,
        timeout: TimeInterval = 30
    ) {
        self.executableURL = executableURL
        self.arguments = arguments ?? Self.defaultArguments(
            timeZoneIdentifier: TimeZone.current.identifier
        )
        self.timeout = timeout
    }

    static func defaultArguments(timeZoneIdentifier: String) -> [String] {
        [
            "bunx", "ccusage@20.0.20", "codex", "daily",
            "--last", "1", "--json", "--offline", "--no-cost",
            "--timezone", timeZoneIdentifier,
        ]
    }

    func read(
        completion: @escaping @MainActor @Sendable (Result<Int64, Failure>) -> Void
    ) {
        stateLock.lock()
        guard !isScheduled else {
            stateLock.unlock()
            return
        }
        isScheduled = true
        stateLock.unlock()

        queue.async { [self] in
            let result = run()
            stateLock.lock()
            isScheduled = false
            process = nil
            stateLock.unlock()
            Task { @MainActor in completion(result) }
        }
    }

    func cancel() {
        stateLock.lock()
        let runningProcess = process
        stateLock.unlock()
        terminate(runningProcess)
    }

    private func run() -> Result<Int64, Failure> {
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .failure(.couldNotStart)
        }

        stateLock.lock()
        self.process = process
        stateLock.unlock()

        let timeoutState = TimeoutState()
        let timeoutWork = DispatchWorkItem { [weak self, weak process] in
            guard let self, let process, process.isRunning else { return }
            timeoutState.markTimedOut()
            terminate(process)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeout,
            execute: timeoutWork
        )

        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutWork.cancel()

        if timeoutState.didTimeOut {
            return .failure(.timedOut)
        }
        guard process.terminationStatus == 0 else {
            return .failure(.exitFailure(status: process.terminationStatus))
        }
        do {
            return .success(try CCUsageReport.tokens(from: output))
        } catch {
            return .failure(.invalidOutput)
        }
    }

    private func terminate(_ process: Process?) {
        guard let process, process.isRunning else { return }
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }
}

private final class TimeoutState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func markTimedOut() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
