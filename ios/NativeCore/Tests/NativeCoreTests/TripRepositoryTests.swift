import XCTest
@testable import NativeCore

final class TripRepositoryTests: XCTestCase {
    func testDiskDatabaseSurvivesReopeningAndUpdate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.sqlite")
        let trip = try TripDocument.create(draft: .init(name: "종료 후 보존", country: "일본", startDate: "2026-10-10", endDate: "2026-10-11"))
        do {
            let store = try TripRepository(url: url)
            try store.save(trip)
            XCTAssertEqual(try store.list().map(\.id), [trip.id])
        }
        do {
            let store = try TripRepository(url: url)
            let loaded = try XCTUnwrap(store.list().first)
            XCTAssertEqual(loaded.name, "종료 후 보존")
            try store.save(loaded.edited(draft: .init(name: "수정 후 보존", country: "일본", startDate: "2026-10-10", endDate: "2026-10-11")))
        }
        let reopened = try TripRepository(url: url)
        XCTAssertEqual(try reopened.list().count, 1)
        XCTAssertEqual(try reopened.list().first?.name, "수정 후 보존")
        try reopened.delete(id: trip.id)
        XCTAssertTrue(try reopened.list().isEmpty)
    }

    func testUnwritableLocationReportsFailure() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not a directory".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try TripRepository(url: file.appendingPathComponent("db.sqlite")))
        XCTAssertEqual(try Data(contentsOf: file), Data("not a directory".utf8))
    }

    func testExpenseMutationRoundTripsAndPreservesUneditedTripFields() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let trip = try TripDocument.create(draft: .init(name: "정산 보존", country: "일본", startDate: "2026-10-10", endDate: "2026-10-11"))
        let store = try TripRepository(url: folder.appendingPathComponent("test.sqlite"))
        try store.save(trip)
        let saved = try store.upsertExpense(tripID: trip.id, expenseID: "expense-1", fields: [
            "amount": 1200, "currency": "JPY", "amountKRW": 10800, "category": "food",
            "payerId": "self", "participantIds": ["self"], "futureExpenseField": "keep"
        ])
        let expense = try XCTUnwrap((saved.raw["expenses"] as? [[String: Any]])?.first)
        XCTAssertEqual(expense["futureExpenseField"] as? String, "keep")
        XCTAssertEqual(saved.raw["futureField"] as? String, trip.raw["futureField"] as? String)
        let reopened = try TripRepository(url: folder.appendingPathComponent("test.sqlite"))
        XCTAssertEqual((try reopened.list().first?.raw["expenses"] as? [[String: Any]])?.count, 1)
        try reopened.deleteExpense(tripID: trip.id, expenseID: "expense-1")
        XCTAssertTrue((try reopened.list().first?.raw["expenses"] as? [[String: Any]] ?? []).isEmpty)
    }

    func testCashBalanceUsesWalletFundingAndOnlyExpensesPaidInThatCurrency() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try TripRepository(url: folder.appendingPathComponent("wallet.sqlite"))
        let trip = try TripDocument.create(draft: .init(name: "현금 정산", country: "일본", startDate: "2026-10-10", endDate: "2026-10-11"))
        try store.save(trip)
        let legacy = try store.updateBudgetSettings(tripID: trip.id, values: ["cashLedgers": ["JPY": ["initial": "10000", "additional": 2000, "actualRemaining": ""]]])
        let settings = try XCTUnwrap(legacy.raw["budgetSettings"] as? [String: Any])
        let legacyWallets = CashReconciliation.wallets(settings: settings, defaultCurrency: trip.travelCurrency)
        let legacyBalance = CashReconciliation.balance(currency: "JPY", wallets: legacyWallets, expenses: [])
        XCTAssertEqual(legacyBalance.expected, 12000)
        XCTAssertNil(legacyBalance.difference)

        let wallets: [[String: Any]] = [
            ["id": "JPY", "currency": "JPY", "initial": 10000, "additional": 2000, "actualRemaining": 9000],
            ["id": "JPY-2", "currency": "JPY", "initial": 500, "actualRemaining": 0],
            ["id": "USD", "currency": "USD", "initial": 100, "actualRemaining": ""]
        ]
        _ = try store.updateBudgetSettings(tripID: trip.id, values: ["cashWallets": wallets])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "card", fields: ["currency": "JPY", "amount": 300, "paymentMethod": "card"])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "transfer", fields: ["currency": "JPY", "amount": 500, "paymentMethod": "transfer"])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "unknown", fields: ["currency": "JPY", "amount": 100])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "usd", fields: ["currency": "USD", "amount": "0.10", "paymentMethod": "cash"])
        let saved = try store.upsertExpense(tripID: trip.id, expenseID: "cash", fields: ["currency": "JPY", "amount": 3500, "amountKRW": 35000, "paymentMethod": "cash"])
        let savedSettings = try XCTUnwrap(saved.raw["budgetSettings"] as? [String: Any])
        let savedWallets = CashReconciliation.wallets(settings: savedSettings, defaultCurrency: saved.travelCurrency)
        let savedExpenses = try XCTUnwrap(saved.raw["expenses"] as? [[String: Any]])
        let jpy = CashReconciliation.balance(currency: "JPY", wallets: savedWallets, expenses: savedExpenses)
        let usd = CashReconciliation.balance(currency: "USD", wallets: savedWallets, expenses: savedExpenses)
        XCTAssertEqual(jpy.walletCount, 2)
        XCTAssertEqual(jpy.spent, 3500)
        XCTAssertEqual(jpy.expected, 9000)
        XCTAssertEqual(jpy.difference, 0)
        XCTAssertEqual(usd.expected, Decimal(string: "99.90"))
        XCTAssertNil(usd.difference)

        let edited = try store.upsertExpense(tripID: trip.id, expenseID: "cash", fields: ["paymentMethod": "card"])
        let editedExpenses = try XCTUnwrap(edited.raw["expenses"] as? [[String: Any]])
        XCTAssertEqual(CashReconciliation.balance(currency: "JPY", wallets: savedWallets, expenses: editedExpenses).expected, 12500)
        try store.deleteExpense(tripID: trip.id, expenseID: "usd")
        let reloaded = try XCTUnwrap(store.list().first?.raw["expenses"] as? [[String: Any]])
        XCTAssertEqual(CashReconciliation.balance(currency: "USD", wallets: savedWallets, expenses: reloaded).expected, 100)
    }

    func testExpenseUndoPreservesOtherTripFieldsAndRejectsNewerExpenses() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try TripRepository(url: folder.appendingPathComponent("expenses.sqlite"))
        let trip = try TripDocument.create(draft: .init(name: "지출 순서", country: "일본", startDate: "2026-10-10", endDate: "2026-10-11"))
        try store.save(trip)

        let prep = try store.changeExpenses(tripID: trip.id, change: .upsert(.integer(7), fields: ["day": 0, "desc": "여행 준비"], insertIfMissing: true))
        let sameDay = try store.changeExpenses(tripID: trip.id, change: .upsert(.string("7"), fields: ["day": "0", "desc": "입장권", "time": "12:30"], insertIfMissing: true))
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "day-one", fields: ["day": 1, "desc": "식사"])
        let moved = try store.changeExpenses(tripID: trip.id, change: .move(.string("7"), offset: -1))
        XCTAssertEqual((moved.trip.raw["expenses"] as? [[String: Any]])?.compactMap { $0["desc"] as? String }, ["입장권", "여행 준비", "식사"])
        XCTAssertNil(try store.changeExpenses(tripID: trip.id, change: .move(.string("day-one"), offset: -1)).undo)

        _ = try store.updateBudgetSettings(tripID: trip.id, values: ["limitKRW": 60000])
        let restored = try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(moved.undo))
        XCTAssertEqual((restored.raw["expenses"] as? [[String: Any]])?.compactMap { $0["desc"] as? String }, ["여행 준비", "입장권", "식사"])
        XCTAssertEqual((restored.raw["budgetSettings"] as? [String: Any])?["limitKRW"] as? Int, 60000)

        let edited = try store.changeExpenses(tripID: trip.id, change: .upsert(.string("7"), fields: ["desc": "예약 변경"], insertIfMissing: false))
        let deleted = try store.changeExpenses(tripID: trip.id, change: .delete(.integer(7)))
        XCTAssertThrowsError(try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(edited.undo))) {
            XCTAssertEqual($0 as? ExpenseChangeError, .staleUndo)
        }
        let recovered = try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(deleted.undo))
        XCTAssertEqual((recovered.raw["expenses"] as? [[String: Any]])?.compactMap { $0["desc"] as? String }, ["여행 준비", "예약 변경", "식사"])
        let revertedEdit = try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(edited.undo))
        XCTAssertEqual((revertedEdit.raw["expenses"] as? [[String: Any]])?[1]["time"] as? String, "12:30")

        let withoutLast = try store.changeExpenses(tripID: trip.id, change: .delete(.string("day-one")))
        XCTAssertNotNil(withoutLast.undo)
        let removedSecond = try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(sameDay.undo))
        XCTAssertEqual((removedSecond.raw["expenses"] as? [[String: Any]])?.count, 1)
        XCTAssertTrue((try store.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(prep.undo)).raw["expenses"] as? [[String: Any]] ?? []).isEmpty)
    }

    func testPreparationExpenseMovesWithinItsLabel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try TripRepository(url: folder.appendingPathComponent("expenses.sqlite"))
        let trip = try TripDocument.create(draft: .init(name: "여행", country: "일본", startDate: "2026-11-28", endDate: "2026-11-29"))
        try store.save(trip)
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "outbound", fields: ["day": 0, "preTripExpenseLabel": "항공비"])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "hotel", fields: ["day": 0, "preTripExpenseLabel": "숙박비"])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "return", fields: ["day": 0, "preTripExpenseLabel": "항공비"])
        _ = try store.upsertExpense(tripID: trip.id, expenseID: "pass", fields: ["day": 0])

        let moved = try store.changeExpenses(tripID: trip.id, change: .move(.string("return"), offset: -1))
        let rows = try XCTUnwrap(moved.trip.raw["expenses"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["return", "hotel", "outbound", "pass"])
        XCTAssertNil(try store.changeExpenses(tripID: trip.id, change: .move(.string("hotel"), offset: 1)).undo)
        XCTAssertNil(try store.changeExpenses(tripID: trip.id, change: .move(.string("pass"), offset: -1)).undo)
    }

    func testExpenseSplitSeparatesPayerFromParticipantsAndCanBeUndone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repo = try TripRepository(url: folder.appendingPathComponent("expenses.sqlite"))
        let trip = try TripDocument.create(draft: .init(name: "정산", country: "일본", startDate: "2026-11-16", endDate: "2026-11-17"))
        try repo.save(trip)
        _ = try repo.updateSettlementParticipants(tripID: trip.id, participants: [
            ["id": "self", "name": "나"], ["id": "alex", "name": "Alex"]
        ])
        _ = try repo.upsertExpense(tripID: trip.id, expenseID: "meal", fields: [
            "amount": 1200, "amountKRW": 1200, "payerId": "self",
            "participantIds": ["self", "alex"], "memo": "keep"
        ])

        let key = ItemKey.string("meal")
        _ = try repo.changeExpenses(tripID: trip.id, change: .updateSplit(key, .selectPayer("alex")))
        let update = try repo.changeExpenses(tripID: trip.id, change: .updateSplit(key, .toggleParticipant("alex")))
        let people = TripExpense.settlementParticipants(in: update.trip)
        let rows = try XCTUnwrap(update.trip.raw["expenses"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["memo"] as? String, "keep")
        XCTAssertEqual(row["amount"] as? Int, 1200)
        let split = TripExpense.split(in: row, participants: people)
        XCTAssertEqual(split.payerID, "alex")
        XCTAssertEqual(split.participantIDs, ["self"])
        XCTAssertEqual(split.shares(amountKRW: 1200), ["self": 1200])

        XCTAssertNil(try repo.changeExpenses(tripID: trip.id, change: .updateSplit(key, .toggleParticipant("self"))).undo)
        XCTAssertThrowsError(try repo.changeExpenses(tripID: trip.id, change: .updateSplit(key, .selectPayer("removed"))))
        let restored = try repo.undoExpenseChange(tripID: trip.id, undo: XCTUnwrap(update.undo))
        let restoredRows = try XCTUnwrap(restored.raw["expenses"] as? [[String: Any]])
        XCTAssertEqual(TripExpense.split(in: restoredRows[0], participants: people).participantIDs, ["self", "alex"])
    }
}
