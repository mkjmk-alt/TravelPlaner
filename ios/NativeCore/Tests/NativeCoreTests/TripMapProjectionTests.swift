import XCTest
@testable import NativeCore

final class TripMapProjectionTests: XCTestCase {
    func fixture() throws -> TripDocument { try TripDocument(data: contractBytes("map-places.json")) }
    func testStableTypedKeysAndUnchangedInput() throws {
        let trip = try fixture(), bytes = try trip.encoded()
        let a = TripMapProjection.make(trip: trip, saved: [], resolved: [:])
        let expected = try JSONSerialization.jsonObject(with: contractBytes("map-expected.json")) as! [String: Any]
        XCTAssertEqual(a.markers.count, expected["markerCount"] as? Int)
        XCTAssertEqual(a.unlocatedItemCount, expected["unlocatedItemCount"] as? Int)
        XCTAssertEqual(Set(a.markers.map(\.key)).count, 6)
        XCTAssertEqual(a.markers.filter { $0.label == "같은 장소" }.count, 2)
        XCTAssertTrue(a.markers.contains { $0.coordinate == (try? Coordinate(latitude: 0, longitude: 0)) })
        XCTAssertEqual(a.markers.first { $0.itemKey == .string("1") }?.coordinate.latitude, 35.123456789)
        let moved = try TripSchedule.apply(.move(section: .day(1), key: .integer(1), to: .reserve), to: trip)
        let b = TripMapProjection.make(trip: moved, saved: [], resolved: [:])
        XCTAssertEqual(a.markers.first { $0.itemKey == .integer(1) }?.key, b.markers.first { $0.itemKey == .integer(1) }?.key)
        let edited = try TripSchedule.apply(.edit(section: .day(1), key: .integer(1), draft: .init(name: "같은 장소", memo: "바뀐 메모")), to: trip)
        XCTAssertEqual(a.markers, TripMapProjection.make(trip: edited, saved: [], resolved: [:]).markers)
        XCTAssertEqual(try trip.encoded(), bytes)
    }
    func testRoutesBreakAtMissingLocationsAndNeverCrossDaysOrReserve() throws {
        let p = TripMapProjection.make(trip: try fixture(), saved: [], resolved: [:])
        XCTAssertEqual(p.routes.map(\.day), [1, 1])
        XCTAssertEqual(p.routes.map { $0.markers.compactMap { $0.itemKey?.token } }, [["n:1","s:1"],["s:east","s:west"]])
    }

    func testIncomingRouteLegFollowsVisitOrderAndStopsAtLocationGaps() throws {
        let projection = TripMapProjection.make(trip: try fixture(), saved: [], resolved: [:])
        let legs = projection.routes.flatMap(\.legs)
        XCTAssertEqual(legs.map(\.origin.itemKey), [.integer(1), .string("east")])
        XCTAssertEqual(legs.map(\.destination.itemKey), [.string("1"), .string("west")])
        XCTAssertNil(legs.first { $0.enters(.integer(1)) })
        XCTAssertNil(legs.first { $0.enters(.string("east")) })
        XCTAssertNil(legs.first { $0.enters(nil) })
        XCTAssertEqual(legs.first { $0.enters(.string("west")) }?.origin.itemKey, .string("east"))
    }

    func testMapRespectsTheVisitOrderSavedByTheWeb() throws {
        var raw = try fixture().raw
        var days = try XCTUnwrap(raw["itinerary"] as? [[String: Any]])
        days[0]["orderMode"] = "distance"
        days[0]["items"] = [
            ["id": "start", "lat": 35, "lng": 129, "time": "10:00"],
            ["id": "next", "lat": "35", "lng": 130, "time": "09:00"],
            ["id": "appended", "lat": 35, "lng": 131, "time": "08:00"]
        ]
        raw["itinerary"] = days
        let trip = try TripDocument(data: jsonValue(raw))
        let map = TripMapProjection.make(trip: trip, saved: [], resolved: [:], sections: [.day(1)])
        XCTAssertEqual(map.routes.first?.markers.compactMap(\.itemKey), [.string("start"), .string("next"), .string("appended")])
    }

