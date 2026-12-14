import Foundation
import NativeCore

struct RoadRouteAllowance: Decodable {
    let plan: String
    let canTest: Bool
    let limit: Int
    let remaining: Int
    let resetsOn: String
}

enum RoadRouteError: String, Decodable, LocalizedError {
    case login = "LOGIN_REQUIRED"
    case accountLimit = "ACCOUNT_LIMIT"
    case serviceLimit = "SERVICE_LIMIT"
    case noRoute = "NO_ROUTE"
    case unavailable = "UNAVAILABLE"

    var errorDescription: String? {
        switch self {
        case .login: return "로그인하면 실제 길을 계산할 수 있어요."
        case .accountLimit: return "이번 달 도로 경로 한도를 모두 사용했어요."
        case .serviceLimit: return "도로 경로 사용 한도에 도달했어요."
        case .noRoute: return "실제 길을 찾지 못했어요."
        case .unavailable: return "도로 경로 서비스에 연결하지 못했어요."
        }
    }
}

@MainActor final class GoogleRoutesClient {
    enum TravelMode: String {
        case driving = "DRIVING"
        case walking = "WALKING"
    }

    static let shared = GoogleRoutesClient()

    private struct SegmentKey: Hashable {
        let userID: String
        let origin: Point
        let destination: Point
        let travelMode: TravelMode

        init(userID: String, origin: Coordinate, destination: Coordinate, travelMode: TravelMode) {
            self.userID = userID
            self.origin = Point(origin)
            self.destination = Point(destination)
            self.travelMode = travelMode
        }
    }

    private struct Point: Codable, Hashable {
        let lat: Double
        let lng: Double

        init(_ coordinate: Coordinate) {
            lat = coordinate.latitude
            lng = coordinate.longitude
        }
    }

    private struct Segment: Encodable {
        let origin: Point
        let destination: Point
        let travelMode: String
    }

    private struct RouteResponse: Decodable {
        let path: [Point]
        let warnings: [String]?
    }
    private struct ErrorResponse: Decodable { let code: RoadRouteError }
    private struct TestPlan: Encodable { let plan: String }

    private var cache: [SegmentKey: RoadRoute] = [:]
    private var cacheOrder: [SegmentKey] = []
    private var pending: [SegmentKey: Task<RoadRoute, Error>] = [:]

    func allowance(account: NativeAccountStore) async throws -> RoadRouteAllowance {
        try await request(method: "GET", body: nil, account: account)
    }

    func setTestPlan(_ plan: String, account: NativeAccountStore) async throws -> RoadRouteAllowance {
        try await request(method: "PATCH", body: JSONEncoder().encode(TestPlan(plan: plan)), account: account)
    }

    func cachedRoute(from origin: Coordinate, to destination: Coordinate, travelMode: TravelMode,
                    userID: String) -> RoadRoute? {
        cache[SegmentKey(userID: userID, origin: origin, destination: destination, travelMode: travelMode)]
    }

    func route(from origin: Coordinate, to destination: Coordinate, travelMode: TravelMode,
              account: NativeAccountStore) async throws -> RoadRoute {
        guard let userID = account.userID else { throw RoadRouteError.login }
        let key = SegmentKey(userID: userID, origin: origin, destination: destination, travelMode: travelMode)
        if let cached = cache[key] { return cached }
        if let ongoing = pending[key] { return try await ongoing.value }

        let segment = Segment(origin: key.origin, destination: key.destination, travelMode: travelMode.rawValue)
        let task = Task {
            let response: RouteResponse = try await request(
                method: "POST", body: JSONEncoder().encode(segment), account: account, expectedUserID: userID
            )
            let result = try response.path.map { try Coordinate(latitude: $0.lat, longitude: $0.lng) }
            guard result.count >= 2 else { throw RoadRouteError.noRoute }
            return RoadRoute(path: result, warnings: response.warnings ?? [])
        }
        pending[key] = task
        defer { pending[key] = nil }
        let result = try await task.value
        cache[key] = result
        cacheOrder.append(key)
        if cacheOrder.count > 128 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        return result
    }

    private func request<Result: Decodable>(method: String, body: Data?, account: NativeAccountStore,
                                            expectedUserID: String? = nil) async throws -> Result {
        guard let session = account.session else { throw RoadRouteError.login }
        if let expectedUserID, session.userID != expectedUserID { throw CancellationError() }
        guard let webURL = Bundle.main.object(forInfoDictionaryKey: "TripPlotWebURL") as? String,
              let base = URL(string: webURL) else { throw RoadRouteError.unavailable }
        let current = try await account.sessionForRequest(session)
        guard account.userID == current.userID else { throw CancellationError() }

        var request = URLRequest(url: base.appendingPathComponent("api/road-routes"))
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard account.userID == current.userID else { throw CancellationError() }
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw (try? JSONDecoder().decode(ErrorResponse.self, from: data).code) ?? RoadRouteError.unavailable
        }
        return try JSONDecoder().decode(Result.self, from: data)
    }
}
