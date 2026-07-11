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
