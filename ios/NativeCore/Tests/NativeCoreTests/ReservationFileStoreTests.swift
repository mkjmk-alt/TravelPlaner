import Foundation
import XCTest
@testable import NativeCore

final class ReservationFileStoreTests: XCTestCase {
    func testFilesSurviveReopeningAndStayScopedToTripItemAndAccount() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("호텔 바우처.pdf")
        let pdf = Data("%PDF-1.4".utf8)
        try pdf.write(to: source)

        let root = directory.appendingPathComponent("account-one")
        let store = ReservationFileStore(root: root)
        let tripID = "trip/with/slashes"
        let item = ItemKey.string("74")
        let first = try await store.add(source, tripID: tripID, item: item)
        let second = try await store.add(source, tripID: tripID, item: item)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.name, "호텔 바우처.pdf")
        try FileManager.default.removeItem(at: source)

        let reopened = ReservationFileStore(root: root)
        let saved = try await reopened.files(tripID: tripID, item: item)
        XCTAssertEqual(Set(saved.map(\.id)), [first.id, second.id])
        XCTAssertEqual(try Data(contentsOf: first.url), pdf)
        let otherItem = try await reopened.files(tripID: tripID, item: .integer(74))
        let otherTrip = try await reopened.files(tripID: "other", item: item)
        let otherAccount = try await ReservationFileStore(root: directory.appendingPathComponent("account-two"))
            .files(tripID: tripID, item: item)
        XCTAssertTrue(otherItem.isEmpty)
        XCTAssertTrue(otherTrip.isEmpty)
        XCTAssertTrue(otherAccount.isEmpty)

        try await reopened.remove(id: first.id, tripID: tripID, item: item)
        let remaining = try await reopened.files(tripID: tripID, item: item)
        XCTAssertEqual(remaining.map(\.id), [second.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        try await reopened.removeFiles(tripID: tripID)
        let afterRemovingTrip = try await reopened.files(tripID: tripID, item: item)
        XCTAssertTrue(afterRemovingTrip.isEmpty)
    }

    func testUnsupportedAndOversizedFilesAreNeverListed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReservationFileStore(root: directory.appendingPathComponent("files"))
        let text = directory.appendingPathComponent("ticket.txt")
        try Data("text".utf8).write(to: text)
        let oversized = directory.appendingPathComponent("oversized.pdf")
        try Data("%PDF-1.4".utf8).write(to: oversized)
        let file = try FileHandle(forWritingTo: oversized)
        try file.truncate(atOffset: UInt64(ReservationFileStore.maxFileBytes + 1))
        try file.close()

        let item = ItemKey.integer(1)
        do {
            try await store.add(text, tripID: "trip", item: item)
            XCTFail("Expected an unsupported file error")
        } catch ReservationFileStore.ImportError.unsupported {}
        do {
            try await store.add(oversized, tripID: "trip", item: item)
            XCTFail("Expected a file size error")
        } catch ReservationFileStore.ImportError.tooLarge {}
        let saved = try await store.files(tripID: "trip", item: item)
        XCTAssertTrue(saved.isEmpty)
    }
}