    func testHomePreviewUsesFirstDayBeforeDepartureAndTodayDuringTrip() throws {
        let trip = try fixture()
        XCTAssertEqual(TripMapProjection.homePreviewDay(for: trip, today: "2026-10-09"), 1)
        XCTAssertEqual(TripMapProjection.homePreviewDay(for: trip, today: "2026-10-10"), 1)
        XCTAssertEqual(TripMapProjection.homePreviewDay(for: trip, today: "2026-10-11"), 2)
        XCTAssertNil(TripMapProjection.homePreviewDay(for: trip, today: "2026-10-12"))
    }

    func testDayPreviewLimitsMarkersRoutesAndGoogleLookups() throws {
        var trip = try fixture()
        for (day, id) in [(1, "first"), (2, "second")] {
            trip = try TripSchedule.apply(
                .addPlace(section: .day(day), id: UUID().uuidString, draft: .init(name: id),
                          selection: .init(reference: .google(placeID: id))),
                to: trip
            )
        }
        let sections: [ScheduleSection] = [.day(2)]
        let preview = TripMapProjection.make(trip: trip, saved: [], resolved: [:], sections: sections)
        XCTAssertEqual(preview.markers.map(\.itemKey), [.string("day2")])
        XCTAssertTrue(preview.routes.isEmpty)
        XCTAssertEqual(preview.unlocatedItemCount, 1)
        XCTAssertEqual(TripMapProjection.googlePlaceIDs(trip: trip, saved: [], sections: sections), ["second"])
        XCTAssertEqual(TripMapProjection.googlePlaceIDs(trip: trip, saved: []), ["first", "second"])
    }
    func testDatelineBoundsChooseShortArc() throws {
        let bounds = MapBounds.fit([try Coordinate(latitude: 10, longitude: 179.9), try Coordinate(latitude: 11, longitude: -179.9)])
        XCTAssertEqual(bounds?.west ?? 0, 179.9, accuracy: 0.000001)
        XCTAssertEqual(bounds?.east ?? 0, -179.9, accuracy: 0.000001)
        XCTAssertEqual(bounds?.longitudeSpan ?? 0, 0.2, accuracy: 0.000001)
        XCTAssertNil(MapBounds.fit([]))
        XCTAssertEqual(MapBounds.fit([try Coordinate(latitude: 0, longitude: 0)])?.longitudeSpan, 0)
    }
    func testCoordinateRejectsInvalidAndNonNumericScalars() throws {
        for (lat, lng) in [(91.0,0.0), (0,181), (Double.nan,1), (1,Double.infinity)] {
            XCTAssertThrowsError(try Coordinate(latitude: lat, longitude: lng))
        }
        for value: Any in [true, "35", "NaN", NSNull()] { XCTAssertNil(Coordinate.from(item: ["lat":value,"lng":1])) }
        XCTAssertNotNil(try Coordinate(latitude: -90, longitude: -180))
    }
    func testLegacySyncUsesExistingRecordIDsAndImportsGoogleOnlyRows() throws {
        func record(_ payload: [String: Any]) -> [String: Any]? {
            SavedPlaceDocument.legacySyncPayload(payload, userID: "u")
        }
        let aliased = try XCTUnwrap(record(["googlePlaceId": " g ", "extra": ["kept": true]]))
        XCTAssertEqual(aliased["id"] as? String, "g")
        XCTAssertEqual(aliased["googlePlaceId"] as? String, " g ")
        XCTAssertEqual(aliased["extra"] as? [String: Bool], ["kept": true])
        XCTAssertEqual(record(["id": 17, "placeId": "p", "googlePlaceId": "g"])?["id"] as? String, "17")
        XCTAssertEqual(record(["placeId": "p", "place_id": "s", "googlePlaceId": "g"])?["id"] as? String, "p")
        XCTAssertEqual(record(["place_id": "s", "googlePlaceId": "g"])?["id"] as? String, "s")
        XCTAssertEqual(record(["loc": " Busan ", "googlePlaceId": "g"])?["id"] as? String, "legacy-1r2lpfefchshdu")
        XCTAssertNil(record(["googlePlaceId": 42]))
        XCTAssertNil(record(["googlePlaceId": " "]))
        XCTAssertNil(record(["googlePlaceId": String(repeating: "a", count: 201)]))
    }

