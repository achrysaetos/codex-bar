import Foundation
import Testing
@testable import CodexBarCore

@Test func tokenUsageSelectsTheLocalCalendarDay() {
    let usage = AccountTokenUsage(dailyUsageBuckets: [
        DailyTokenUsage(startDate: "2026-07-10", tokens: 200),
        DailyTokenUsage(startDate: "2026-07-11", tokens: 345),
    ])
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    let date = Date(timeIntervalSince1970: 1_783_812_600)

    #expect(usage.tokensUsed(on: date, calendar: calendar) == 345)
}

@Test func tokenUsageIsZeroWhenTodayHasNoBucket() {
    let usage = AccountTokenUsage(dailyUsageBuckets: [
        DailyTokenUsage(startDate: "2026-07-10", tokens: 200),
    ])
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    let date = Date(timeIntervalSince1970: 1_783_812_600)

    #expect(usage.tokensUsed(on: date, calendar: calendar) == 0)
}

@Test func tokenUsageIsUnavailableWhenDailyBucketsAreUnavailable() {
    let usage = AccountTokenUsage(dailyUsageBuckets: nil)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    let date = Date(timeIntervalSince1970: 1_783_812_600)

    #expect(usage.tokensUsed(on: date, calendar: calendar) == nil)
}
