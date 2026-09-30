import Foundation
import Testing
@testable import CodexBarCore

@Test func initializeResponseIsRoutedByRequestID() throws {
    let message = try AppServerMessageDecoder().decode(Data(#"{"id":0,"result":{"userAgent":"codex"}}"#.utf8))

    #expect(message == .response(id: 0))
}

@Test func rateLimitResponseSelectsCodexBucket() throws {
    let json = #"{"id":7,"result":{"rateLimits":{"primary":{"usedPercent":90}},"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":20,"windowDurationMins":300,"resetsAt":1800000000}}}}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .rateLimitsResponse(
        id: 7,
        snapshot: RateLimitSnapshot(
            limitId: "codex",
            primary: RateLimitWindow(usedPercent: 20, windowDurationMins: 300, resetsAt: 1_800_000_000)
        )
    ))
}

@Test func rateLimitResponseFallsBackToLegacySnapshotWithoutCodexBucket() throws {
    let json = #"{"id":7,"result":{"rateLimits":{"primary":{"usedPercent":42}},"rateLimitsByLimitId":{"other":{}}}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .rateLimitsResponse(
        id: 7,
        snapshot: RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 42))
    ))
}

@Test func sparseRateLimitNotificationIsDecoded() throws {
    let json = #"{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":88}}}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .rateLimitsUpdated(RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 88))))
}

@Test func tokenUsageResponseDecodesDailyBuckets() throws {
    let json = #"{"id":8,"result":{"summary":{"lifetimeTokens":1234},"dailyUsageBuckets":[{"startDate":"2026-07-10","tokens":200},{"startDate":"2026-07-11","tokens":345}]}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .tokenUsageResponse(
        id: 8,
        dailyUsageBuckets: [
            DailyTokenUsage(startDate: "2026-07-10", tokens: 200),
            DailyTokenUsage(startDate: "2026-07-11", tokens: 345),
        ]
    ))
}

@Test func tokenUsageResponsePreservesUnavailableDailyBuckets() throws {
    let json = #"{"id":8,"result":{"summary":{},"dailyUsageBuckets":null}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .tokenUsageResponse(id: 8, dailyUsageBuckets: nil))
}

@Test func protocolErrorsPreserveActionableMessage() throws {
    let json = #"{"id":3,"error":{"code":-32000,"message":"Authentication required"}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .error(id: 3, message: "Authentication required"))
}

@Test func unrelatedNotificationsAreIgnored() throws {
    let json = #"{"method":"thread/started","params":{"thread":{"id":"abc"}}}"#

    #expect(try AppServerMessageDecoder().decode(Data(json.utf8)) == .ignored)
}

@Test func malformedJSONThrowsInsteadOfProducingAnAmbiguousMessage() {
    #expect(throws: (any Error).self) {
        try AppServerMessageDecoder().decode(Data("not json".utf8))
    }
}
