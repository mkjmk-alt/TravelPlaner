import XCTest
@testable import NativeCore

final class TripLodgingTests: XCTestCase {
    private let hotel: [String: Any] = [
        "id": "web-hotel", "name": "Hotel", "address": "1 Main", "checkIn": "2028-02-28",
        "checkOut": "2028-03-01", "checkInTime": "15:00", "placeId": "place", "lat": 35.2,
        "future": ["reservation": 42]
    ]

    private func trip(_ lodgings: Any?) throws -> TripDocument {
        let base = try TripDocument.create(draft: .init(name: "Trip", country: "", startDate: "2028-02-28", endDate: "2028-03-03"))
        var raw = base.raw
        raw["lodgings"] = lodgings
        raw["travelDetails"] = ["flightNumber": "KE765", "departure": "ICN", "stayName": "Legacy hotel"]
        return TripDocument(raw: raw)
    }

    func testRepositoryRoundTripKeepsWebMetadataAndLegacyManualFlight() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("trip.sqlite")
        let repo = try TripRepository(url: url)
        let initial = try trip([hotel])
        try repo.save(initial)
        var second = TripLodging(trip: initial)
        second.name = "Inn"
        let two = try repo.applyMemoryChange(tripID: initial.id, change: .saveLodging(second))
        var first = try XCTUnwrap(TripLodging.list(in: two).first)
        first.memo = "Late arrival"
        _ = try repo.applyMemoryChange(tripID: initial.id, change: .saveLodging(first))
        let reopened = try XCTUnwrap(TripRepository(url: url).list().first)
        let rows = try XCTUnwrap(reopened.raw["lodgings"] as? [[String: Any]])
        var expected = hotel
        expected["memo"] = "Late arrival"
        XCTAssertEqual(rows.first as NSDictionary?, expected as NSDictionary)
        XCTAssertEqual(rows.map { $0["id"] as? String }, ["web-hotel", second.id])
        let deleted = try repo.applyMemoryChange(tripID: initial.id, change: .deleteLodging(try TripLodging.list(in: reopened)[1]))
        XCTAssertEqual(try TripLodging.list(in: deleted).map(\.id), ["web-hotel"])
        XCTAssertEqual(deleted.raw["travelDetails"] as? NSDictionary, initial.raw["travelDetails"] as? NSDictionary)
    }

    func testDailyDisplayAcrossLeapDayAndSameDayTransfer() throws {
        let dayRoom = ["id": "day", "name": "Day room", "checkIn": "2028-03-01", "checkOut": "2028-03-01"]
        let document = try trip([hotel, dayRoom])
        XCTAssertEqual(TripLodging.daily(in: document, day: 1).map(\.labels), [["체크인", "숙박"]])
        XCTAssertEqual(TripLodging.daily(in: document, day: 2).map(\.labels), [["숙박"]])
        let transfer = TripLodging.daily(in: document, day: 3)
        XCTAssertEqual(transfer.map(\.lodging.name), ["Hotel", "Day room"])
        XCTAssertEqual(transfer.map(\.labels), [["체크아웃"], ["체크아웃", "체크인"]])
        XCTAssertTrue(TripLodging.daily(in: document, day: 4).isEmpty)
        XCTAssertTrue(TripLodging.daily(in: document, day: 0).isEmpty)
    }

    func testStaleAndMalformedRowsCannotBeOverwritten() throws {
        let initial = try trip([hotel])
        let old = try TripLodging.list(in: initial)[0]
        var modified = old
        modified.name = "New hotel"
        let saved = try TripMemory.apply(.saveLodging(modified), to: initial, now: 1)
        XCTAssertThrowsError(try TripMemory.apply(.saveLodging(old), to: saved, now: 2))
        XCTAssertThrowsError(try TripMemory.apply(.deleteLodging(old), to: saved, now: 2))
        for malformed: Any in ["bad", [hotel, hotel], [["name": "Missing id"]]] {
            XCTAssertThrowsError(try TripMemory.apply(.saveLodging(modified), to: trip(malformed), now: 2))
        }
    }

    func testOnlyChangingTheAddressDetachesSavedPlaceMetadata() throws {
        var row = hotel
        row["address"] = " 1 Main "
        row["nativePlaceSource"] = ["provider": "google"]
        row["lng"] = 135.1
        let initial = try trip([row])
        var draft = try TripLodging.list(in: initial)[0]
        draft.memo = "Arriving late"
        let updated = try TripMemory.apply(.saveLodging(draft), to: initial, now: 1)
        let preserved = try XCTUnwrap((updated.raw["lodgings"] as? [[String: Any]])?.first)
        XCTAssertEqual(preserved["address"] as? String, " 1 Main ")
        XCTAssertEqual(preserved["lat"] as? Double, 35.2)
        draft = try TripLodging.list(in: updated)[0]
        draft.address = " 2 Main "
        let moved = try TripMemory.apply(.saveLodging(draft), to: updated, now: 2)
        let result = try XCTUnwrap((moved.raw["lodgings"] as? [[String: Any]])?.first)
        XCTAssertEqual(result["address"] as? String, "2 Main")
        for key in ["lat", "lng", "placeId", "nativePlaceSource"] { XCTAssertNil(result[key]) }
        XCTAssertEqual(result["future"] as? [String: Int], ["reservation": 42])
    }

    func testRejectsInvalidInputAndSupportsLegacyMissingList() throws {
        let legacy = try trip(nil)
        var draft = TripLodging(trip: legacy)
        XCTAssertThrowsError(try TripMemory.apply(.saveLodging(draft), to: legacy, now: 1))
        draft.name = " House "
        draft.checkOut = "2028-02-27"
        XCTAssertThrowsError(try TripMemory.apply(.saveLodging(draft), to: legacy, now: 1))
        draft.checkOut = "2028-02-30"
        XCTAssertThrowsError(try TripMemory.apply(.saveLodging(draft), to: legacy, now: 1))
        draft.checkOut = draft.checkIn
        draft.checkOutTime = "24:01"
        XCTAssertThrowsError(try TripMemory.apply(.saveLodging(draft), to: legacy, now: 1))
        draft.checkOutTime = ""
        let saved = try TripMemory.apply(.saveLodging(draft), to: legacy, now: 1)
        XCTAssertEqual(try TripLodging.list(in: saved).first?.name, "House")
    }
}
