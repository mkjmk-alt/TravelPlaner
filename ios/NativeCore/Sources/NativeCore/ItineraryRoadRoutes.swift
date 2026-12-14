import Foundation

extension Coordinate {
    // Mainland and offshore coverage areas. Exclude Tsushima and northern Kyushu.
    public var usesKoreanDirections: Bool {
        let lat = latitude, lng = longitude
        return (34.72...37.85).contains(lat) && (125.6...129.65).contains(lng)
            || (33.95...34.72).contains(lat) && (125...128.83).contains(lng)
            || (33.05...33.65).contains(lat) && (126.1...127.05).contains(lng)
            || (37.85...38.32).contains(lat) && (127.05...129.45).contains(lng)
            || (38.32...38.62).contains(lat) && (128.25...128.65).contains(lng)
            || (37.2...37.6).contains(lat) && (130.75...131.9).contains(lng)
            || (37.85...37.99).contains(lat) && (126.68...127.05).contains(lng)
            || (37.99...38.15).contains(lat) && (126.88...127.05).contains(lng)
            || (38.32...38.4).contains(lat) && (127.85...128.25).contains(lng)
            || (38.32...38.34).contains(lat) && (127.1...127.35).contains(lng)
            || (37.78...38.03).contains(lat) && (124.55...124.83).contains(lng)
            || (34.56...35.16).contains(lat) && (125.12...125.6).contains(lng)
    }
}

extension MapRouteLeg {
    public var requiresExternalDirections: Bool {
        origin.coordinate.usesKoreanDirections || destination.coordinate.usesKoreanDirections
    }

    public func kakaoDirectionsURL(walking: Bool) -> URL? {
        let from = origin.coordinate, to = destination.coordinate
        guard from.usesKoreanDirections && to.usesKoreanDirections else { return nil }
        var link = URLComponents()
        link.scheme = "https"
        link.host = "map.kakao.com"
        let mode = walking ? "walk" : "car"
        link.path = "/link/by/\(mode)/출발,\(from.latitude),\(from.longitude)/도착,\(to.latitude),\(to.longitude)"
        return link.url
    }
}

public struct RoadRoute: Sendable {
    public let path: [Coordinate]
    public let warnings: [String]

    public init(path: [Coordinate], warnings: [String]) {
        self.path = path
        self.warnings = warnings
    }

    public static func notices(_ routes: [RoadRoute], walking: Bool) -> [String] {
        guard !routes.isEmpty else { return [] }
        var seen = Set<String>()
        let caution = "Google 도보 경로는 베타 서비스로, 일부 보도나 보행로가 누락될 수 있어요."
        return ((walking ? [caution] : []) + routes.flatMap(\.warnings)).compactMap {
            let message = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !message.isEmpty && seen.insert(message).inserted ? message : nil
        }
    }
}

public enum ItineraryRoadRoutes {
    @MainActor
    public static func load<Value: Sendable>(
        _ legs: [MapRouteLeg],
        resolve: @escaping @MainActor @Sendable (MapRouteLeg) async throws -> Value,
        onResult: (MapRouteLeg, Result<Value, Error>) -> Bool
    ) async {
        await withTaskGroup(of: (MapRouteLeg, Result<Value, Error>).self) { group in
            var remaining = legs.makeIterator()

            func enqueueNext() {
                guard !Task.isCancelled, let leg = remaining.next() else { return }
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        return (leg, .success(try await resolve(leg)))
                    } catch {
                        return (leg, .failure(error))
                    }
                }
            }

            for _ in 0..<min(3, legs.count) { enqueueNext() }

            var acceptsNewRequests = true
            while let (leg, result) = await group.next() {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                // Let in-flight results display even when a limit stops the queue.
                let shouldContinue = onResult(leg, result)
                acceptsNewRequests = acceptsNewRequests && shouldContinue
                if acceptsNewRequests { enqueueNext() }
            }
        }
    }
}
