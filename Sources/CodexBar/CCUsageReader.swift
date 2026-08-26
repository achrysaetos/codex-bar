import Darwin
import Foundation

struct TokenUsageTotals: Equatable, Sendable {
    let day: Int64
    let week: Int64
    let month: Int64

    static func rolling(
        tokensByDate: [String: Int64],
        on date: Date,
        calendar: Calendar = .current
    ) -> TokenUsageTotals? {
        var totals = [Int64](repeating: 0, count: 30)
        for offset in 0..<30 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else {
                return nil
            }
            let components = calendar.dateComponents([.year, .month, .day], from: day)
            guard
                let year = components.year,
                let month = components.month,
                let day = components.day
            else { return nil }
            let tokens = tokensByDate[String(format: "%04d-%02d-%02d", year, month, day)] ?? 0
            guard tokens >= 0 else { return nil }
            totals[offset] = tokens
        }

        func sum(_ values: ArraySlice<Int64>) -> Int64? {
            var total: Int64 = 0
            for value in values {
                let result = total.addingReportingOverflow(value)
                guard !result.overflow else { return nil }
                total = result.partialValue
            }
            return total
        }

        guard
            let week = sum(totals.prefix(7)),
            let month = sum(totals.prefix(30))
        else { return nil }
        return TokenUsageTotals(day: totals[0], week: week, month: month)
    }
}

struct CCUsageMeasurement: Equatable, Sendable {
    let totals: TokenUsageTotals
    let reportingDate: Date
}

struct TokenUsageSnapshot: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case local
        case account
    }

    let totals: TokenUsageTotals
    let source: Source
    let reportingDate: Date
    let updatedAt: Date

    static func preferred(
        local: TokenUsageSnapshot?,
        account: TokenUsageSnapshot?,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> TokenUsageSnapshot? {
        if let local, calendar.isDate(local.reportingDate, inSameDayAs: date) {
            return local
        }
        if let account, calendar.isDate(account.reportingDate, inSameDayAs: date) {
            return account
        }
        return nil
    }
}

struct CCUsageReport: Decodable {
    private struct DailyUsage: Decodable {
        let date: String
        let totalTokens: Int64
    }

    private let daily: [DailyUsage]

    static func totals(
        from data: Data,
        on date: Date,
        calendar: Calendar = .current
    ) throws -> TokenUsageTotals {
        guard let report = try? JSONDecoder().decode(CCUsageReport.self, from: data) else {
            throw CCUsageReader.Failure.invalidOutput
        }
        var tokensByDate: [String: Int64] = [:]
        for usage in report.daily {
            guard usage.totalTokens >= 0, tokensByDate[usage.date] == nil else {
                throw CCUsageReader.Failure.invalidOutput
            }
            tokensByDate[usage.date] = usage.totalTokens
        }
        guard let totals = TokenUsageTotals.rolling(
            tokensByDate: tokensByDate,
            on: date,
            calendar: calendar
        ) else { throw CCUsageReader.Failure.invalidOutput }
        return totals
    }
}

final class CCUsageReader: @unchecked Sendable {
    private static let maximumOutputBytes = 1_048_576

