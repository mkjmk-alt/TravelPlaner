import XCTest
@testable import NativeCore

final class PlaceVisitHoursTests: XCTestCase {
    func testOvernightAndSplitHoursUseLocalWeekday() throws {
        let overnight = PlaceVisitHours.Period(open: 6 * 1440 + 20 * 60, close: 2 * 60)
        let lunch = PlaceVisitHours.Period(open: 12 * 60, close: 14 * 60)
        let dinner = PlaceVisitHours.Period(open: 17 * 60, close: 21 * 60)
        let hours = PlaceVisitHours(regular: [overnight, lunch, dinner], current: nil, localToday: "2026-11-24")

        XCTAssertEqual(hours.availability(date: "2026-11-29", time: "01:30"), .regular(open: true))
        XCTAssertEqual(hours.availability(date: "2026-11-29", time: "02:00"), .regular(open: false))
        XCTAssertEqual(hours.availability(date: "2026-11-29", time: "15:00"), .regular(open: false))
        XCTAssertEqual(hours.availability(date: "2026-11-29", time: "18:30"), .regular(open: true))
    }

    func testCurrentSevenDaysCanOverrideRegularHoursButDoNotPredictDistantHolidays() {
        let saturdayOpen = PlaceVisitHours.Period(open: 6 * 1440 + 9 * 60, close: 6 * 1440 + 17 * 60)
        let hours = PlaceVisitHours(regular: [saturdayOpen], current: [], localToday: "2026-11-24")
        XCTAssertEqual(hours.availability(date: "2026-11-28", time: "10:00"), .current(open: false))
        XCTAssertEqual(hours.availability(date: "2026-12-05", time: "10:00"), .regular(open: true))
        XCTAssertNil(hours.availability(date: "2026-11-21", time: "10:00"))
        XCTAssertNil(hours.availability(date: "2026-11-28", time: ""))
        XCTAssertNil(PlaceVisitHours(regular: nil, current: nil, localToday: "2026-11-24")
            .availability(date: "2026-11-28", time: "10:00"))
    }

    func testLocalDayTracksThePlaceTimeZone() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-24T16:00:00Z"))
        XCTAssertEqual(PlaceVisitHours.localDay(at: instant, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))), "2026-11-25")
        XCTAssertEqual(PlaceVisitHours.localDay(at: instant, timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))), "2026-11-24")
    }

    func testMenuLinkCanBeSavedAndClearedWhileInvalidSchemesAreRejected() throws {
        let trip = try TripDocument(data: contractBytes("schedule-edit.json"))
        let item = try XCTUnwrap(TripSchedule.items(in: .day(1), trip: trip).first)
        let key = try ItemKey(json: XCTUnwrap(item["id"]))
        var draft = PlaceDraft(item: item)
        draft.menuURL = "javascript:alert(1)"
        XCTAssertThrowsError(try TripSchedule.apply(.edit(section: .day(1), key: key, draft: draft), to: trip))
        draft.menuURL = "https://example.com/menu"
        let updated = try TripSchedule.apply(.edit(section: .day(1), key: key, draft: draft), to: trip)
        let saved = try XCTUnwrap(TripSchedule.items(in: .day(1), trip: updated).first {
            $0["id"].flatMap { try? ItemKey(json: $0) } == key
        })
        XCTAssertEqual(PlaceDraft.webURL(PlaceDraft(item: saved).menuURL)?.absoluteString, draft.menuURL)
        draft.menuURL = ""
        let cleared = try TripSchedule.apply(.edit(section: .day(1), key: key, draft: draft), to: updated)
        XCTAssertFalse(try TripSchedule.items(in: .day(1), trip: cleared).contains { $0["menuURL"] as? String == "https://example.com/menu" })
    }
}
