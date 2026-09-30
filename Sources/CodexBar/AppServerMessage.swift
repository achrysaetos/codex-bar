import Foundation

enum AppServerMessage: Equatable, Sendable {
    case response(id: Int)
    case rateLimitsResponse(id: Int, snapshot: RateLimitSnapshot)
    case tokenUsageResponse(id: Int, dailyUsageBuckets: [DailyTokenUsage]?)
    case rateLimitsUpdated(RateLimitSnapshot)
    case error(id: Int?, message: String)
    case ignored
}

struct AppServerMessageDecoder: Sendable {
    func decode(_ data: Data) throws -> AppServerMessage {
        let decoder = JSONDecoder()
        let metadata = try decoder.decode(MessageMetadata.self, from: data)

        if let error = metadata.error {
            return .error(id: metadata.id, message: error.message)
        }

        if metadata.method == "account/rateLimits/updated" {
            let notification = try decoder.decode(RateLimitsUpdatedEnvelope.self, from: data)
            return .rateLimitsUpdated(notification.params.rateLimits)
        }

        guard let id = metadata.id else { return .ignored }

        let response = try decoder.decode(ResponseEnvelope.self, from: data)
        guard let result = response.result else {
            return .response(id: id)
        }

        if let legacySnapshot = result.rateLimits {
            return .rateLimitsResponse(
                id: id,
                snapshot: result.rateLimitsByLimitId?["codex"] ?? legacySnapshot
            )
        }

        if result.summary != nil {
            return .tokenUsageResponse(id: id, dailyUsageBuckets: result.dailyUsageBuckets)
        }

        return .response(id: id)
    }
}

private struct MessageMetadata: Decodable {
    let id: Int?
    let method: String?
    let error: ProtocolError?
}

private struct ProtocolError: Decodable {
    let message: String
}

private struct ResponseEnvelope: Decodable {
    let result: ResponseResultProbe?
}

private struct ResponseResultProbe: Decodable {
    let rateLimits: RateLimitSnapshot?
    let rateLimitsByLimitId: [String: RateLimitSnapshot]?
    let summary: TokenUsageSummaryProbe?
    let dailyUsageBuckets: [DailyTokenUsage]?
}

private struct TokenUsageSummaryProbe: Decodable {}

private struct RateLimitsUpdatedEnvelope: Decodable {
    let params: RateLimitsUpdatedParams
}

private struct RateLimitsUpdatedParams: Decodable {
    let rateLimits: RateLimitSnapshot
}

struct DailyTokenUsage: Codable, Equatable, Sendable {
    let startDate: String
    let tokens: Int64
}
