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

@Test func sparseRateLimitNotificationIsDecoded() throws {
    let json = #"{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":88}}}}"#

    let message = try AppServerMessageDecoder().decode(Data(json.utf8))

    #expect(message == .rateLimitsUpdated(RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 88))))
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
