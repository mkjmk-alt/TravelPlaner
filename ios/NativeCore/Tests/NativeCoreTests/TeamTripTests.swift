import XCTest

@testable import NativeCore

final class TeamTripTests: XCTestCase {
    func testTeamSeedIsScheduleOnly() throws {
        let raw: [String: Any] = [
            "name": "일정", "expenses": [123],
            "itinerary": [["items": [["name": "카페", "memo": "private", "time": "10:30"]]]],
        ]
        let entries = try TeamItem.seed(TripDocument(raw: raw))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.data.time, "10:30")
        XCTAssertEqual(entries.first?.data.day, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(entries), as: UTF8.self).contains("private"))
        var local = raw
        local["localOnly"] = true
        XCTAssertThrowsError(try TeamItem.seed(TripDocument(raw: local)))
    }

    func testRetryKeepsOperationAndExplicitConflictResolutionAdvancesBaseline() throws {
        var a = TeamItem(kind: "place", data: TeamFields(name: "카페", time: "15:00"))
        a.revision = 3
        let edit = TeamWrite(item: a)
        let retry = try JSONDecoder().decode(TeamWrite.self, from: JSONEncoder().encode(edit))
        XCTAssertEqual(retry.operation, edit.operation)
        XCTAssertEqual(retry.revision, 3)
        var other = a
        other.revision = 4
        other.data.time = "14:00"
        let chosen = retry.rebased(on: other)
        XCTAssertEqual(chosen.revision, 4)
        XCTAssertEqual(chosen.item.data.time, "15:00")
        XCTAssertNotEqual(chosen.operation, edit.operation)
        XCTAssertNotEqual(retry.rebased(on: nil).item.id, a.id)
    }

    func testSavedConflictAndRemoteDeletionCannotAutoSend() throws {
        let write = TeamWrite(item: TeamItem(kind: "place", data: TeamFields(name: "카페")))
        for status in ["conflict", "invalid"] {
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(write)) as? [String: Any])
            payload["rejection"] = ["status": status, "current": NSNull()] as [String: Any]
            let blocked = try JSONDecoder().decode(TeamWrite.self, from: JSONSerialization.data(withJSONObject: payload))
            XCTAssertFalse(blocked.canAutoSend)
            XCTAssertTrue(blocked.rebased(on: nil).canAutoSend)
            XCTAssertNotEqual(write.operation, blocked.rebased(on: nil).operation)
        }
    }

    func testOnlyTheLastActionCanBeUndone() throws {
        let data = Data(#"{"status":"ok","undo":{"operation":"abc","name":"호텔"}}"#.utf8)
        let result = try JSONDecoder().decode(TeamResponse.self, from: data)
        XCTAssertEqual(result.undo?.operation, "abc")
        XCTAssertEqual(result.undo?.name, "호텔")
    }

    func testDeniedWriteSurvivesRelaunchWithoutAutoRetry() throws {
        var item = TeamItem(kind: "place", data: TeamFields(name: "카페", time: "20:00"))
        item.revision = 3
        let original = TeamWrite(item: item, remove: true)
        let denied = original.awaitingApproval()
        let recovered = try JSONDecoder().decode(TeamWrite.self, from: JSONEncoder().encode(denied))
        XCTAssertFalse(recovered.canAutoSend)
        let approved = recovered.approved()
        XCTAssertTrue(approved.canAutoSend)
        XCTAssertEqual(approved.operation, original.operation)
        XCTAssertEqual(approved.revision, 3)
        XCTAssertTrue(approved.remove)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(approved),try encoder.encode(original))
    }

    func testAcceptedTripImmediatelyAppearsInAccountListWithoutDuplicatingOnOpen() throws {
        let first = try JSONDecoder().decode(TeamResponse.self, from: Data(#"{"status":"ok","id":"first","name":"원래 여행","role":"owner"}"#.utf8))
        let joined = try JSONDecoder().decode(TeamResponse.self, from: Data(#"{"status":"ok","id":"joined"}"#.utf8))
        let full = try JSONDecoder().decode(TeamResponse.self, from: Data(#"{"status":"ok","id":"joined","name":"오사카","role":"editor"}"#.utf8))
        let saved = joined.updatingList(first.updatingList([]))
        XCTAssertEqual(saved.map(\.id),["joined","first"])
        let refreshed = full.updatingList(saved)
        XCTAssertEqual(refreshed.count,2)
        XCTAssertEqual(refreshed.first?.name,"오사카")
        XCTAssertEqual(refreshed.first?.role,"editor")
        XCTAssertEqual(joined.updatingList(refreshed).first?.name,"오사카")
    }
}
