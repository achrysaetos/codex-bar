import Darwin
import Foundation
import Testing
@testable import CodexBar

// Every reader shares one serial queue, so parallel tests would count each other's runs in their timings.
@Suite(.serialized) struct CCUsageReaderTests {
    @Test func ccusageReportCalculatesRollingDayWeekAndMonthTotals() throws {
        let data = Data(#"{"daily":[{"date":"2026-08-25","totalTokens":2000},{"date":"2026-08-24","totalTokens":3000},{"date":"2026-08-19","totalTokens":4000},{"date":"2026-08-18","totalTokens":8000},{"date":"2026-07-27","totalTokens":16000},{"date":"2026-07-26","totalTokens":32000}]}"#.utf8)
        let calendar = testCalendar()

        #expect(try CCUsageReport.totals(
            from: data,
            on: testDate(year: 2026, month: 8, day: 25, calendar: calendar),
            calendar: calendar
        ) == TokenUsageTotals(day: 2_000, week: 9_000, month: 33_000))
    }

    @Test func ccusageInvocationIsPinnedAndOffline() {
        let calendar = testCalendar()

        for provider in [Provider.codex, .claude, .openCodeGo] {
            #expect(CCUsageReader.defaultArguments(
                command: provider.id,
                on: testDate(year: 2026, month: 8, day: 25, calendar: calendar),
                calendar: calendar
            ) == [
                "bunx", "ccusage@20.0.20", provider.id, "daily",
                "--since", "20260727", "--until", "20260825",
                "--json", "--offline", "--no-cost", "--timezone", "America/Chicago",
            ])
        }
        #expect([Provider.codex, .claude, .openCodeGo].map(\.id) == ["codex", "claude", "opencode"])
    }

    @Test func ccusageReportRejectsNegativeTokens() {
        let data = Data(#"{"daily":[{"date":"2026-08-25","totalTokens":-1}]}"#.utf8)

        #expect(throws: CCUsageReader.Failure.invalidOutput) {
            try CCUsageReport.totals(from: data, on: Date())
        }
    }

    @Test func ccusageReaderReturnsParsedTokens() async {
        let reportingDate = testDate(year: 2026, month: 8, day: 25)
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"printf '{"daily":[{"date":"2026-08-25","totalTokens":789}]}'"#],
            now: { reportingDate },
            timeout: 1
        )

        let result = await read(using: reader)

        guard case let .success(measurement) = result else {
            Issue.record("Expected ccusage to succeed")
            return
        }
        #expect(measurement.totals == TokenUsageTotals(day: 789, week: 789, month: 789))
        #expect(measurement.reportingDate == reportingDate)
    }

    @Test func ccusageReaderReportsNonzeroExit() async {
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exit 7"],
            timeout: 1
        )

        let result = await read(using: reader)

        guard case let .failure(error) = result else {
            Issue.record("Expected ccusage to fail")
            return
        }
        #expect(error == .exitFailure(status: 7))
    }

    @Test func ccusageReaderTerminatesAfterTimeout() async {
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exec sleep 5"],
            timeout: 0.05
        )

        let clock = ContinuousClock()
        let startedAt = clock.now
        let result = await read(using: reader)

        guard case let .failure(error) = result else {
            Issue.record("Expected ccusage to time out")
            return
        }
        #expect(error == .timedOut)
        #expect(startedAt.duration(to: clock.now) < .seconds(1))
    }

    @Test func ccusageReaderCanBeCancelledBeforeProcessPublication() async {
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exec sleep 5"],
            timeout: 10
        )

        let result = await withCheckedContinuation { continuation in
            reader.read { result in
                continuation.resume(returning: result)
            }
            reader.cancelAndWait()
        }

        #expect(result == .failure(.cancelled))
    }

    @Test func ccusageReaderForceKillsDescendantsThatRetainStandardOutput() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let pidFile = directory.appendingPathComponent("child-pid")
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                #"trap '' TERM; (trap '' TERM; sleep 5) & echo $! > "$1"; wait"#,
                "ccusage-test",
                pidFile.path,
            ],
            timeout: 0.05,
            shutdownGracePeriod: 0.05
        )

        let clock = ContinuousClock()
        let startedAt = clock.now
        let result = await read(using: reader)

        #expect(result == .failure(.timedOut))
        #expect(startedAt.duration(to: clock.now) < .seconds(1))
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(pid_t(pidText))
        defer {
            if kill(childPID, 0) == 0 {
                kill(childPID, SIGKILL)
            }
        }
        #expect(await processExited(childPID))
    }

    @Test func ccusageReaderTimesOutAfterRootExitsWhileDescendantRetainsOutput() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let pidFile = directory.appendingPathComponent("orphan-pid")
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                #"(trap '' TERM; sleep 5) & echo $! > "$1"; exit 0"#,
                "ccusage-test",
                pidFile.path,
            ],
            timeout: 0.05,
            shutdownGracePeriod: 0.05
        )

        let clock = ContinuousClock()
        let startedAt = clock.now
        let result = await read(using: reader)

        #expect(result == .failure(.timedOut))
        #expect(startedAt.duration(to: clock.now) < .seconds(1))
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(pid_t(pidText))
        defer {
            if kill(childPID, 0) == 0 {
                kill(childPID, SIGKILL)
            }
        }
        #expect(await processExited(childPID))
    }

    @Test func ccusageReaderRejectsOversizedOutputWithoutBufferingIndefinitely() async {
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/usr/bin/yes"),
            arguments: [],
            timeout: 5
        )

        let clock = ContinuousClock()
        let startedAt = clock.now
        let result = await read(using: reader)

        #expect(result == .failure(.invalidOutput))
        #expect(startedAt.duration(to: clock.now) < .seconds(1))
    }

    @Test func ccusageReaderDoesNotInheritUnrelatedDescriptors() async throws {
        let unrelatedDescriptor = open("/dev/null", O_RDONLY)
        try #require(unrelatedDescriptor >= 0)
        defer { close(unrelatedDescriptor) }
        #expect(fcntl(unrelatedDescriptor, F_GETFD) & FD_CLOEXEC == 0)

        let reportingDate = testDate(year: 2026, month: 8, day: 25)
        let reader = CCUsageReader(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                #"if [ -e "/dev/fd/$1" ]; then exit 9; fi; printf '{"daily":[{"date":"2026-08-25","totalTokens":1}]}'"#,
                "ccusage-test",
                "\(unrelatedDescriptor)",
            ],
            now: { reportingDate },
            timeout: 1
        )

        let result = await read(using: reader)

        #expect(result == .success(CCUsageMeasurement(
            totals: TokenUsageTotals(day: 1, week: 1, month: 1),
            reportingDate: reportingDate
        )))
    }

    @Test func preferredTokenUsageAlwaysUsesCurrentLocalSnapshot() {
        let calendar = testCalendar()
        let reportingDate = testDate(year: 2026, month: 8, day: 25, calendar: calendar)
        let localUpdatedAt = reportingDate.addingTimeInterval(60)
        let local = TokenUsageSnapshot(
            totals: TokenUsageTotals(day: 100, week: 200, month: 300),
            source: .local,
            reportingDate: reportingDate,
            updatedAt: localUpdatedAt
        )
        let account = TokenUsageSnapshot(
            totals: TokenUsageTotals(day: 900, week: 1_000, month: 1_100),
            source: .account,
            reportingDate: reportingDate,
            updatedAt: reportingDate.addingTimeInterval(120)
        )

        #expect(TokenUsageSnapshot.preferred(
            local: local,
            account: account,
            on: reportingDate,
            calendar: calendar
        ) == local)
    }

    @Test func preferredTokenUsageRejectsPreviousDaySnapshots() {
        let calendar = testCalendar()
        let today = testDate(year: 2026, month: 8, day: 25, calendar: calendar)
        let yesterday = testDate(year: 2026, month: 8, day: 24, calendar: calendar)
        let local = TokenUsageSnapshot(
            totals: TokenUsageTotals(day: 900, week: 1_000, month: 1_100),
            source: .local,
            reportingDate: yesterday,
            updatedAt: yesterday
        )
        let account = TokenUsageSnapshot(
            totals: TokenUsageTotals(day: 100, week: 200, month: 300),
            source: .account,
            reportingDate: today,
            updatedAt: today
        )

        #expect(TokenUsageSnapshot.preferred(
            local: local,
            account: account,
            on: today,
            calendar: calendar
        ) == account)
    }

    @Test func ccusageReadersNeverRunAtTheSameTime() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let reportingDate = testDate(year: 2026, month: 8, day: 25)
        func reader() -> CCUsageReader {
            CCUsageReader(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: [
                    "-c",
                    #"mkdir "$1/lock" || exit 9; sleep 0.2; rmdir "$1/lock"; printf '{"daily":[{"date":"2026-08-25","totalTokens":1}]}'"#,
                    "ccusage-test",
                    directory.path,
                ],
                now: { reportingDate },
                timeout: 5
            )
        }

        async let first = read(using: reader())
        async let second = read(using: reader())
        let results = await [first, second]

        #expect(results.allSatisfy { if case .success = $0 { true } else { false } })
    }

    @Test func ccusageSkipsTheRunWhenLogsAndDayAreUnchanged() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let logs = directory.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = logs.appendingPathComponent("session.jsonl")
        try Data("one\n".utf8).write(to: log)
        let runs = directory.appendingPathComponent("runs")

        let clock = TestClock(testDate(year: 2026, month: 8, day: 25))
        let reader = CCUsageReader(
            logLocations: [logs],
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                #"echo run >> "$1"; printf '{"daily":[{"date":"2026-08-25","totalTokens":5}]}'"#,
                "ccusage-test",
                runs.path,
            ],
            now: { clock.now },
            timeout: 1
        )
        func runCount() throws -> Int {
            try String(contentsOf: runs, encoding: .utf8).split(separator: "\n").count
        }

        #expect(try (await read(using: reader)).get().totals.day == 5)
        #expect(try (await read(using: reader)).get().totals.day == 5)
        #expect(try runCount() == 1)

        try Data("one\ntwo\n".utf8).write(to: log)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: log.path)
        _ = await read(using: reader)
        #expect(try runCount() == 2)

        clock.now = testDate(year: 2026, month: 8, day: 26)
        _ = await read(using: reader)
        #expect(try runCount() == 3)
    }

    // OpenCode's locations are the database files themselves, and a reused URL caches its modification date.
    @Test func ccusageRerunsWhenALogFileLocationChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("opencode.db")
        try Data("one".utf8).write(to: database)
        let runs = directory.appendingPathComponent("runs")

        let reader = CCUsageReader(
            logLocations: [database],
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                #"echo run >> "$1"; printf '{"daily":[{"date":"2026-08-25","totalTokens":5}]}'"#,
                "ccusage-test",
                runs.path,
            ],
            now: { testDate(year: 2026, month: 8, day: 25) },
            timeout: 1
        )
        func runCount() throws -> Int {
            try String(contentsOf: runs, encoding: .utf8).split(separator: "\n").count
        }

        _ = await read(using: reader)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: database.path)
        _ = await read(using: reader)
        #expect(try runCount() == 2)
    }

    @Test func providerLogLocationsFollowEachToolsDataDirectory() {
        let home = "/Users/me"

        #expect(Provider.codex.logLocations(environment: [:], home: home).map(\.path)
            == ["/Users/me/.codex/sessions", "/Users/me/.codex/archived_sessions"])
        #expect(Provider.codex.logLocations(environment: ["CODEX_HOME": "/data/codex"], home: home).map(\.path)
            == ["/data/codex/sessions", "/data/codex/archived_sessions"])
        #expect(Provider.claude.logLocations(environment: [:], home: home).map(\.path)
            == ["/Users/me/.claude/projects", "/Users/me/.config/claude/projects"])
        #expect(Provider.claude.logLocations(environment: ["CLAUDE_CONFIG_DIR": "/a,/b"], home: home).map(\.path)
            == ["/a/projects", "/b/projects"])
        #expect(Provider.openCodeGo.logLocations(environment: [:], home: home).map(\.path) == [
            "/Users/me/.local/share/opencode/storage",
            "/Users/me/.local/share/opencode/opencode.db",
            "/Users/me/.local/share/opencode/opencode.db-wal",
        ])
    }
}

private func read(
    using reader: CCUsageReader
) async -> Result<CCUsageMeasurement, CCUsageReader.Failure> {
    await withCheckedContinuation { continuation in
        reader.read { result in
            continuation.resume(returning: result)
        }
    }
}

private func testCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    return calendar
}

private func testDate(
    year: Int,
    month: Int,
    day: Int,
    calendar: Calendar = testCalendar()
) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private func processExited(_ pid: pid_t, timeout: Duration = .seconds(1)) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
        if kill(pid, 0) == -1, errno == ESRCH { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return kill(pid, 0) == -1 && errno == ESRCH
}

private final class TestClock: @unchecked Sendable {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}
