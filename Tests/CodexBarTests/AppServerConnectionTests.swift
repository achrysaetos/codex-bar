import Darwin
import Foundation
import Testing
@testable import CodexBar

@Test func stopForceKillsAChildThatIgnoresTermination() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let pidFile = directory.appendingPathComponent("pid")
    let connection = AppServerConnection(
        executableURL: URL(fileURLWithPath: "/bin/sh"),
        arguments: [
            "-c",
            #"trap '' TERM; echo $$ > "$1"; while :; do read line; done"#,
            "codex-bar-test",
            pidFile.path,
        ],
        shutdownGracePeriod: 0.05
    ) { _ in }

    connection.start()
    let didStart = await waitUntil {
        FileManager.default.fileExists(atPath: pidFile.path)
    }
    try #require(didStart)

    let pidText = try String(contentsOf: pidFile, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let pid = pid_t(pidText)!
    defer {
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }

    connection.stop()

    let didExit = await waitUntil {
        kill(pid, 0) == -1 && errno == ESRCH
    }
    #expect(didExit)
}

@Test func writingToAClosedStdinReportsFailureInsteadOfCrashing() async throws {
    let events = EventRecorder()
    let connection = AppServerConnection(
        executableURL: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "exec 0<&-; sleep 5"],
        shutdownGracePeriod: 0.05
    ) { event in events.append(event) }
    defer { connection.stopAndWait() }

    connection.start()
    #expect(await waitUntil { events.contains { if case .started = $0 { true } else { false } } })
    try await Task.sleep(for: .milliseconds(100))
    connection.readRateLimits(id: 1)

    #expect(await waitUntil {
        events.contains {
            if case let .failed(userMessage, _) = $0 {
                userMessage == "Codex Bar lost its connection to the Codex CLI."
            } else { false }
        }
    })
}

private final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [AppServerConnection.Event] = []

    func append(_ event: AppServerConnection.Event) {
        lock.withLock { events.append(event) }
    }

    func contains(where predicate: (AppServerConnection.Event) -> Bool) -> Bool {
        lock.withLock { events.contains(where: predicate) }
    }
}

private func waitUntil(
    timeout: Duration = .seconds(2),
    condition: () -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
