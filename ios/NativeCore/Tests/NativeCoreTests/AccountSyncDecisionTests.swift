import XCTest
@testable import NativeCore

final class AccountSyncDecisionTests: XCTestCase {
    func testLegacyGoogleRecoverySkipsKnownAndAmbiguousPlaces() throws {
        let missing: [String: Any] = ["googlePlaceId": " missing ", "memo": "원본 메모", "extra": ["keep": true]]
        let rows: [[String: Any]] = [
            missing, missing,
            ["googlePlaceId": "known"], ["googlePlaceId": "tombstone"], ["googlePlaceId": "remote"],
            ["googlePlaceId": "local"], ["googlePlaceId": "existingLegacy"],
            ["id": "older-id", "googlePlaceId": "existingLegacy"],
            ["googlePlaceId": "addressMatch"], ["loc": "부산", "googlePlaceId": "addressMatch"],
            ["googlePlaceId": "alreadyHasID"], ["id": "alreadyHasID"],
            ["googlePlaceId": "conflicting", "memo": "A"], ["googlePlaceId": "conflicting", "memo": "B"],
            ["id": "old"], ["place_id": "oldMapID"], ["location": "서울"],
            ["googlePlaceId": false], ["googlePlaceId": String(repeating: "g", count: 201)]
        ]
        var excluded: Set<String> = ["known", "tombstone"]
        excluded.formUnion(PlacePresentation.googlePlaceIDs(in: ["id": "anotherRemoteID", "place_id": "remote"]))
        excluded.formUnion(PlacePresentation.googlePlaceIDs(in: ["id": "anotherLocalID", "googlePlaceId": "primary", "placeId": "local"]))
        let recovered = SavedPlaceDocument.legacyGoogleRecoveryPayloads(rows, userID: "user", excluding: excluded)
        XCTAssertEqual(recovered.count, 1)
        let payload = try XCTUnwrap(recovered.first)
        XCTAssertEqual(payload["id"] as? String, "missing")
        XCTAssertEqual(try jsonValue(payload), try jsonValue(missing.merging(["id": "missing"]) { _, id in id }))
        // A prior partial run may have created its server row before the baseline was written.
        excluded.insert("missing")
        XCTAssertTrue(SavedPlaceDocument.legacyGoogleRecoveryPayloads(rows, userID: "user", excluding: excluded).isEmpty)
    }

    func testUnchangedAppCopyDownloadsWebUpdate() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "base", remote: "web",
                                                        revision: 5, baselineHash: "base", baselineRevision: 4), .download)
    }

    func testUnchangedWebCopyReceivesAppUpdate() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "app", remote: "base",
                                                        revision: 4, baselineHash: "base", baselineRevision: 4), .upload)
    }

    func testBothChangedCopiesRequireReview() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "app", remote: "web",
                                                        revision: 5, baselineHash: "base", baselineRevision: 4), .review)
    }

    func testEqualContentEstablishesBaselineEvenWithoutHistory() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "same", remote: "same",
                                                        revision: 5, baselineHash: nil, baselineRevision: nil), .matched)
    }
}
