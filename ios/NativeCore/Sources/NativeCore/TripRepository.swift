import Foundation
import CoreData

public final class TripRepository {
    private let mediaOriginals: URL
    private let context: NSManagedObjectContext
    private static let accessLock = NSRecursiveLock()
    var beforeReceiptWrite: (() throws -> Void)?

    public init(url: URL) throws {
        mediaOriginals = url.appendingPathExtension("media-originals")
        Self.accessLock.lock(); defer { Self.accessLock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try TripStoreModel.migrateIfNeeded(at: url)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: TripStoreModel.current)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: nil)
        context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
    }

    public func list() throws -> [TripDocument] {
        try transaction {
            let request = NSFetchRequest<NSManagedObject>(entityName: "TripRecord")
            request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false), NSSortDescriptor(key: "id", ascending: true)]
            return try context.fetch(request).map { record in
                guard let data = record.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
                return try TripDocument(data: data)
            }
        }
    }

    public func save(_ trip: TripDocument) throws {
        try transaction { try write(trip) }
    }

    public func applyMemoryChange(tripID: String, change: MemoryChange, now: Double = floor(Date().timeIntervalSince1970 * 1000)) throws -> TripDocument {
        try transaction {
            guard let row = try find(tripID), let bytes = row.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            let current = try TripDocument(data: bytes)
            let next = try TripMemory.apply(change, to: current, now: now)
            if try next.encoded() == current.encoded() { return current }
            try write(next)
            guard let saved = try find(tripID)?.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            guard try TripDocument(data: saved).encoded() == next.encoded() else { throw TripError.invalidDocument }
            return try TripDocument(data: saved)
        }
    }

    public func upsertExpense(tripID: String, expenseID: String, fields: [String: Any]) throws -> TripDocument {
        try changeExpenses(tripID: tripID, change: .upsert(.string(expenseID), fields: fields, insertIfMissing: true)).trip
    }

    public func deleteExpense(tripID: String, expenseID: String) throws {
        _ = try changeExpenses(tripID: tripID, change: .delete(.string(expenseID)))
    }

    public func changeExpenses(tripID: String, change: ExpenseChange) throws -> (trip: TripDocument, undo: ExpenseUndo?) {
        try reviseExpenses(tripID: tripID) { rows, _, trip in
            let key: ItemKey
            switch change {
            case .upsert(let id, _, _), .updateSplit(let id, _), .delete(let id), .move(let id, _): key = id
            }
            let indices = rows.indices.filter { index in
                guard let id = rows[index]["id"] else { return false }
                return (try? ItemKey(json: id)) == key
            }
            guard indices.count <= 1 else { throw ExpenseChangeError.missingExpense }
            let index = indices.first
            switch change {
            case .upsert(_, let fields, let insertIfMissing):
                var values = fields
                values.removeValue(forKey: "id")
                if let index {
                    rows[index].merge(values) { _, new in new }
                } else {
                    guard insertIfMissing else { throw ExpenseChangeError.missingExpense }
                    switch key {
                    case .string(let id): values["id"] = id
                    case .integer(let id): values["id"] = id
                    }
                    rows.append(values)
                }
            case .updateSplit(_, let action):
                guard let index else { throw ExpenseChangeError.missingExpense }
                let participants = TripExpense.settlementParticipants(in: trip)
                guard participants.contains(where: { $0.id == action.personID }) else {
                    throw ExpenseChangeError.missingParticipant
                }
                let current = TripExpense.split(in: rows[index], participants: participants)
                let next = current.applying(action)
                guard next != current else { return }
                rows[index].merge(next.storedFields) { _, new in new }
                rows[index]["updatedAt"] = floor(Date().timeIntervalSince1970 * 1000)
            case .delete:
                if let index { rows.remove(at: index) }
            case .move(_, let offset):
                guard let index, offset == -1 || offset == 1 else { return }
                let day = TripExpense.day(rows[index])
                let label = TripExpense.preparationLabel(rows[index])
                let group = rows.indices.filter {
                    TripExpense.day(rows[$0]) == day && TripExpense.preparationLabel(rows[$0]) == label
                }
                guard let position = group.firstIndex(of: index), group.indices.contains(position + offset) else { return }
                rows.swapAt(index, group[position + offset])
            }
        }
    }

    public func undoExpenseChange(tripID: String, undo: ExpenseUndo) throws -> TripDocument {
        try reviseExpenses(tripID: tripID) { rows, current, _ in
            rows = try undo.restore(current: current)
        }.trip
    }

    private func reviseExpenses(
        tripID: String, mutation: (inout [[String: Any]], Data, TripDocument) throws -> Void
    ) throws -> (trip: TripDocument, undo: ExpenseUndo?) {
        try transaction {
            guard let row = try find(tripID), let bytes = row.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            let current = try TripDocument(data: bytes)
            var raw = current.raw
            guard var rows = (raw["expenses"] ?? []) as? [[String: Any]] else { throw TripError.invalidDocument }
            let previous = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
            try mutation(&rows, previous, current)
            let changed = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
            guard previous != changed else { return (current, nil) }

            raw["expenses"] = rows
            raw["updatedAt"] = max(floor(Date().timeIntervalSince1970 * 1000), current.updatedAt + 1)
            let next = try TripDocument(data: JSONSerialization.data(withJSONObject: raw))
            try write(next)
            return (next, ExpenseUndo(previous: previous, changed: changed))
        }
    }

    public func updateBudgetSettings(tripID: String, values: [String: Any]) throws -> TripDocument {
        try transaction {
            guard let row = try find(tripID), let bytes = row.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            var raw = try TripDocument(data: bytes).raw
            var settings = (raw["budgetSettings"] as? [String: Any]) ?? [:]
            values.forEach { settings[$0.key] = $0.value }
            raw["budgetSettings"] = settings
            raw["updatedAt"] = max(floor(Date().timeIntervalSince1970 * 1000), ((raw["updatedAt"] as? NSNumber)?.doubleValue ?? 0) + 1)
            let next = try TripDocument(data: JSONSerialization.data(withJSONObject: raw)); try write(next)
            guard let saved = try find(tripID)?.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            return try TripDocument(data: saved)
        }
    }

    public func updateSettlementParticipants(tripID: String, participants: [[String: Any]]) throws -> TripDocument {
        try transaction {
            guard let row = try find(tripID), let bytes = row.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            var raw = try TripDocument(data: bytes).raw
            raw["settlementParticipants"] = participants
            raw["updatedAt"] = max(floor(Date().timeIntervalSince1970 * 1000), ((raw["updatedAt"] as? NSNumber)?.doubleValue ?? 0) + 1)
            let next = try TripDocument(data: JSONSerialization.data(withJSONObject: raw)); try write(next)
            guard let saved = try find(tripID)?.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            return try TripDocument(data: saved)
        }
    }

    public func delete(id: String) throws {
        try transaction { if let record = try find(id) { context.delete(record) } }
    }

    public func listSavedPlaces() throws -> [SavedPlaceDocument] {
        try transaction {
            let request = NSFetchRequest<NSManagedObject>(entityName: "SavedPlaceRecord")
            request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false), NSSortDescriptor(key: "id", ascending: true)]
            return try context.fetch(request).map(savedDocument)
        }
    }
    public func savePlace(selection: PlaceSelection, draft: PlaceDraft, id: String) throws -> SavedPlaceDocument {
        try transaction {
            let payload = try selection.durablePayload(id: id, draft: draft)
            let sourceKey = try selection.sourceKey(creationID: id)
            if let sameID = try savedRecord(field: "id", value: id) {
                let old = try savedDocument(sameID)
                guard old.sourceKey == sourceKey else { throw PlaceError.conflictingOperation }
                // Same source is already saved: never silently overwrite its user memo.
                return old
            }
            if let duplicate = try savedRecord(field: "sourceKey", value: sourceKey) { return try savedDocument(duplicate) }
            let row = NSEntityDescription.insertNewObject(forEntityName: "SavedPlaceRecord", into: context)
            let now = floor(Date().timeIntervalSince1970 * 1000)
            row.setValue(id, forKey: "id"); row.setValue(sourceKey, forKey: "sourceKey")
            row.setValue(try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), forKey: "payload")
            row.setValue(now, forKey: "createdAt"); row.setValue(now, forKey: "updatedAt")
            return try savedDocument(row)
        }
    }
    public func deleteSavedPlace(id: String) throws {
        try transaction { if let record = try savedRecord(field: "id", value: id) { context.delete(record) } }
    }
    public func applySyncSavedPlace(id: String, payload: [String: Any]?, updatedAt: Double) throws {
        try transaction {
            guard let payload else {
                if let existing = try savedRecord(field: "id", value: id) { context.delete(existing) }
                return
            }
            var durable = payload
            durable["id"] = id
            let sourceKey: String
            if let placeID = durable["placeId"] as? String, !placeID.isEmpty {
                sourceKey = "google:" + placeID
            } else {
                sourceKey = "manual:" + id
            }
            let bytes = try JSONSerialization.data(withJSONObject: durable, options: [.sortedKeys])
            if let existing = try savedRecord(field: "id", value: id) {
                let document = try savedDocument(existing)
                if let duplicate = try savedRecord(field: "sourceKey", value: sourceKey),
                   (duplicate.value(forKey: "id") as? String) != id {
                    throw PlaceError.conflictingOperation
                }
                existing.setValue(sourceKey, forKey: "sourceKey")
                existing.setValue(bytes, forKey: "payload")
                existing.setValue(updatedAt, forKey: "updatedAt")
                if document.id != id { throw TripError.invalidDocument }
                return
            }
            if let duplicate = try savedRecord(field: "sourceKey", value: sourceKey),
               (duplicate.value(forKey: "id") as? String) != id {
                throw PlaceError.conflictingOperation
            }
            let row = NSEntityDescription.insertNewObject(forEntityName: "SavedPlaceRecord", into: context)
            row.setValue(id, forKey: "id")
            row.setValue(sourceKey, forKey: "sourceKey")
            row.setValue(bytes, forKey: "payload")
            row.setValue(updatedAt, forKey: "createdAt")
            row.setValue(updatedAt, forKey: "updatedAt")
        }
    }
    private func savedRecord(field: String, value: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "SavedPlaceRecord")
        request.predicate = NSPredicate(format: "%K == %@", field, value); request.fetchLimit = 1
        return try context.fetch(request).first
    }
    private func savedDocument(_ row: NSManagedObject) throws -> SavedPlaceDocument {
        guard let id = row.value(forKey: "id") as? String, let source = row.value(forKey: "sourceKey") as? String,
              let bytes = row.value(forKey: "payload") as? Data, let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              payload["id"] as? String == id, let created = row.value(forKey: "createdAt") as? Double,
              let updated = row.value(forKey: "updatedAt") as? Double else { throw TripError.invalidDocument }
        return .init(id: id, sourceKey: source, payload: payload, createdAt: created, updatedAt: updated)
    }

    public func applySchedule(tripID: String, change: ScheduleChange) throws -> TripDocument {
        try transaction {
            guard let bytes = try find(tripID)?.value(forKey: "payload") as? Data else { throw ScheduleError.missingItem }
            let next = try TripSchedule.apply(change, to: TripDocument(data: bytes)); try write(next)
            guard let saved = try find(tripID)?.value(forKey: "payload") as? Data, saved == (try next.encoded()) else { throw TripError.invalidDocument }
            return try TripDocument(data: saved)
        }
    }
    public func prepareImport(_ candidate: ImportCandidate) throws -> ImportPreview {
        try transaction { try preview(candidate) }
    }
    public func commitImport(_ expected: ImportPreview, decision: ImportDecision) throws -> ImportOutcome {
        try commitImport(expected, decision: decision, localized: nil)
    }
    func commitImport(_ expected: ImportPreview, decision: ImportDecision, localized: TripDocument?) throws -> ImportOutcome {
        var newOriginal: URL?
        return try transaction(onRollback: { if let newOriginal { try? FileManager.default.removeItem(at: newOriginal) } }) {
            let fresh = try preview(expected.candidate)
            guard fresh.disposition == expected.disposition, fresh.expectedExistingHash == expected.expectedExistingHash,
                  fresh.expectedReceiptHash == expected.expectedReceiptHash else { throw BackupError.stale }
            let disposition = expected.disposition
            if disposition == .alreadyImported {
                guard fresh.targetID == expected.targetID else { throw BackupError.stale }
                if let localized { try write(localized) }
                return .init(tripID: fresh.targetID, created: false, alreadyImported: true)
            }
            guard (disposition == .newTrip || disposition == .identicalExisting) && decision == .confirmNew ||
                    disposition == .conflict && decision == .keepBoth || disposition == .previouslyDeleted && decision == .restoreDeleted else { throw BackupError.decision }
            var raw = expected.candidate.trip.raw
            raw["id"] = expected.targetID
            let trip: TripDocument
            if let localized { trip = localized }
            else if disposition == .identicalExisting, let bytes = try find(expected.targetID)?.value(forKey: "payload") as? Data {
                trip = try TripDocument(data: bytes)
            } else { trip = try TripDocument(data: JSONSerialization.data(withJSONObject: raw)) }
            if disposition != .identicalExisting {
                guard try find(trip.id) == nil else { throw BackupError.stale }
                try write(trip)
            } else if localized != nil { try write(trip) }
            try beforeReceiptWrite?()
            let existingReceipt = try receipt(expected.candidate.sourceHash)
            var previous = try history(existingReceipt)
            if disposition == .previouslyDeleted, let target = existingReceipt?.value(forKey: "targetID") as? String { previous.append(target) }
            let row = existingReceipt ?? NSEntityDescription.insertNewObject(forEntityName: "ImportReceipt", into: context)
            let candidate = expected.candidate
            let embeddedPhoto = (candidate.trip.raw["journalEntries"] as? [[String: Any]] ?? []).contains {
                ($0["imageDataUrl"] as? String)?.isEmpty == false
            }
            // SQLite is eligible for device backup. Keep original files containing private media outside it.
            var storedBytes = candidate.sourceBytes
            if localized != nil && (embeddedPhoto || candidate.trip.raw["reservationAttachments"] != nil) {
                newOriginal = try saveMediaOriginal(candidate)
                storedBytes = Data()
            }
            row.setValue(candidate.sourceHash, forKey: "sourceHash")
            row.setValue(storedBytes, forKey: "sourceBytes")
            row.setValue(trip.id, forKey: "targetID"); row.setValue(try JSONSerialization.data(withJSONObject: previous), forKey: "previousTargetIDs")
            row.setValue(floor(Date().timeIntervalSince1970 * 1000), forKey: "importedAt")
            guard let payload = try find(trip.id)?.value(forKey: "payload") as? Data,
                  try TripDocument(data: payload).encoded() == trip.encoded(),
                  try receipt(expected.candidate.sourceHash)?.value(forKey: "sourceBytes") as? Data == storedBytes else { throw TripError.invalidDocument }
            return .init(tripID: trip.id, created: disposition != .identicalExisting, alreadyImported: false)
        }
    }
    private func saveMediaOriginal(_ candidate: ImportCandidate) throws -> URL? {
        var directory = mediaOriginals
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
        let url = directory.appendingPathComponent(candidate.sourceHash)
        let existed = fm.fileExists(atPath: url.path)
        #if os(iOS)
        try candidate.sourceBytes.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try candidate.sourceBytes.write(to: url, options: .atomic)
        #endif
        return existed ? nil : url
    }

    func receiptSource(hash: String) throws -> Data? {
        try transaction {
            guard let bytes = try receipt(hash)?.value(forKey: "sourceBytes") as? Data else { return nil }
            if !bytes.isEmpty { return bytes }
            let data = try Data(contentsOf: mediaOriginals.appendingPathComponent(hash))
            guard TripBackup.hash(data) == hash else { throw TripError.invalidDocument }
            return data
        }
    }
    func previousImportTargets(hash: String) throws -> [String] { try transaction { try history(receipt(hash)) } }
    private func preview(_ candidate: ImportCandidate) throws -> ImportPreview {
        let row = try receipt(candidate.sourceHash)
        let lookup = row?.value(forKey: "targetID") as? String ?? candidate.trip.id
        let bytes = try find(lookup)?.value(forKey: "payload") as? Data
        let existingHash = bytes.map(TripBackup.hash), receiptHash = try row.map(hashReceipt)
        let disposition: ImportDisposition
        if row != nil { disposition = bytes == nil ? .previouslyDeleted : .alreadyImported }
        else if let bytes {
            let local = try MemoryBackup.comparableTrip(TripDocument(data: bytes).raw)
            let incoming = MemoryBackup.comparableTrip(candidate.trip.raw)
            disposition = (local as NSDictionary).isEqual(to: incoming) ? .identicalExisting : .conflict
        }
        else { disposition = .newTrip }
        let target = disposition == .conflict || disposition == .previouslyDeleted ? UUID().uuidString : lookup
        return .init(candidate: candidate, disposition: disposition, targetID: target, expectedExistingHash: existingHash, expectedReceiptHash: receiptHash)
    }
    private func write(_ trip: TripDocument) throws {
        let row = try find(trip.id) ?? NSEntityDescription.insertNewObject(forEntityName: "TripRecord", into: context)
        row.setValue(trip.id, forKey: "id"); row.setValue(try trip.encoded(), forKey: "payload"); row.setValue(trip.updatedAt, forKey: "updatedAt")
    }
    private func receipt(_ hash: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "ImportReceipt"); request.predicate = NSPredicate(format: "sourceHash == %@", hash); request.fetchLimit = 1
        return try context.fetch(request).first
    }
    private func history(_ receipt: NSManagedObject?) throws -> [String] {
        guard let receipt else { return [] }
        guard let data = receipt.value(forKey: "previousTargetIDs") as? Data, let ids = try JSONSerialization.jsonObject(with: data) as? [String] else { throw TripError.invalidDocument }
        return ids
    }
    private func hashReceipt(_ row: NSManagedObject) throws -> String {
        guard let source = row.value(forKey: "sourceBytes") as? Data else { throw TripError.invalidDocument }
        let fields: [String: Any] = ["sourceHash": row.value(forKey: "sourceHash")!, "source": TripBackup.hash(source), "targetID": row.value(forKey: "targetID")!, "previous": try history(row), "importedAt": row.value(forKey: "importedAt")!]
        return TripBackup.hash(try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]))
    }
    private func transaction<T>(onRollback: () -> Void = {}, _ body: () throws -> T) throws -> T {
        Self.accessLock.lock(); defer { Self.accessLock.unlock() }
        return try context.performAndWait {
            context.reset()
            do { let result = try body(); if context.hasChanges { try context.save() }; return result }
            catch { context.rollback(); onRollback(); throw error }
        }
    }

    private func find(_ id: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "TripRecord")
        request.predicate = NSPredicate(format: "id == %@", id)
        request.fetchLimit = 1
        return try context.fetch(request).first
    }
}
