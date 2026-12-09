import XCTest
@testable import NativeCore

func contractBytes(_ name: String) throws -> Data {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    return try Data(contentsOf: root.appendingPathComponent("contracts/native/fixtures/\(name)"))
}
func jsonValue(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
}

final class TripScheduleTests: XCTestCase {
    func testEditingTimePreservesPlaceWithOnlyDisplayName() throws {
        let alias = "역 앞에서 만나기"
        for name in [nil, "", "  "] as [String?] {
            var item: [String: Any] = ["id": "station", "displayName": alias]
            item["name"] = name
            let trip = try nearbyTrip([item])
            var draft = PlaceDraft(item: item)
            draft.time = "16:10"
            let updated = try TripSchedule.apply(.edit(section: .day(1), key: .string("station"), draft: draft), to: trip)
            let row = try XCTUnwrap(TripSchedule.items(in: .day(1), trip: updated).first)
            XCTAssertEqual(row["time"] as? String, "16:10")
            XCTAssertEqual(row["displayName"] as? String, alias)
            XCTAssertEqual(row["name"] as? String, name)
        }
    }

    func testDisplayNameDoesNotReplaceRequiredNameForNewOrPreviouslyNamedPlaces() {
        let draft = PlaceDraft(displayName: "별칭")
        XCTAssertThrowsError(try draft.validate())
        XCTAssertThrowsError(try draft.validate(original: ["name": "역", "displayName": "별칭"]))
        XCTAssertThrowsError(try PlaceDraft(displayName: "  ").validate(original: ["displayName": "별칭"]))
        XCTAssertThrowsError(try PlaceDraft(displayName: "별칭", time: "24:01").validate(original: ["displayName": "별칭"]))
    }

    func testTimeRejectsTrailingNewline() {
        XCTAssertFalse(TripSchedule.validTime("09:30\n"))
        XCTAssertFalse(TripSchedule.validTime("09:30\r\n"))
        XCTAssertTrue(TripSchedule.validTime("09:30"))
    }

    func testNearbyOrderKeepsDepartureAndMealsAndUsesExistingTimeSlots() throws {
        let lunch = ["id": "lunch", "category": "식비", "time": "12:00", "lat": 0, "lng": 10] as [String: Any]
        let note = ["id": "note", "name": "예약 메모", "time": "10:30"]
        let original = try nearbyTrip([
            nearbyPlace("start", 0, "09:00"), nearbyPlace("far", 3, "10:00"), note,
            nearbyPlace("near", "1", "11:00"), lunch, nearbyPlace("last", 13, "13:00"),
            nearbyPlace("next", 11, "14:00")
        ])
        let preview = try NearbyScheduleOrder(trip: original, day: 1)
        XCTAssertNil(preview.unavailable)
        XCTAssertEqual(preview.missingCount, 1)
        XCTAssertLessThan(preview.afterMeters, preview.beforeMeters)
        XCTAssertEqual(preview.rows.map(\.previousIndex), [0, 3, 2, 1, 4, 6, 5])
        XCTAssertEqual(preview.rows.map { $0.item["time"] as? String }, ["09:00", "10:00", "10:30", "11:00", "12:00", "13:00", "14:00"])
        XCTAssertEqual(try jsonValue(preview.rows[4].item), try jsonValue(lunch))
        XCTAssertEqual(preview.rows[1].item["memo"] as? String, "near memo")

        let sorted = try TripSchedule.apply(.applyNearbyOrder(preview), to: original)
        XCTAssertTrue(TripSchedule.usesDistanceOrder(in: .day(1), trip: sorted))
        XCTAssertEqual(try jsonValue(sorted.days[1]), try jsonValue(original.days[1]))
        XCTAssertThrowsError(try TripSchedule.apply(.applyNearbyOrder(preview), to: sorted))
        XCTAssertTrue(preview.canUndo(in: sorted))
        let restored = try TripSchedule.apply(.undoNearbyOrder(preview), to: sorted)
        XCTAssertEqual(try jsonValue(restored.days), try jsonValue(original.days))
    }