    func testLegacyGoogleAliasesLocateSavedPlaces() throws {
        let now = Date(), point = try Coordinate(latitude: 37, longitude: 127)
        let detail = ResolvedPlace(placeID: "g", coordinate: point, displayName: "지도 장소", address: "", attribution: [], fetchedAt: now)
        for field in ["googlePlaceId", "place_id", "placeId"] {
            let row = SavedPlaceDocument(id: "saved", sourceKey: "", payload: [field: " g "], createdAt: 1, updatedAt: 1)
            XCTAssertEqual(TripMapProjection.googlePlaceIDs(trip: nil, saved: [row]), ["g"])
            let result = TripMapProjection.make(trip: nil, saved: [row], resolved: ["g": detail], now: now)
            XCTAssertEqual(result.markers.first?.coordinate, point)
        }
    }

    func testAliasDoesNotDisplaceExistingCoordinatesOrNativeReference() throws {
        let legacy = SavedPlaceDocument(id: "saved", sourceKey: "", payload: ["googlePlaceId": "g", "lat": 1, "lng": 2],
                                        createdAt: 1, updatedAt: 1)
        XCTAssertTrue(TripMapProjection.googlePlaceIDs(trip: nil, saved: [legacy]).isEmpty)
        XCTAssertEqual(TripMapProjection.make(trip: nil, saved: [legacy], resolved: [:]).markers.first?.coordinate,
                       try Coordinate(latitude: 1, longitude: 2))
        let native: [String: Any] = ["nativePlaceSource": "google", "placeId": "original", "googlePlaceId": "alias"]
        XCTAssertEqual(PlacePresentation.googlePlaceID(in: native), "original")
    }

    func testGoogleReferenceExpiryNeverUsesDurableCoordinates() throws {
        let now = Date(timeIntervalSince1970: 1000), coordinate = try Coordinate(latitude: 37, longitude: 127)
        let row = SavedPlaceDocument(id: "favorite", sourceKey: "google:Place-A", payload: ["name":"내 장소","placeId":"Place-A","nativePlaceSource":"google","lat":1,"lng":2], createdAt: 1, updatedAt: 1)
        let result = ResolvedPlace(placeID: "Place-A", coordinate: coordinate, displayName: "Google name", address: "Google address", attribution: [], fetchedAt: now)
        let fresh = TripMapProjection.make(trip: nil, saved: [row], resolved: ["Place-A":result], now: now)
        XCTAssertEqual(fresh.markers.first?.coordinate, coordinate)
        XCTAssertEqual(fresh.markers.first?.label, "내 장소")
        XCTAssertEqual(fresh.markers.first?.favoriteID, "favorite")
        let expired = TripMapProjection.make(trip: nil, saved: [row], resolved: ["Place-A":result], now: now.addingTimeInterval(300))
        XCTAssertTrue(expired.markers.isEmpty); XCTAssertEqual(expired.unlocatedItemCount, 1)
        XCTAssertTrue(TripMapProjection.make(trip: nil, saved: [row], resolved: [:], now: now).markers.isEmpty)
        XCTAssertThrowsError(try PlaceSelection(reference: .google(placeID: "  ")).validated())
        XCTAssertThrowsError(try PlaceSelection(reference: .google(placeID: String(repeating:"x",count:1025))).validated())
        XCTAssertEqual(try PlaceSelection(reference: .google(placeID: " Place-A ")).validated().reference, .google(placeID:"Place-A"))
        XCTAssertThrowsError(try PlaceSelection(reference: .existing).validated())
    }
}
