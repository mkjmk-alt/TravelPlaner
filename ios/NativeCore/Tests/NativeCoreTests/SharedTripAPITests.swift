import XCTest
@testable import NativeCore

private final class ShareFixtureProtocol: URLProtocol {
    static var response: (URLRequest) throws -> (Int, [String: Any]) = { _ in throw URLError(.badURL) }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, payload) = try Self.response(request)
            let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: payload))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}

    static func body(of request: URLRequest) throws -> Data {
        if let data = request.httpBody { return data }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return data }
            guard count > 0 else { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            data.append(buffer, count: count)
        }
    }
}

final class SharedTripAPITests: XCTestCase {
    private let id = UUID()
    private let origin = URL(string: "https://trip.invalid/")!
    private func api() throws -> SharedTripAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareFixtureProtocol.self]
        return try SharedTripAPI(baseURL: origin, session: URLSession(configuration: config))
    }

    func testParsesOnlyCodeOrTrustedShareLink() throws {
        let api = try api()
        XCTAssertEqual(try api.code(" \(id) "), id)
        XCTAssertEqual(try api.code(api.publicLink(id).absoluteString), id)
        for value in ["https://elsewhere.invalid/?share=\(id)", "https://trip.invalid:8443/?share=\(id)",
                      "http://trip.invalid/?share=\(id)", "https://user@trip.invalid/?share=\(id)", "wrong"] {
            XCTAssertThrowsError(try api.code(value))
        }
    }

    func testPublishSendsOnlyItineraryAndKeepsOwnerTokenOutOfLink() async throws {
        let api = try api()
        let trip = try TripDocument.create(draft: .init(name: "Trip", country: "KR", startDate: "2026-12-01", endDate: "2026-12-01"))
        var raw = trip.raw
        raw["journalEntries"] = [["text": "private-journal"]]
        raw["sharedManagementToken"] = "old-secret"
        raw["id"] = "shared-71587974-59bc-48c3-a3d0-5be1e5d60b67"
        raw["itinerary"] = [["day": 1, "items": [["id": "p", "name": "Seoul", "loc": "Station", "memo": "private-note"]]]]
        let document = try TripDocument(data: JSONSerialization.data(withJSONObject: raw))
        let id = self.id
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.url?.path, "/api/shared-trips")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-session")
            let body = try ShareFixtureProtocol.body(of: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: [String: Any]])
            let snapshot = try XCTUnwrap(json["trip_data"])
            XCTAssertEqual(snapshot["shareMode"] as? String, "readOnly")
            XCTAssertNil(snapshot["expenses"])
            XCTAssertNil(snapshot["id"])
            let text = String(decoding: body, as: UTF8.self)
            for omit in ["old-secret", "private-note", "private-journal", "budgetSettings"] { XCTAssertFalse(text.contains(omit)) }
            XCTAssertTrue(text.contains("Station"))
            return (201, ["trip": ["id": id.uuidString, "trip_data": snapshot], "management_token": "fixture-owner"])
        }
        let receipt = try await api.create(document, accessToken: "fixture-session")
        XCTAssertEqual(receipt.managementToken, "fixture-owner")
        XCTAssertFalse(api.publicLink(receipt.id).absoluteString.contains(receipt.managementToken))
        XCTAssertEqual(document.raw["sharedManagementToken"] as? String, "old-secret")
    }

    func testJoinUsesCredentialFreeReadAndAcceptsOlderWebItineraries() async throws {
        let id = self.id
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "x-travelplaner-management-token"))
            XCTAssertEqual(request.url?.query, "id=" + id.uuidString.lowercased())
            return (200, ["trip": ["id": id.uuidString, "trip_data": ["name": "Legacy", "itinerary": [
                ["day": 1, "items": [["id": 17, "name": "Market", "time": "12:00"]]]
            ]]]])
        }
        let opened = try await api().open(id)
        XCTAssertEqual(opened.days.first?.first?.name, "Market")
        XCTAssertEqual(opened.dates, "")
    }

    func testSharedPlacesResolveMissingLabelsWithoutReplacingStoredFields() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = self.id.uuidString
        let placeholder = PlaceDraft.mapSelectionName
        ShareFixtureProtocol.response = { _ in
            (200, ["trip": ["id": id, "trip_data": ["name": "Shared", "itinerary": [["day": 1, "items": [
                ["id": 1, "name": placeholder, "placeId": "hall", "time": "09:00"],
                ["id": 2, "name": placeholder, "googlePlaceId": "hall", "displayName": "우리 모임", "loc": "직접 입력한 주소"],
                ["id": 3, "name": "직접 등록한 장소"]
            ]]], "reserveItems": [["id": 4, "name": placeholder, "placeId": "museum"]]]]])
        }
        let shared = try await api().open(self.id)
        let coordinate = try Coordinate(latitude: 37.57, longitude: 126.98)
        let detail = ResolvedPlace(placeID: "hall", coordinate: coordinate, displayName: "세종문화회관",
                                   address: "서울 종로구 세종대로 175", attribution: [], fetchedAt: now)
        XCTAssertEqual(shared.placeReferenceIDs, ["hall", "museum"])
        let places = shared.placePresentations(in: .day(1), resolved: ["hall": detail], now: now)
        XCTAssertEqual(places.map(\.name), ["세종문화회관", "우리 모임", "직접 등록한 장소"])
        XCTAssertEqual(places.map(\.address), ["서울 종로구 세종대로 175", "직접 입력한 주소", ""])
        XCTAssertEqual(shared.days[0][0].name, placeholder)
        XCTAssertEqual(shared.days[0][0].loc, "")
        XCTAssertEqual(shared.days[0][0].time, "09:00")
        XCTAssertEqual(shared.placePresentations(in: .day(1), resolved: ["hall": detail],
                                                 now: now.addingTimeInterval(300)).first?.name, placeholder)
        XCTAssertEqual(shared.placePresentations(in: .reserve, resolved: [:], now: now).first?.name, placeholder)
    }

    func testCollaborativeEditUsesLoadedVersionAndPreservesUnknownFields() async throws {
        let id = self.id.uuidString
        let service = try api()
        let version = "2026-12-05T01:00:00.123456+00:00"
        let raw: [String: Any] = ["name": "Web", "shareMode": "collaborative", "futureField": "preserved",
                                  "itinerary": [["day": 1, "items": [["id": 17, "name": "Station", "futureField": "kept"]]]]]
        ShareFixtureProtocol.response = { _ in
            (200, ["trip": ["id": id, "updated_at": version, "trip_data": raw]])
        }
        let original = try await service.open(self.id)
        XCTAssertTrue(original.canEdit)
        XCTAssertEqual(original.itemKeys(in: .day(1)), [.integer(17)])
        let change = ScheduleChange.edit(section: .day(1), key: .integer(17), draft: .init(name: "Station", time: "16:10"))
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: ShareFixtureProtocol.body(of: request)) as? [String: Any])
            XCTAssertEqual(payload["expected_updated_at"] as? String, version)
            let trip = try XCTUnwrap(payload["trip_data"] as? [String: Any])
            XCTAssertEqual(trip["futureField"] as? String, "preserved")
            let days = try XCTUnwrap(trip["itinerary"] as? [[String: Any]])
            let items = try XCTUnwrap(days.first?["items"] as? [[String: Any]])
            XCTAssertEqual(items.first?["futureField"] as? String, "kept")
            return (200, ["trip": ["id": id, "updated_at": "2026-12-05T01:01:00Z", "trip_data": trip]])
        }
        let edited = try await service.apply(change, to: original)
        XCTAssertEqual(edited.days[0][0].time, "16:10")
        ShareFixtureProtocol.response = { _ in (409, ["error": ["message": "공유 일정 변경"]]) }
        do { _ = try await service.apply(change, to: original); XCTFail("overwrote a concurrent edit") }
        catch ShareAPIError.rejected(409, let detail) { XCTAssertEqual(detail, "공유 일정 변경") }
    }

    func testLegacyPrivateNotesAndDraftsAreNotShownOrResentWhenEditing() async throws {
        let id = self.id.uuidString
        let service = try api()
        let item: [String: Any] = [
            "id": 17, "name": "Station", "memo": "private-legacy", "menuURL": "private-url",
            "reservationNumber": "private-code", "reservationUrl": "private-link",
            "imageDataUrl": "private-photo", "menuUrl": "private-menu", "desc": "private-description"
        ]
        let raw: [String: Any] = [
            "name": "Shared", "shareMode": "collaborative", "sharedDraft": ["actor": "private-actor"],
            "expenses": [["memo": "private-money"]], "journalEntries": [["body": "private-journal"]],
            "travelDetails": ["flightNumber": "private-flight"], "sharedManagementToken": "private-token",
            "itinerary": [["day": 1, "items": [item]]], "reserveItems": [["id": 19, "name": "Next", "memo": "private-extra"]]
        ]
        ShareFixtureProtocol.response = { _ in
            (200, ["trip": ["id": id, "updated_at": "2026-12-05T01:00:00Z", "trip_data": raw]])
        }
        let original = try await service.open(self.id)
        XCTAssertEqual(original.days[0][0].memo, "")
        XCTAssertEqual(original.reserve[0].memo, "")
        ShareFixtureProtocol.response = { request in
            let body = try ShareFixtureProtocol.body(of: request)
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("private-"))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let trip = try XCTUnwrap(payload["trip_data"] as? [String: Any])
            return (200, ["trip": ["id": id, "updated_at": "2026-12-05T01:01:00Z", "trip_data": trip]])
        }
        let change = ScheduleChange.edit(section: .day(1), key: .integer(17),
                                         draft: .init(name: "Park", time: "13:00", memo: "private-new"))
        let edited = try await service.apply(change, to: original)
        XCTAssertEqual(edited.days[0][0].name, "Park")
        XCTAssertEqual(edited.days[0][0].memo, "")
    }

    func testReadOnlyShareRejectsEditsBeforeAnyWrite() async throws {
        let id = self.id.uuidString
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, ["trip": ["id": id, "updated_at": "2026-12-05T01:00:00Z",
                                    "trip_data": ["name": "Read only", "shareMode": "readOnly",
                                                  "itinerary": [["day": 1, "items": []]]]]])
        }
        let service = try api()
        let itinerary = try await service.open(self.id)
        XCTAssertFalse(itinerary.canEdit)
        do {
            _ = try await service.apply(.add(section: .day(1), id: UUID().uuidString, draft: .init(name: "New")), to: itinerary)
            XCTFail("edited a read-only share")
        } catch ShareAPIError.readOnly {}
    }

    func testJoinRefusesUnexpectedTripAndMissingShare() async throws {
        ShareFixtureProtocol.response = { _ in (200, ["trip": ["id": UUID().uuidString, "trip_data": [:]]]) }
        do { _ = try await api().open(id); XCTFail("accepted another share") } catch ShareAPIError.invalidResponse {}
        ShareFixtureProtocol.response = { _ in (404, ["error": ["message": "공유 해제됨"]]) }
        do { _ = try await api().open(id); XCTFail("opened absent share") }
        catch ShareAPIError.rejected(let status, let message) {
            XCTAssertEqual(status, 404)
            XCTAssertEqual(message, "공유 해제됨")
        }
    }

    func testRevocationSendsOwnerTokenOnlyInHeaderAndChecksReceiptID() async throws {
        let receipt = ShareReceipt(id: id, managementToken: "owner-secret")
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-travelplaner-management-token"), "owner-secret")
            XCTAssertFalse(request.url!.absoluteString.contains("owner-secret"))
            XCTAssertNil(request.httpBody)
            return (200, ["deleted": true, "id": UUID().uuidString])
        }
        do { try await api().revoke(receipt); XCTFail("accepted wrong receipt") } catch ShareAPIError.invalidResponse {}
        ShareFixtureProtocol.response = { _ in (200, ["deleted": true, "id": receipt.id.uuidString]) }
        try await api().revoke(receipt)
    }

    func testDeletionRequiresBearerAndExplicitSuccessFromAccountEndpoint() async throws {
        ShareFixtureProtocol.response = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.absoluteString, "https://trip.invalid/api/account")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-only")
            XCTAssertNil(request.httpBody)
            return (200, ["deleted": true])
        }
        try await api().deleteAccount(accessToken: "fixture-only")
        for body: [String: Any] in [[:], ["deleted": false], ["deleted": 1]] {
            ShareFixtureProtocol.response = { _ in (200, body) }
            do { try await api().deleteAccount(accessToken: "fixture-only"); XCTFail("accepted ambiguous deletion") }
            catch ShareAPIError.invalidResponse {}
        }
        ShareFixtureProtocol.response = { _ in (401, ["error": ["message": "expired"]]) }
        do { try await api().deleteAccount(accessToken: "fixture-only"); XCTFail("accepted expired session") }
        catch ShareAPIError.rejected(401, _) {}
    }
}