    func testNearbyOrderRejectsStaleEditsAndRetainsVisitOrderOnMemoEditAndAppend() throws {
        let original = try nearbyTrip([nearbyPlace("start", 0, "09:00"), nearbyPlace("far", 3, "10:00"), nearbyPlace("near", 1, "11:00")])
        let preview = try NearbyScheduleOrder(trip: original, day: 1)
        let edit = ScheduleChange.edit(section: .day(1), key: .string("near"), draft: .init(name: "near", time: "06:30"))
        let edited = try TripSchedule.apply(edit, to: original)
        XCTAssertThrowsError(try TripSchedule.apply(.applyNearbyOrder(preview), to: edited))

        let sorted = try TripSchedule.apply(.applyNearbyOrder(preview), to: original)
        let updated = try TripSchedule.apply(
            .edit(section: .day(1), key: .string("near"), draft: .init(name: "near", time: "10:00", memo: "수정")),
            to: sorted
        )
        XCTAssertFalse(preview.canUndo(in: updated))
        XCTAssertThrowsError(try TripSchedule.apply(.undoNearbyOrder(preview), to: updated))
        let id = UUID().uuidString
        let added = try TripSchedule.apply(.add(section: .day(1), id: id, draft: .init(name: "new", time: "07:00")), to: updated)
        XCTAssertEqual(try TripSchedule.itemsInVisitOrder(in: .day(1), trip: added).compactMap { $0["id"] as? String }, ["start", "near", "far", id])
    }

    func testTimeEditReordersTheDayAndMapAfterNearbySort() throws {
        let hotel = nearbyPlace("hotel", 0, "09:00").merging(["routeOrderFixed": true]) { _, new in new }
        let original = try nearbyTrip([
            hotel, nearbyPlace("far", 3, "10:00"), nearbyPlace("near", "1", "11:00")
        ])
        let preview = try NearbyScheduleOrder(trip: original, day: 1)
        let sorted = try TripSchedule.apply(.applyNearbyOrder(preview), to: original)
        let saved = try TripSchedule.apply(
            .edit(section: .day(1), key: .string("far"), draft: .init(name: "far", time: "09:30")),
            to: sorted
        )
        let reloaded = try TripDocument(data: saved.encoded())
        let items = try TripSchedule.itemsInVisitOrder(in: .day(1), trip: reloaded)
        XCTAssertEqual(items.compactMap { $0["id"] as? String }, ["hotel", "far", "near"])
        XCTAssertEqual(items.compactMap { $0["time"] as? String }, ["09:00", "09:30", "10:00"])
        XCTAssertTrue(TripSchedule.isRouteOrderFixed(items[0]))
        XCTAssertFalse(TripSchedule.usesDistanceOrder(in: .day(1), trip: reloaded))
        XCTAssertFalse(preview.canUndo(in: reloaded))
        XCTAssertEqual(try jsonValue(reloaded.days[1]), try jsonValue(original.days[1]))
        let projection = TripMapProjection.make(trip: reloaded, saved: [], resolved: [:], sections: [.day(1)])
        XCTAssertEqual(projection.routes.first?.markers.compactMap(\.itemKey), [.string("hotel"), .string("far"), .string("near")])
    }

    func testNearbyOrderKeepsFixedHotelDepartureReturnAndIntermediateStop() throws {
        let departure = nearbyPlace("hotel-start", 0, "09:00").merging(["routeOrderFixed": true]) { _, new in new }
        let returnToHotel = nearbyPlace("hotel-end", 0, "19:00").merging(["routeOrderFixed": true]) { _, new in new }
        let appointment = nearbyPlace("appointment", 2, "12:00").merging(["routeOrderFixed": true]) { _, new in new }
        let original = try nearbyTrip([
            departure, nearbyPlace("far-morning", 4, "11:00"), nearbyPlace("near-morning", 1, "10:00"), appointment,
            nearbyPlace("far-afternoon", 9, "17:00"), nearbyPlace("near-afternoon", 3, "11:30"), returnToHotel
        ], distanceOrdered: true)
        let preview = try NearbyScheduleOrder(trip: original, day: 1)
        XCTAssertEqual(preview.rows.map(\.previousIndex), [0, 2, 1, 3, 5, 4, 6])
        for (index, fixed) in [(0, departure), (3, appointment), (6, returnToHotel)] {
            XCTAssertEqual(try jsonValue(preview.rows[index].item), try jsonValue(fixed))
        }
        XCTAssertEqual(preview.rows[1].item["time"] as? String, "10:00")
        XCTAssertEqual(preview.rows[4].item["time"] as? String, "11:30")

        let sorted = try TripSchedule.apply(.applyNearbyOrder(preview), to: original)
        let unlocked = try TripSchedule.apply(.setRouteOrderFixed(section: .day(1), key: .string("hotel-end"), fixed: false), to: sorted)
        let items = try TripSchedule.items(in: .day(1), trip: unlocked)
        XCTAssertTrue(TripSchedule.isRouteOrderFixed(items[0]))
        XCTAssertFalse(TripSchedule.isRouteOrderFixed(items[6]))
        XCTAssertEqual(items[6]["time"] as? String, "19:00")
        XCTAssertFalse(preview.canUndo(in: unlocked))
        let relocked = try TripSchedule.apply(.setRouteOrderFixed(section: .day(1), key: .string("hotel-end"), fixed: true), to: unlocked)
        let afterReload = try TripDocument(data: relocked.encoded())
        XCTAssertEqual(try jsonValue(afterReload.days[0]), try jsonValue(sorted.days[0]))
    }

