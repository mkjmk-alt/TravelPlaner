import Foundation

public struct FlightStatusQuery: Codable, Equatable {
    public static let requestTimeout: TimeInterval = 22
    public let number: String
    public let date: String

    public init?(number: String, date: String) {
        let number = number.filter { !$0.isWhitespace }.uppercased()
        guard number.range(of: #"^(?:[A-Z]{3}|[A-Z][A-Z0-9]|[0-9][A-Z])[0-9]{1,4}[A-Z]?$"#, options: .regularExpression) != nil,
              TripDate.date(date) != nil else { return nil }
        self.number = number
        self.date = date
    }

    public func isInLookupWindow(at now: Date) -> Bool {
        guard let day = TripDate.date(date) else { return false }
        // Match the server's intersection of a local departure day and the provider's date range.
        let start = max(day.addingTimeInterval(-14 * 3600), now.addingTimeInterval(-10 * 86400 + 60))
        let end = min(day.addingTimeInterval(36 * 3600), now.addingTimeInterval(2 * 86400 - 60))
        return start < end
    }

    public func request(serverURL: URL, accessToken: String) -> URLRequest? {
        guard var origin = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              origin.scheme?.lowercased() == "https", origin.host != nil,
              origin.user == nil, origin.password == nil else { return nil }
        origin.path = "/api/flight-status"
        origin.fragment = nil
        origin.queryItems = [URLQueryItem(name: "number", value: number), URLQueryItem(name: "date", value: date)]
        guard let url = origin.url else { return nil }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

public enum FlightStatusError: String, Decodable, Error {
    case invalidArgument = "INVALID_ARGUMENT"
    case loginRequired = "LOGIN_REQUIRED"
    case notFound = "NOT_FOUND"
    case ambiguousFlight = "AMBIGUOUS_FLIGHT"
    case rateLimit = "RATE_LIMIT"
    case unavailable = "UNAVAILABLE"

    fileprivate init(httpStatus: Int) {
        switch httpStatus {
        case 400: self = .invalidArgument
        case 401: self = .loginRequired
        case 404: self = .notFound
        case 409: self = .ambiguousFlight
        case 429: self = .rateLimit
        default: self = .unavailable
        }
    }
}

public enum FlightStatusChange: Equatable {
    case departureGate, arrivalGate, departureTime, arrivalTime, delay, cancellation, diversion
}

public struct FlightStatus: Codable {
    public let number: String
    public let date: String
    public let status: String
    public let scheduledDeparture: Date?
    public let estimatedDeparture: Date?
    public let actualDeparture: Date?
    public let scheduledArrival: Date?
    public let estimatedArrival: Date?
    public let actualArrival: Date?
    public let departureGate: String?
    public let arrivalGate: String?
    public let cancelled: Bool
    public let diverted: Bool
    public let updatedAt: Date

    public var isDelayed: Bool {
        status.split(separator: "/").contains { part in
            let value = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return value == "delayed" || value.hasPrefix("delayed ")
        }
    }

    public static func decodeResponse(_ data: Data, httpStatus: Int) throws -> Self {
        struct Failure: Decodable { let code: FlightStatusError }
        let decoder = JSONDecoder()
        guard httpStatus == 200 else {
            throw (try? decoder.decode(Failure.self, from: data).code) ?? FlightStatusError(httpStatus: httpStatus)
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let standard = ISO8601DateFormatter()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = fractional.date(from: text) ?? standard.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 flight timestamp")
            }
            return date
        }
        return try decoder.decode(Self.self, from: data)
    }

    public func changes(since previous: FlightStatus?) -> [FlightStatusChange] {
        guard let previous, number == previous.number, date == previous.date,
              updatedAt >= previous.updatedAt else { return [] }
        var changes: [FlightStatusChange] = []
        if Self.normalizedGate(departureGate) != Self.normalizedGate(previous.departureGate) { changes.append(.departureGate) }
        if Self.normalizedGate(arrivalGate) != Self.normalizedGate(previous.arrivalGate) { changes.append(.arrivalGate) }
        if scheduledDeparture != previous.scheduledDeparture || estimatedDeparture != previous.estimatedDeparture
            || actualDeparture != previous.actualDeparture { changes.append(.departureTime) }
        if scheduledArrival != previous.scheduledArrival || estimatedArrival != previous.estimatedArrival
            || actualArrival != previous.actualArrival { changes.append(.arrivalTime) }
        if isDelayed != previous.isDelayed { changes.append(.delay) }
        if cancelled != previous.cancelled { changes.append(.cancellation) }
        if diverted != previous.diverted { changes.append(.diversion) }
        return changes
    }

    private static func normalizedGate(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
    }
}
