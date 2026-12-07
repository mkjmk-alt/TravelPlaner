import Foundation
import XCTest
@testable import NativeCore

final class PortableTripMediaTests: XCTestCase {
    private func stores() throws -> (URL, ReservationFileStore, TravelMediaStore, TripRepository) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let photos = try TravelMediaStore(root: root.appendingPathComponent("album"))
        let files = ReservationFileStore(root: root.appendingPathComponent("files"))
        return (root, files, photos, try TripRepository(url: root.appendingPathComponent("trips.sqlite")))
    }

    func testWebExportRestoresPrivateFilesAndReexportsExactBytesAndTypedLinks() async throws {
        let (root, files, photos, repo) = try stores()
        let original = try contractBytes("portable-media-web.json")
        let candidate = try TripBackup.decode(original)
        let preview = try repo.prepareImport(candidate)
        let outcome = try await files.importBackup(preview, decision: .confirmNew, repository: repo, photos: photos)
        let reopened = try TripRepository(url: root.appendingPathComponent("trips.sqlite"))
        let trip = try XCTUnwrap(reopened.list().first)
        XCTAssertEqual(outcome.tripID, trip.id)
        XCTAssertNil(trip.raw["reservationAttachments"])
        XCTAssertEqual(try reopened.receiptSource(hash: candidate.sourceHash), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("trips.sqlite.media-originals").appendingPathComponent(candidate.sourceHash).path))
        let entry = try XCTUnwrap((trip.raw["journalEntries"] as? [[String: Any]])?.first)
        XCTAssertNil(entry["imageDataUrl"])
        let name = try XCTUnwrap(entry["imageFileName"] as? String)
        let image = try photos.read(photos.reference(tripID: trip.id, fileName: name))
        XCTAssertEqual(TripBackup.hash(image), "431ced6916a2a21a156e38701afe55bbd7f88969fbbfc56d7fe099d47f265460")
        let day = try await files.files(tripID: trip.id, item: .integer(1))
        let reserve = try await files.files(tripID: trip.id, item: .string("1"))
        XCTAssertEqual(day.map(\.name), ["성 입장권.pdf"])
        XCTAssertEqual(reserve.map(\.name), ["호텔.png"])
        let png = try XCTUnwrap(reserve.first)
        XCTAssertEqual(try Data(contentsOf: png.url), image)
        let sync = try jsonValue(MemoryBackup.syncTrip(trip.raw))
        let syncText = String(decoding: sync, as: UTF8.self)
        for value in [name, "imageFileName", "imageDataUrl", "base64", "예약 파일", "성 입장권.pdf"] {
            XCTAssertFalse(syncText.contains(value))
        }
        let exported = try await files.portableBackup(trip, photos: photos)
        let exportedFields = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let sourceFields = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        for key in Set(exportedFields.keys).union(sourceFields.keys).sorted() {
            let exportedValue = try jsonValue([exportedFields[key] ?? NSNull()])
            let sourceValue = try jsonValue([sourceFields[key] ?? NSNull()])
            XCTAssertEqual(String(decoding: exportedValue, as: UTF8.self),
                           String(decoding: sourceValue, as: UTF8.self), "Backup field changed: \(key)")
        }
    }

    func testConflictUsesNewTripAndReplayRepairsOnlyMissingMedia() async throws {
        let (_, files, photos, repo) = try stores()
        let candidate = try TripBackup.decode(contractBytes("portable-media-web.json"))
        try repo.save(candidate.trip.edited(draft: .init(name: "기존 여행", country: "", startDate: "2026-10-10", endDate: "2026-10-10")))
        let preview = try repo.prepareImport(candidate)
        XCTAssertEqual(preview.disposition, .conflict)
        let copy = try await files.importBackup(preview, decision: .keepBoth, repository: repo, photos: photos)
        XCTAssertNotEqual(copy.tripID, candidate.trip.id)
        let originalFiles = try await files.files(tripID: candidate.trip.id, item: .integer(1))
        XCTAssertTrue(originalFiles.isEmpty)
        let trip = try XCTUnwrap(repo.list().first { $0.id == copy.tripID })
        let entry = try XCTUnwrap((trip.raw["journalEntries"] as? [[String: Any]])?.first)
        let ref = try photos.reference(tripID: trip.id, fileName: XCTUnwrap(entry["imageFileName"] as? String))
        try photos.remove(ref)
        try await files.removeFiles(tripID: trip.id, item: .integer(1))
        try repo.save(trip.edited(draft: .init(name: "복원 후 수정", country: "", startDate: trip.startDate, endDate: trip.endDate)))
        let repeatImport = try await files.importBackup(repo.prepareImport(candidate), decision: .confirmNew, repository: repo, photos: photos)
        XCTAssertTrue(repeatImport.alreadyImported)
        let restored = try XCTUnwrap(repo.list().first { $0.id == trip.id })
        XCTAssertEqual(restored.name, "복원 후 수정")
        let day = try await files.files(tripID: trip.id, item: .integer(1))
        let reserve = try await files.files(tripID: trip.id, item: .string("1"))
        XCTAssertEqual(day.count, 1)
        XCTAssertEqual(reserve.count, 1)
        _ = try await files.portableBackup(restored, photos: photos)
    }

    func testFailedReceiptAndUnsafeFilenameLeaveNoMediaOrTrip() async throws {
        let (root, files, photos, repo) = try stores()
        let good = try TripBackup.decode(contractBytes("portable-media-web.json"))
        var raw = good.trip.raw
        var attachments = try XCTUnwrap(raw["reservationAttachments"] as? [[String: Any]])
        attachments[1]["name"] = "../outside.png"
        raw["reservationAttachments"] = attachments
        let bad = try TripBackup.decode(jsonValue(raw))
        for candidate in [bad, good] {
            if candidate.sourceHash == good.sourceHash { repo.beforeReceiptWrite = { throw BackupError.stale } }
            do {
                _ = try await files.importBackup(repo.prepareImport(candidate), decision: .confirmNew, repository: repo, photos: photos)
                XCTFail("Expected import failure")
            } catch {}
            XCTAssertTrue(try repo.list().isEmpty)
            XCTAssertNil(try repo.receiptSource(hash: candidate.sourceHash))
            for owner in [ItemKey.integer(1), .string("1")] {
                let remaining = try await files.files(tripID: candidate.trip.id, item: owner)
                XCTAssertTrue(remaining.isEmpty)
            }
            let album = try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent("album").path)
            XCTAssertFalse(album.contains { $0.hasSuffix(".png") })
        }
        repo.beforeReceiptWrite = nil
        let retry = try await files.importBackup(repo.prepareImport(good), decision: .confirmNew, repository: repo, photos: photos)
        XCTAssertTrue(retry.created)
    }

    func testLegacyAccountPhotoSurvivesDownloadUploadAndIdenticalBackup() async throws {
        let (_, files, photos, repo) = try stores()
        let candidate = try TripBackup.decode(contractBytes("portable-media-web.json"))
        // First download onto a clean device; the next upload must carry the same account image.
        let incoming = MemoryBackup.syncTrip(candidate.trip.raw)
        let remote = try XCTUnwrap((incoming["journalEntries"] as? [[String: Any]])?.first)
        let url = try XCTUnwrap(remote["imageDataUrl"] as? String)
        let local = try TripDocument(data: jsonValue(incoming))
        try repo.save(local)
        let preview = try repo.prepareImport(candidate)
        XCTAssertEqual(preview.disposition, .identicalExisting)
        _ = try await files.importBackup(preview, decision: .confirmNew, repository: repo, photos: photos)
        let stored = try XCTUnwrap(repo.list().first)
        let uploaded = MemoryBackup.syncTrip(stored.raw)
        let entry = try XCTUnwrap((uploaded["journalEntries"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["imageDataUrl"] as? String, url)
        XCTAssertNil(entry["imageFileName"])

        // Preserve device files by typed entry ID even when the server reorders the album.
        let saved = ["journalEntries": [["id": 1, "imageFileName": "device.png"],
                                        ["id": "1", "imageDataUrl": "previous"]] as [[String: Any]]]
        let changes = ["journalEntries": [["id": "1", "imageDataUrl": url],
                                          ["id": 1, "imageFileName": "foreign.png"]] as [[String: Any]]]
        let refreshed = MemoryBackup.syncTrip(changes, retaining: saved)
        let rows = try XCTUnwrap(refreshed["journalEntries"] as? [[String: Any]])
        XCTAssertEqual(rows[0]["imageDataUrl"] as? String, url)
        XCTAssertNil(rows[0]["imageFileName"])
        XCTAssertEqual(rows[1]["imageFileName"] as? String, "device.png")
        let outbound = try XCTUnwrap(MemoryBackup.syncTrip(refreshed)["journalEntries"] as? [[String: Any]])
        XCTAssertEqual(outbound[0]["imageDataUrl"] as? String, url)
        XCTAssertNil(outbound[1]["imageFileName"])
        XCTAssertNil(outbound[1]["imageDataUrl"])
    }
}