    func testNearbyOrderUsesFreshGoogleReferencesWithoutSavingTheirCoordinates() throws {
        let google = ["id": "near", "name": "near", "time": "11:00", "nativePlaceSource": "google", "placeId": "google-near"]
        let now = Date()
        let place = ResolvedPlace(placeID: "google-near", coordinate: try Coordinate(latitude: 0, longitude: 1),
                                  displayName: "near", address: "", attribution: [], fetchedAt: now)
        let original = try nearbyTrip([nearbyPlace("start", 0, "09:00"), nearbyPlace("far", 3, "10:00"), google])
        let resolved = [place.placeID: place]
        XCTAssertEqual(try NearbyScheduleOrder(trip: original, day: 1, resolved: resolved, now: now.addingTimeInterval(300)).unavailable, .tooFewLocations)
        let preview = try NearbyScheduleOrder(trip: original, day: 1, resolved: resolved, now: now)
        let sorted = try TripSchedule.apply(.applyNearbyOrder(preview), to: original)
        let rows = try TripSchedule.itemsInVisitOrder(in: .day(1), trip: sorted)
        XCTAssertEqual(rows[1]["placeId"] as? String, place.placeID)
        XCTAssertNil(rows[1]["lat"])
        XCTAssertNil(rows[1]["lng"])
        XCTAssertEqual(rows[1]["time"] as? String, "10:00")
    }

    private func nearbyPlace(_ id: String, _ longitude: Any, _ time: String) -> [String: Any] {
        ["id": id, "name": id, "lat": 0, "lng": longitude, "time": time, "memo": "\(id) memo"]
    }

    private func nearbyTrip(_ items: [[String: Any]], distanceOrdered: Bool = false) throws -> TripDocument {
        var raw = try fixture().raw
        var days = try XCTUnwrap(raw["itinerary"] as? [[String: Any]])
        days[0]["items"] = items
        if distanceOrdered { days[0]["orderMode"] = "distance" }
        raw["itinerary"] = days
        return try TripDocument(data: jsonValue(raw))
    }
    func fixture() throws -> TripDocument { try TripDocument(data: contractBytes("schedule-edit.json")) }
    let draft = PlaceDraft(name: "새 이름", displayName: "표시", loc: "주소", time: "10:30", memo: "변경 메모", emoji: "✈️")

    func testTypedIDsAndChronologicalOrderPreserveOtherFields() throws {
        let original = try fixture()
        let originalBytes = try original.encoded()
        let placeID = ItemKey.integer(1)
        let edited = try TripSchedule.apply(.edit(section: .day(1), key: placeID, draft: draft), to: original)
        let moved = try TripSchedule.apply(.move(section: .day(1), key: placeID, to: .reserve), to: edited)
        let expected = try JSONSerialization.jsonObject(with: contractBytes("schedule-expected.json")) as! [String: Any]
        let days = try TripSchedule.items(in: .day(1), trip: moved)
        let reserve = try TripSchedule.items(in: .reserve, trip: moved)
        XCTAssertEqual(try jsonValue(days.map { $0["id"]! }), try jsonValue(expected["day1IDs"]!))
        XCTAssertEqual(try reserve.map { try ItemKey(json: XCTUnwrap($0["id"])) }, [placeID, .string("reserve")])
        let movedItem = try XCTUnwrap(reserve.first { item in
            item["id"].flatMap { try? ItemKey(json: $0) } == placeID
        })
        for (key, expectedKey) in [("name", "movedName"), ("time", "movedTime"), ("memo", "movedMemo")] {
            XCTAssertEqual(movedItem[key] as? String, expected[expectedKey] as? String)
        }
        let originalItem = try XCTUnwrap(TripSchedule.items(in: .day(1), trip: original).first { item in
            item["id"].flatMap { try? ItemKey(json: $0) } == placeID
        })
        for key in ["lat", "lng", "reservationNumber", "reservationUrl", "futureField"] {
            XCTAssertEqual(try jsonValue(XCTUnwrap(movedItem[key])), try jsonValue(XCTUnwrap(originalItem[key])))
        }
        for key in ["expenses", "futureRoot", "createdAt"] {
            XCTAssertEqual(try jsonValue(moved.raw[key]!), try jsonValue(original.raw[key]!))
        }
        XCTAssertEqual(try original.encoded(), originalBytes)
        XCTAssertThrowsError(try TripSchedule.apply(.move(section: .day(1), key: placeID, to: .reserve), to: moved))
    }

