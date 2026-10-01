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

/// File count catches deletions; the newest modification time catches appends and new files.
struct LogFingerprint: Equatable, Sendable {
    let fileCount: Int
    let newestModification: Date

    init(of locations: [URL]) {
        var fileCount = 0
        var newest = Date.distantPast
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        func include(_ url: URL) {
            // A URL caches resource values until its run loop turns, and the ccusage queue has none.
            var url = url
            url.removeAllCachedResourceValues()
            guard
                let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isRegularFile == true
            else { return }
            fileCount += 1
            newest = max(newest, values.contentModificationDate ?? .distantPast)
        }
        for location in locations {
            include(location)
            let files = FileManager.default.enumerator(at: location, includingPropertiesForKeys: keys)
            while let url = files?.nextObject() as? URL {
                include(url)
            }
        }
        self.fileCount = fileCount
        self.newestModification = newest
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

    private let command: String
    private let logLocations: [URL]
    private let executableURL: URL
    private let arguments: [String]?
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let timeout: TimeInterval
    private let shutdownGracePeriod: TimeInterval
    // Concurrent `bunx` runs race on Bun's package install and fail, so every reader shares one serial queue.
    private static let queue = DispatchQueue(label: "com.codexbar.ccusage", qos: .utility)
    private let stateLock = NSLock()
    private var isCancelled = false
    // Only touched on `queue`.
    private var lastRun: (fingerprint: LogFingerprint, day: DateComponents, measurement: CCUsageMeasurement)?

    init(
        command: String = "codex",
        logLocations: [URL] = [],
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/env"),
        arguments: [String]? = nil,
        now: @escaping @Sendable () -> Date = Date.init,
        calendar: Calendar = .current,
        timeout: TimeInterval = 30,
        shutdownGracePeriod: TimeInterval = 1
    ) {
        self.command = command
        self.logLocations = logLocations
        self.executableURL = executableURL
        self.arguments = arguments
        self.now = now
        self.calendar = calendar
        self.timeout = timeout
        self.shutdownGracePeriod = shutdownGracePeriod
    }

    static func defaultArguments(
        command: String,
        on date: Date,
        calendar: Calendar = .current
    ) -> [String] {
        let until = dateArgument(date, calendar: calendar)
        let since = calendar.date(byAdding: .day, value: -29, to: date)
            .map { dateArgument($0, calendar: calendar) } ?? until
        return [
            "bunx", "ccusage@20.0.20", command, "daily",
            "--since", since, "--until", until,
            "--json", "--offline", "--no-cost", "--timezone", calendar.timeZone.identifier,
        ]
    }

    func read(
        completion: @escaping @MainActor @Sendable (Result<CCUsageMeasurement, Failure>) -> Void
    ) {
        Self.queue.async { [self] in
            let result = run()
            Task { @MainActor in completion(result) }
        }
    }

    func cancel() {
        stateLock.lock()
        isCancelled = true
        stateLock.unlock()
    }

    func cancelAndWait() {
        cancel()
        Self.queue.sync {}
    }

    private func run() -> Result<CCUsageMeasurement, Failure> {
        guard !cancellationRequested else { return .failure(.cancelled) }

        let reportingDate = now()
        let day = calendar.dateComponents([.year, .month, .day], from: reportingDate)
        let fingerprint = logLocations.isEmpty ? nil : LogFingerprint(of: logLocations)
        if let fingerprint, let lastRun, lastRun.fingerprint == fingerprint, lastRun.day == day {
            return .success(lastRun.measurement)
        }

        log("running ccusage \(command)")
        let invocationArguments = arguments ?? Self.defaultArguments(
            command: command,
            on: reportingDate,
            calendar: calendar
        )
        guard let invocation = spawn(arguments: invocationArguments) else {
            return .failure(.couldNotStart)
        }

        let execution = execute(invocation)
        switch execution {
        case .cancelled:
            return .failure(.cancelled)
        case .timedOut:
            return .failure(.timedOut)
        case .invalidOutput:
            return .failure(.invalidOutput)
        case let .completed(output, status):
            guard status == 0 else { return .failure(.exitFailure(status: status)) }
            do {
                let measurement = CCUsageMeasurement(
                    totals: try CCUsageReport.totals(
                        from: output,
                        on: reportingDate,
                        calendar: calendar
                    ),
                    reportingDate: reportingDate
                )
                if let fingerprint {
                    lastRun = (fingerprint, day, measurement)
                }
                return .success(measurement)
            } catch {
                return .failure(.invalidOutput)
            }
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

    private func spawn(arguments: [String]) -> SpawnedInvocation? {
        var descriptors = [Int32](repeating: -1, count: 2)
        guard pipe(&descriptors) == 0 else { return nil }
        let outputReadDescriptor = descriptors[0]
        let outputWriteDescriptor = descriptors[1]
        let nullDescriptor = open("/dev/null", O_RDWR | O_CLOEXEC)
        var didSpawn = false
        defer {
            close(outputWriteDescriptor)
            if nullDescriptor >= 0 { close(nullDescriptor) }
            if !didSpawn { close(outputReadDescriptor) }
        }
        guard
            nullDescriptor >= 0,
            setCloseOnExec(outputReadDescriptor),
            setCloseOnExec(outputWriteDescriptor)
        else { return nil }

        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }

        let actionsConfigured =
            posix_spawn_file_actions_adddup2(&fileActions, nullDescriptor, STDIN_FILENO) == 0
            && posix_spawn_file_actions_adddup2(
                &fileActions,
                outputWriteDescriptor,
                STDOUT_FILENO
            ) == 0
            && posix_spawn_file_actions_adddup2(&fileActions, nullDescriptor, STDERR_FILENO) == 0
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        sigaddset(&defaultSignals, SIGTERM)
        sigaddset(&defaultSignals, SIGINT)
        sigaddset(&defaultSignals, SIGHUP)
        sigaddset(&defaultSignals, SIGPIPE)
        sigaddset(&defaultSignals, SIGCHLD)
        var signalMask = sigset_t()
        sigemptyset(&signalMask)
        let spawnFlags = POSIX_SPAWN_SETPGROUP
            | POSIX_SPAWN_SETSIGDEF
            | POSIX_SPAWN_SETSIGMASK
            | POSIX_SPAWN_CLOEXEC_DEFAULT
        let attributesConfigured =
            posix_spawnattr_setflags(&attributes, Int16(spawnFlags)) == 0
            && posix_spawnattr_setpgroup(&attributes, 0) == 0
            && posix_spawnattr_setsigdefault(&attributes, &defaultSignals) == 0
            && posix_spawnattr_setsigmask(&attributes, &signalMask) == 0
        guard actionsConfigured, attributesConfigured else { return nil }

        let argumentStrings = [executableURL.lastPathComponent] + arguments
        let environmentStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        var processID: pid_t = 0
        let spawnStatus = executableURL.path.withCString { executablePath in
            withCStringArray(argumentStrings) { argumentPointers in
                withCStringArray(environmentStrings) { environmentPointers in
                    posix_spawn(
                        &processID,
                        executablePath,
                        &fileActions,
                        &attributes,
                        argumentPointers,
                        environmentPointers
                    )
                }
            }
        }
        guard spawnStatus == 0 else { return nil }
        didSpawn = true
        return SpawnedInvocation(processGroupID: processID, outputDescriptor: outputReadDescriptor)
    }

    private func setCloseOnExec(_ descriptor: Int32) -> Bool {
        let flags = fcntl(descriptor, F_GETFD)
        return flags >= 0 && fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC) == 0
    }

    private func execute(_ invocation: SpawnedInvocation) -> InvocationExecution {
        defer { close(invocation.outputDescriptor) }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var waitStatus: Int32 = 0
        var leaderExited = false
        var reachedEndOfOutput = false

        while !leaderExited || !reachedEndOfOutput {
            if cancellationRequested {
                terminateProcessGroup(
                    invocation.processGroupID,
                    waitStatus: &waitStatus
                )
                return .cancelled
            }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                terminateProcessGroup(
                    invocation.processGroupID,
                    waitStatus: &waitStatus
                )
                return .timedOut
            }

            if !leaderExited {
                guard let hasExited = leaderHasExited(invocation.processGroupID) else {
                    terminateProcessGroup(
                        invocation.processGroupID,
                        waitStatus: &waitStatus
                    )
                    return .invalidOutput
                }
                leaderExited = hasExited
            }

            guard !reachedEndOfOutput else {
                Thread.sleep(forTimeInterval: 0.01)
                continue
            }

            var descriptor = pollfd(
                fd: invocation.outputDescriptor,
                events: Int16(POLLIN | POLLHUP),
                revents: 0
            )
            let pollResult = poll(&descriptor, 1, 50)
            if pollResult == -1 {
                if errno == EINTR { continue }
                terminateProcessGroup(
                    invocation.processGroupID,
                    waitStatus: &waitStatus
                )
                return .invalidOutput
            }
            guard pollResult > 0 else { continue }

            let bytesRead = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(invocation.outputDescriptor, bytes.baseAddress, bytes.count)
            }
            if bytesRead == 0 {
                reachedEndOfOutput = true
            } else if bytesRead > 0 {
                let count = Int(bytesRead)
                guard output.count <= Self.maximumOutputBytes - count else {
                    terminateProcessGroup(
                        invocation.processGroupID,
                        waitStatus: &waitStatus
                    )
                    return .invalidOutput
                }
                output.append(contentsOf: buffer.prefix(count))
            } else if errno != EINTR {
                terminateProcessGroup(
                    invocation.processGroupID,
                    waitStatus: &waitStatus
                )
                return .invalidOutput
            }
        }