    enum Failure: Error, Equatable, CustomStringConvertible {
        case couldNotStart
        case exitFailure(status: Int32)
        case invalidOutput
        case timedOut
        case cancelled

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
            case .cancelled:
                "ccusage was cancelled"
            }
        }
    }

    private let executableURL: URL
    private let arguments: [String]?
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let timeout: TimeInterval
    private let shutdownGracePeriod: TimeInterval
    private let queue = DispatchQueue(label: "com.codexbar.ccusage", qos: .utility)
    private let stateLock = NSLock()
    private var isScheduled = false
    private var isCancelled = false
    private var process: Process?

    init(
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/env"),
        arguments: [String]? = nil,
        now: @escaping @Sendable () -> Date = Date.init,
        calendar: Calendar = .current,
        timeout: TimeInterval = 30,
        shutdownGracePeriod: TimeInterval = 1
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.now = now
        self.calendar = calendar
        self.timeout = timeout
        self.shutdownGracePeriod = shutdownGracePeriod
    }

    static func defaultArguments(on date: Date, calendar: Calendar = .current) -> [String] {
        let until = dateArgument(date, calendar: calendar)
        let since = calendar.date(byAdding: .day, value: -29, to: date)
            .map { dateArgument($0, calendar: calendar) } ?? until
        return [
            "bunx", "ccusage@20.0.20", "codex", "daily",
            "--since", since, "--until", until,
            "--json", "--offline", "--no-cost", "--timezone", calendar.timeZone.identifier,
        ]
    }

    func read(
        completion: @escaping @MainActor @Sendable (Result<CCUsageMeasurement, Failure>) -> Void
    ) {
        stateLock.lock()
        if isCancelled {
            stateLock.unlock()
            Task { @MainActor in completion(.failure(.cancelled)) }
            return
        }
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

    func cancelAndWait() {
        stateLock.lock()
        isCancelled = true
        let runningProcess = process
        stateLock.unlock()
        if let runningProcess {
            terminateProcessTree(runningProcess)
        }
        queue.sync {}
    }

    private func run() -> Result<CCUsageMeasurement, Failure> {
        guard !cancellationRequested else { return .failure(.cancelled) }

        let reportingDate = now()
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments ?? Self.defaultArguments(
            on: reportingDate,
            calendar: calendar
        )
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .failure(.couldNotStart)
        }

        stateLock.lock()
        self.process = process
        let shouldCancel = isCancelled
        stateLock.unlock()

        if shouldCancel {
            terminateProcessTree(process)
        }

        let timeoutState = TimeoutState()
        let timeoutWork = DispatchWorkItem { [weak self, weak process] in
            guard let self, let process, process.isRunning else { return }
            timeoutState.markTimedOut()
            terminateProcessTree(process)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeout,
            execute: timeoutWork
        )

        let output: Data?
        do {
            output = try readOutput(
                from: outputPipe.fileHandleForReading,
                process: process
            )
        } catch {
            terminateProcessTree(process)
            output = nil
        }
        process.waitUntilExit()
        timeoutWork.cancel()

        if cancellationRequested {
            return .failure(.cancelled)
        }
        if timeoutState.didTimeOut {
            return .failure(.timedOut)
        }
        guard let output else { return .failure(.invalidOutput) }
        guard process.terminationStatus == 0 else {
            return .failure(.exitFailure(status: process.terminationStatus))
        }
        do {
            return .success(CCUsageMeasurement(
                totals: try CCUsageReport.totals(
                    from: output,
                    on: reportingDate,
                    calendar: calendar
                ),
                reportingDate: reportingDate
            ))
        } catch {
            return .failure(.invalidOutput)
        }
    }

    private static func dateArgument(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d%02d%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private var cancellationRequested: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isCancelled
    }

    private func readOutput(from fileHandle: FileHandle, process: Process) throws -> Data? {
        var output = Data()
        while let chunk = try fileHandle.read(upToCount: 65_536), !chunk.isEmpty {
            guard output.count <= Self.maximumOutputBytes - chunk.count else {
                terminateProcessTree(process)
                return nil
            }
            output.append(chunk)
        }
        return output
    }

    private func terminateProcessTree(_ process: Process) {
        let rootPID = process.processIdentifier
        var descendants = descendantPIDs(of: rootPID)
        descendants.forEach { kill($0, SIGTERM) }
        if process.isRunning {
            kill(rootPID, SIGTERM)
        }

        let deadline = Date().addingTimeInterval(shutdownGracePeriod)
        while process.isRunning, Date() < deadline {
            descendants.formUnion(descendantPIDs(of: rootPID))
            Thread.sleep(forTimeInterval: 0.01)
        }

        if process.isRunning {
            descendants.formUnion(descendantPIDs(of: rootPID))
        }
        descendants.forEach { kill($0, SIGKILL) }
        if process.isRunning {
            kill(rootPID, SIGKILL)
        }
    }

    private func descendantPIDs(of rootPID: pid_t) -> Set<pid_t> {
        var result = Set<pid_t>()
        var pending = [rootPID]
        while let parentPID = pending.popLast() {
            for childPID in directChildPIDs(of: parentPID) where result.insert(childPID).inserted {
                pending.append(childPID)
            }
        }
        return result
    }

    private func directChildPIDs(of parentPID: pid_t) -> [pid_t] {
        var capacity = 16
        while capacity <= 1_024 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let childCount = pids.withUnsafeMutableBytes { buffer in
                proc_listchildpids(parentPID, buffer.baseAddress, Int32(buffer.count))
            }
            guard childCount > 0 else { return [] }
            let count = Int(childCount)
            if count < capacity {
                return Array(pids.prefix(count)).filter { $0 > 0 }
            }
            capacity *= 2
        }
        return []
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