    func testAddDeleteShiftSortAndNoOps() throws {
        let original = try fixture()
        let added = try TripSchedule.apply(.add(section: .day(2), id: UUID().uuidString, draft: draft), to: original)
        let item = try TripSchedule.items(in: .day(2), trip: added)[0]
        let key = try ItemKey(json: item["id"]!)
        XCTAssertEqual(try TripSchedule.items(in: .day(2), trip: added).count, 1)
        XCTAssertGreaterThan(added.updatedAt, original.updatedAt)
        XCTAssertEqual(try TripSchedule.apply(.shift(section: .day(2), key: key, offset: -1), to: added).encoded(), try added.encoded())
        XCTAssertEqual(try TripSchedule.apply(.move(section: .day(2), key: key, to: .day(2)), to: added).encoded(), try added.encoded())
        XCTAssertTrue(try TripSchedule.items(in: .day(2), trip: TripSchedule.apply(.remove(section: .day(2), key: key), to: added)).isEmpty)
        let sorted = try TripSchedule.apply(.sortByTime(section: .day(1)), to: original)
        XCTAssertEqual(try TripSchedule.items(in: .day(1), trip: sorted).map { String(describing: $0["id"]!) }, ["1", "tie", "1", "empty"])
        let shifted = try TripSchedule.apply(.shift(section: .day(1), key: .integer(1), offset: 1), to: original)
        XCTAssertEqual(try ItemKey(json: TripSchedule.items(in: .day(1), trip: shifted)[0]["id"]!), .string("1"))
        XCTAssertThrowsError(try TripSchedule.apply(.shift(section: .day(1), key: .integer(1), offset: 2), to: original))
        XCTAssertEqual(try TripSchedule.apply(.sortByTime(section: .day(2)), to: original).encoded(), try original.encoded())
    }

    func testInvalidAndDuplicateKeysCannotChangeAnotherPlace() throws {
        for value: Any in [true, 1.5, 9007199254740992.0, ""] { XCTAssertThrowsError(try ItemKey(json: value)) }
        var raw = try fixture().raw
        var days = raw["itinerary"] as! [[String: Any]]
        var items = days[0]["items"] as! [[String: Any]]
        items.append(items[0]); days[0]["items"] = items; raw["itinerary"] = days
        let duplicate = try TripDocument(data: jsonValue(raw))
        XCTAssertThrowsError(try TripSchedule.apply(.remove(section: .day(1), key: .integer(1)), to: duplicate))
        XCTAssertThrowsError(try TripSchedule.apply(.add(section: .day(99), id: UUID().uuidString, draft: draft), to: fixture()))
        XCTAssertThrowsError(try TripSchedule.apply(.add(section: .reserve, id: "1", draft: draft), to: fixture()))
    }

    func testValidationAndUnchangedLegacyLongFields() throws {
        for time in ["24:00", "12:60", "9:00", " 09:00", "garbage"] {
            var invalid = draft; invalid.time = time
            XCTAssertThrowsError(try TripSchedule.apply(.edit(section: .day(1), key: .integer(1), draft: invalid), to: fixture()))
        }
        var invalid = draft; invalid.name = " \n"
        XCTAssertThrowsError(try TripSchedule.apply(.add(section: .reserve, id: UUID().uuidString, draft: invalid), to: fixture()))
        invalid = draft; invalid.memo = String(repeating: "a", count: 10001)
        XCTAssertThrowsError(try TripSchedule.apply(.edit(section: .day(1), key: .integer(1), draft: invalid), to: fixture()))
        var raw = try fixture().raw
        var days = raw["itinerary"] as! [[String: Any]]
        var items = days[0]["items"] as! [[String: Any]]
        items[0]["memo"] = invalid.memo; days[0]["items"] = items; raw["itinerary"] = days
        let legacy = try TripDocument(data: jsonValue(raw))
        XCTAssertNoThrow(try TripSchedule.apply(.edit(section: .day(1), key: .integer(1), draft: invalid), to: legacy))
    }
}
