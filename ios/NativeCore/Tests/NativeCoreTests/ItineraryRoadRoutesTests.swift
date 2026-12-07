import XCTest
@testable import NativeCore

final class ItineraryRoadRoutesTests: XCTestCase {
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
