import XCTest
@testable import NativeCore

final class ItineraryRoadRoutesTests: XCTestCase {
    func testDomesticDirectionsAndNearbyForeignLocations() throws {
        func marker(_ lat: Double, _ lng: Double) throws -> MapMarker {
            let point = try Coordinate(latitude: lat, longitude: lng)
            return MapMarker(key: "\(lat)", coordinate: point, label: "개인 메모", kind: .day(1),
                             tripID: nil, itemKey: nil, favoriteID: nil)
        }
        let start = try marker(37.5759, 126.9768)
        let end = try marker(37.572, 126.975)
        let leg = MapRouteLeg(origin: start, destination: end)
        XCTAssertTrue(leg.requiresExternalDirections)
        let url = try XCTUnwrap(leg.kakaoDirectionsURL(walking: true))
        XCTAssertEqual(url.host, "map.kakao.com")
        XCTAssertEqual(url.path, "/link/by/walk/출발,37.5759,126.9768/도착,37.572,126.975")
        XCTAssertTrue(leg.kakaoDirectionsURL(walking: false)?.path.contains("/car/") == true)
        XCTAssertTrue(try marker(33.5, 126.5).coordinate.usesKoreanDirections)
        XCTAssertTrue(try marker(35.18, 129.07).coordinate.usesKoreanDirections)
        let tsushima = try marker(34.65, 129.46)
        let japan = try marker(43.06, 141.35)
        XCTAssertFalse(MapRouteLeg(origin: tsushima, destination: japan).requiresExternalDirections)
        XCTAssertNil(MapRouteLeg(origin: start, destination: japan).kakaoDirectionsURL(walking: true))
    }

    func testOffshoreIslandsAndNorthernDomesticStops() throws {
        let points = [
            (37.97, 124.68), (37.83, 124.71), (34.69, 125.2), (34.88, 125.41),
            (37.24, 131.87), (37.49, 130.9), (33.117, 126.27), (33.96, 126.3),
            (37.91, 126.75), (38.37, 128.16), (38.58, 128.37)
        ]
        for (lat, lng) in points {
            XCTAssertTrue(try Coordinate(latitude: lat, longitude: lng).usesKoreanDirections)
        }
        for (lat, lng) in [(34.7, 129.4), (33.59, 130.4), (37.97, 126.55)] {
            XCTAssertFalse(try Coordinate(latitude: lat, longitude: lng).usesKoreanDirections)
        }
    }

    func testWarningsBelongOnlyToDisplayedRoutesAndAreNotRepeated() {
        let route = RoadRoute(path: [], warnings: [" 공사 구간 ", "공사 구간", " "])
        XCTAssertTrue(RoadRoute.notices([], walking: true).isEmpty)
        XCTAssertEqual(RoadRoute.notices([route, route], walking: false), ["공사 구간"])
        let walking = RoadRoute.notices([route, route], walking: true)
        XCTAssertEqual(walking.count, 2)
        XCTAssertTrue(walking.first?.contains("보행로") == true)
        XCTAssertEqual(walking.last, "공사 구간")
    }

    private enum SampleError: Error { case unavailable }

    private func sampleLegs() throws -> [MapRouteLeg] {
        let items = (0...8).map { index in
            ["id": "stop-\(index)", "lat": 43.0, "lng": 141.0 + Double(index) / 100] as [String: Any]
        }
        let trip = try TripDocument(data: jsonValue([
            "id": "route-qa", "name": "Route QA", "country": "일본", "createdAt": 1, "updatedAt": 1,
            "startDate": "2026-11-28", "endDate": "2026-11-28",
            "itinerary": [["day": 1, "items": items]]
        ]))
        return TripMapProjection.make(trip: trip, saved: [], resolved: [:]).routes.flatMap(\.legs)
    }

    @MainActor
    private final class Probe {
        var active = 0
        var peak = 0
        var started = 0

        func resolve(_ leg: MapRouteLeg) async throws -> [Coordinate] {
            active += 1
            peak = max(peak, active)
            started += 1
            defer { active -= 1 }
            try await Task.sleep(nanoseconds: 20_000_000)
            return [leg.origin.coordinate, leg.destination.coordinate]
        }
    }

    @MainActor
    func testPublishesIndividualLegsAndLimitsConcurrency() async throws {
        let legs = try sampleLegs()
        XCTAssertEqual(legs.count, 8)
        let probe = Probe()
        var destinations: [String] = []
        var startedAtFirstResult = 0
        await ItineraryRoadRoutes.load(legs, resolve: { try await probe.resolve($0) }) { leg, result in
            XCTAssertNotNil(try? result.get())
            if destinations.isEmpty { startedAtFirstResult = probe.started }
            destinations.append(leg.destination.key)
            return true
        }
        XCTAssertEqual(probe.peak, 3)
        XCTAssertEqual(startedAtFirstResult, 3)
        XCTAssertEqual(Set(destinations), Set(legs.map(\.destination.key)))
    }

    @MainActor
    func testDoesNotStartMoreLegsAfterTerminalError() async throws {
        let legs = try sampleLegs()
        let probe = Probe()
        var received = 0
        await ItineraryRoadRoutes.load(legs, resolve: { leg in
            _ = try await probe.resolve(leg)
            throw SampleError.unavailable
        }) { _, result in
            received += 1
            if case .success = result { XCTFail("Expected the route request to fail") }
            return false
        }
        XCTAssertEqual(probe.started, 3)
        XCTAssertEqual(received, 3)
    }
}
