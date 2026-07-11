import Foundation

public struct DailyTokenUsage: Codable, Equatable, Sendable {
    public let startDate: String
    public let tokens: Int64

    public init(startDate: String, tokens: Int64) {
        self.startDate = startDate
        self.tokens = tokens
    }
}

public struct AccountTokenUsage: Equatable, Sendable {
    public let dailyUsageBuckets: [DailyTokenUsage]?

    public init(dailyUsageBuckets: [DailyTokenUsage]?) {
        self.dailyUsageBuckets = dailyUsageBuckets
    }

    public func tokensUsed(on date: Date, calendar: Calendar = .current) -> Int64? {
        guard let dailyUsageBuckets else { return nil }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard
            let year = components.year,
            let month = components.month,
            let day = components.day
        else { return nil }

        let startDate = String(format: "%04d-%02d-%02d", year, month, day)
        return dailyUsageBuckets.first { $0.startDate == startDate }?.tokens ?? 0
    }
}