        guard terminateProcessGroup(invocation.processGroupID, waitStatus: &waitStatus) else {
            return .invalidOutput
        }
        return .completed(output, exitStatus(from: waitStatus))
    }

    /// Stops any descendants still in the group, then reaps the leader. Safe after a clean exit.
    @discardableResult
    private func terminateProcessGroup(
        _ processGroupID: pid_t,
        waitStatus: inout Int32
    ) -> Bool {
        kill(-processGroupID, SIGTERM)
        let deadline = ProcessInfo.processInfo.systemUptime + shutdownGracePeriod
        var groupHasExited = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            groupHasExited = leaderHasExited(processGroupID) == true
                && !processGroupHasMembersOtherThanLeader(processGroupID)
            if groupHasExited { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        if !groupHasExited {
            kill(-processGroupID, SIGKILL)
        }
        return reapLeader(processGroupID, waitStatus: &waitStatus)
    }

    private func leaderHasExited(_ processID: pid_t) -> Bool? {
        var information = siginfo_t()
        var result: Int32
        repeat {
            result = waitid(
                P_PID,
                UInt32(processID),
                &information,
                WEXITED | WNOHANG | WNOWAIT
            )
        } while result == -1 && errno == EINTR
        guard result == 0 else { return nil }
        return information.si_pid == processID
    }

    private func processGroupHasMembersOtherThanLeader(_ processGroupID: pid_t) -> Bool {
        var capacity = 16
        while capacity <= 1_024 {
            var processIDs = [pid_t](repeating: 0, count: capacity)
            let count = processIDs.withUnsafeMutableBytes { buffer in
                proc_listpgrppids(processGroupID, buffer.baseAddress, Int32(buffer.count))
            }
            guard count >= 0 else { return true }
            if count < capacity {
                return processIDs.prefix(Int(count)).contains {
                    $0 > 0 && $0 != processGroupID
                }
            }
            capacity *= 2
        }
        return true
    }

    private func reapLeader(
        _ processID: pid_t,
        waitStatus: inout Int32
    ) -> Bool {
        var result: pid_t
        repeat {
            result = waitpid(processID, &waitStatus, 0)
        } while result == -1 && errno == EINTR
        return result == processID
    }

    private func exitStatus(from waitStatus: Int32) -> Int32 {
        let terminationSignal = waitStatus & 0x7f
        guard terminationSignal == 0 else { return 128 + terminationSignal }
        return (waitStatus >> 8) & 0xff
    }

    private func withCStringArray<Result>(
        _ strings: [String],
        body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Result
    ) -> Result {
        let duplicatedStrings = strings.map { strdup($0)! }
        defer { duplicatedStrings.forEach { free($0) } }
        var pointers = duplicatedStrings.map(Optional.some)
        pointers.append(nil)
        return pointers.withUnsafeMutableBufferPointer { buffer in
            body(buffer.baseAddress!)
        }
    }
}

private struct SpawnedInvocation: Sendable {
    let processGroupID: pid_t
    let outputDescriptor: Int32
}

private enum InvocationExecution {
    case completed(Data, Int32)
    case timedOut
    case cancelled
    case invalidOutput
}
