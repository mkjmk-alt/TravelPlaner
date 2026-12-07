import Foundation
import XCTest
@testable import NativeCore

final class FlightStatusTests: XCTestCase {
    func testRequestUsesServerOriginAndSavedDepartureDay() throws {
        let flight = try XCTUnwrap(FlightStatusQuery(number: " ke 765 ", date: "2026-11-28"))
        let base = try XCTUnwrap(URL(string: "https://tripplot.example/trips?view=all#flight"))
        let request = try XCTUnwrap(flight.request(serverURL: base, accessToken: "fixture"))

        XCTAssertEqual(request.url?.absoluteString, "https://tripplot.example/api/flight-status?number=KE765&date=2026-11-28")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 22)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertNil(FlightStatusQuery(number: "KE765", date: "2026-02-30"))
        XCTAssertNil(FlightStatusQuery(number: "flight", date: "2026-11-28"))
        XCTAssertNil(FlightStatusQuery(number: "12765", date: "2026-11-28"))
    }

    func testLookupWindowMatchesTheServerIntersection() throws {
        let flight = try XCTUnwrap(FlightStatusQuery(number: "KE765", date: "2026-11-28"))
        let formatter = ISO8601DateFormatter()
        let cases = [
            ("2026-11-25T10:01:00Z", false), ("2026-11-25T10:01:01Z", true),
            ("2026-11-28T08:30:00Z", true),
            ("2026-12-09T11:58:59Z", true), ("2026-12-09T11:59:00Z", false)
        ]
        for (now, expected) in cases {
            XCTAssertEqual(flight.isInLookupWindow(at: try XCTUnwrap(formatter.date(from: now))), expected, now)
        }
    }

    func testFlatResponseAllowsNullAndMissingTimesAndParsesOffsets() throws {
        let status = try response(#""scheduledDeparture":"2026-11-28T07:30:00+09:00","estimatedArrival":null,"arrivalGate":"B2","#)

        XCTAssertEqual(status.number, "KE765")
        XCTAssertEqual(status.date, "2026-11-28")
        XCTAssertEqual(status.status, "scheduled")
        XCTAssertEqual(status.scheduledDeparture, ISO8601DateFormatter().date(from: "2026-11-27T22:30:00Z"))
        XCTAssertNil(status.estimatedArrival)
        XCTAssertNil(status.actualDeparture)
        XCTAssertEqual(status.arrivalGate, "B2")
    }

    func testOnlyObservedOperationalChangesAlert() throws {
        let baseline = try response(#""departureGate":"A1","scheduledDeparture":"2026-11-28T07:30:00+09:00","#)
        let metadataOnly = try response(
            #""departureGate":" a1 ","scheduledDeparture":"2026-11-27T22:30:00.000Z","#,
            timestamp: "2026-11-27T09:05:00Z", status: "active"
        )
        let changed = try response(
            #""departureGate":"A2","scheduledDeparture":"2026-11-28T07:30:00+09:00","estimatedDeparture":"2026-11-28T08:00:00+09:00","actualArrival":"2026-11-28T09:50:00+09:00","#,
            timestamp: "2026-11-27T09:15:00Z", cancelled: true, diverted: true
        )

        XCTAssertEqual(baseline.changes(since: nil), [])
        XCTAssertEqual(metadataOnly.changes(since: baseline), [])
        XCTAssertEqual(changed.changes(since: baseline), [.departureGate, .departureTime, .arrivalTime, .cancellation, .diversion])
        XCTAssertEqual(changed.changes(since: changed), [])
        XCTAssertEqual(baseline.changes(since: changed), [])
        let reinstated = try response("", timestamp: "2026-11-27T09:20:00Z")
        XCTAssertTrue(reinstated.changes(since: changed).contains(.cancellation))
        XCTAssertTrue(reinstated.changes(since: changed).contains(.diversion))
    }

    func testDelayStatusChangesAlertWithoutAnyTimeChange() throws {
        let times = #""scheduledDeparture":"2026-11-28T07:30:00+09:00","estimatedDeparture":"2026-11-28T07:30:00+09:00","#
        let scheduled = try response(times, timestamp: "2026-11-27T09:00:00Z", status: "Scheduled")
        let delayed = try response(times, timestamp: "2026-11-27T09:15:00Z", status: "Delayed")
        let stillDelayed = try response(times, timestamp: "2026-11-27T09:30:00Z", status: "Scheduled / DELAYED")
        let recovered = try response(times, timestamp: "2026-11-27T09:45:00Z", status: "Scheduled")

        XCTAssertEqual(delayed.changes(since: scheduled), [.delay])
        XCTAssertEqual(stillDelayed.changes(since: delayed), [])
        XCTAssertEqual(recovered.changes(since: stillDelayed), [.delay])
    }

    func testMapsErrorsWithAndWithoutResponseCode() throws {
        for (httpCode, code) in [
            (400, FlightStatusError.invalidArgument), (401, .loginRequired), (404, .notFound),
            (409, .ambiguousFlight), (429, .rateLimit), (503, .unavailable)
        ] {
            for body in [Data("{\"code\":\"\(code.rawValue)\"}".utf8), Data()] {
                XCTAssertThrowsError(try FlightStatus.decodeResponse(body, httpStatus: httpCode)) {
                    XCTAssertEqual($0 as? FlightStatusError, code)
                }
            }
        }
    }

    func testFlightLookupReadsTheSelectedAccountsSavedTripAndSeesEditsAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let accountA = root.appendingPathComponent("account-a/trips.sqlite")
        let accountB = root.appendingPathComponent("account-b/trips.sqlite")
        let firstStore = try TripRepository(url: accountA)
        let secondStore = try TripRepository(url: accountB)
        let trip = try TripDocument.create(draft: .init(
            name: "여행", country: "일본", startDate: "2026-11-28", endDate: "2026-11-29"
        ))
        try firstStore.save(trip)
        try secondStore.save(trip)
        let first = ["flightNumber": "KE765", "flightDepartureDate": "2026-11-28"]
        let second = ["flightNumber": "KE767", "flightDepartureDate": "2026-11-29"]
        _ = try firstStore.applyMemoryChange(tripID: trip.id, change: .setTravelDetails(values: first, expected: [:]))
        _ = try secondStore.applyMemoryChange(tripID: trip.id, change: .setTravelDetails(values: second, expected: [:]))

        let savedA = try FlightTrackingTrip.read(tripID: trip.id, databaseURL: accountA)
        let savedB = try FlightTrackingTrip.read(tripID: trip.id, databaseURL: accountB)
        XCTAssertEqual(savedA?.query.number, "KE765")
        XCTAssertEqual(savedB?.query.number, "KE767")
        XCTAssertEqual(savedB?.query.date, "2026-11-29")
        _ = try secondStore.applyMemoryChange(tripID: trip.id, change: .setTravelDetails(values: first, expected: second))
        XCTAssertEqual(try FlightTrackingTrip.read(tripID: trip.id, databaseURL: accountB), savedA)
        try secondStore.delete(id: trip.id)
        XCTAssertNil(try FlightTrackingTrip.read(tripID: trip.id, databaseURL: accountB))
        XCTAssertEqual(try FlightTrackingTrip.read(tripID: trip.id, databaseURL: accountA), savedA)
    }

    private func response(_ fields: String, timestamp: String = "2026-11-27T09:00:00.123Z",
                          status: String = "scheduled", cancelled: Bool = false, diverted: Bool = false) throws -> FlightStatus {
        let json = """
        {"number":"KE765","date":"2026-11-28","status":"\(status)",\(fields)
        "cancelled":\(cancelled),"diverted":\(diverted),"updatedAt":"\(timestamp)"}
        """
        return try FlightStatus.decodeResponse(Data(json.utf8), httpStatus: 200)
    }
}
