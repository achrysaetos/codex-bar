import Foundation
import Testing
@testable import CodexBar

@Test func ccusageReportReadsTotalTokens() throws {
    let data = Data(#"{"daily":[],"totals":{"totalTokens":123456}}"#.utf8)

    #expect(try CCUsageReport.tokens(from: data) == 123_456)
}

@Test func ccusageInvocationIsPinnedAndOffline() {
    #expect(CCUsageReader.defaultArguments(timeZoneIdentifier: "America/Chicago") == [
        "bunx", "ccusage@20.0.20", "codex", "daily",
        "--last", "1", "--json", "--offline", "--no-cost",
        "--timezone", "America/Chicago",
    ])
}

@Test func ccusageReportRejectsNegativeTokens() {
    let data = Data(#"{"totals":{"totalTokens":-1}}"#.utf8)

    #expect(throws: CCUsageReader.Failure.invalidOutput) {
        try CCUsageReport.tokens(from: data)
    }
}

@Test func ccusageReaderReturnsParsedTokens() async {
    let reader = CCUsageReader(
        executableURL: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", #"printf '{"totals":{"totalTokens":789}}'"#],
        timeout: 1
    )

    let result = await read(using: reader)

    guard case let .success(tokens) = result else {
        Issue.record("Expected ccusage to succeed")
        return
    }
    #expect(tokens == 789)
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

@Test func preferredTokenUsageUsesTheLargestAvailableTotal() {
    #expect(TokenUsageSnapshot.preferred(localTokens: 200, accountTokens: 100) == .init(
        tokens: 200,
        source: .local
    ))
    #expect(TokenUsageSnapshot.preferred(localTokens: 100, accountTokens: 200) == .init(
        tokens: 200,
        source: .account
    ))
    #expect(TokenUsageSnapshot.preferred(localTokens: nil, accountTokens: 100) == .init(
        tokens: 100,
        source: .account
    ))
    #expect(TokenUsageSnapshot.preferred(localTokens: 100, accountTokens: nil) == .init(
        tokens: 100,
        source: .local
    ))
    #expect(TokenUsageSnapshot.preferred(localTokens: nil, accountTokens: nil) == nil)
}

private func read(using reader: CCUsageReader) async -> Result<Int64, CCUsageReader.Failure> {
    await withCheckedContinuation { continuation in
        reader.read { result in
            continuation.resume(returning: result)
        }
    }
}
