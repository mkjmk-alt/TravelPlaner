import Foundation
import NativeCore

@MainActor
final class NativeTripStore: ObservableObject {
    @Published private(set) var trips: [TripDocument] = []
    @Published private(set) var loadError: String?
    @Published private(set) var savedPlaces: [SavedPlaceDocument] = []
    @Published private(set) var savedLoadError: String?
    @Published private(set) var localDataRevision = 0
    @Published private(set) var reservationFiles: ReservationFileStore?
    private var repository: TripRepository?
    private var preparedImport: (hash: String, target: String)?
    private var mediaStore: TravelMediaStore?
    private var draftStore: MemoryDraftStore?
    private var activeAccountID: String?
    @Published private var expenseUndoHistory: [String: [ExpenseUndo]] = [:]
    @Published private var nearbyOrderUndo: [String: [Int: NearbyScheduleOrder]] = [:]

    init() { open() }

    func open() { open(accountID: activeAccountID) }

    func open(accountID: String?) {
        preparedImport = nil
        if accountID != activeAccountID {
            expenseUndoHistory.removeAll()
            nearbyOrderUndo.removeAll()
        }
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let base = directory.appendingPathComponent("TripPlotNative", isDirectory: true)
            let scope: URL
            if let accountID, let accountUUID = UUID(uuidString: accountID) {
                scope = base.appendingPathComponent("accounts", isDirectory: true)
                    .appendingPathComponent(accountUUID.uuidString.lowercased(), isDirectory: true)
            } else {
                scope = base
            }
            let next = try TripRepository(url: scope.appendingPathComponent("trips.sqlite"))
            let media = try TravelMediaStore(root: scope.appendingPathComponent("media", isDirectory: true))
            let drafts = try MemoryDraftStore(root: scope.appendingPathComponent("drafts", isDirectory: true))
            let loaded = try next.list()
            if let staleDrafts = try? drafts.removeStaleJournals() {
                for draft in staleDrafts {
                    if let fileName = draft.stagedPhotoFileName {
                        try? media.remove(try media.reference(tripID: draft.tripID, fileName: fileName))
                    }
                }
            }
            repository = next
            mediaStore = media
            draftStore = drafts
            reservationFiles = ReservationFileStore(root: scope.appendingPathComponent("reservation-files", isDirectory: true))
            activeAccountID = accountID
            trips = loaded
            loadError = nil
            reloadSavedPlaces()
        } catch {
            repository = nil
            mediaStore = nil
            draftStore = nil
            reservationFiles = nil
            trips = []
            savedPlaces = []
            activeAccountID = accountID
            loadError = error.localizedDescription
        }
    }

    func stageMemoryPhoto(_ data: Data, tripID: String) throws -> TravelMediaReference {
        guard let mediaStore else { throw CocoaError(.fileWriteUnknown) }
        return try mediaStore.write(data, tripID: tripID)
    }

    func memoryPhotoData(tripID: String, fileName: String) -> Data? {
        guard let mediaStore else { return nil }
        return try? mediaStore.read(try mediaStore.reference(tripID: tripID, fileName: fileName))
    }

    func removeMemoryPhoto(tripID: String, fileName: String) throws {
        guard let mediaStore else { throw CocoaError(.fileWriteUnknown) }
        try mediaStore.remove(try mediaStore.reference(tripID: tripID, fileName: fileName))
    }

    func saveJournalDraft(_ draft: JournalEditorDraft, draftIDOverride: String? = nil) throws {
        guard let draftStore else { throw CocoaError(.fileWriteUnknown) }
        try draftStore.saveJournal(draft, draftIDOverride: draftIDOverride)
    }

    func loadJournalDraft(tripID: String, draftID: String) throws -> JournalEditorDraft? {
        guard let draftStore else { throw CocoaError(.fileReadUnknown) }
        return try draftStore.loadJournal(tripID: tripID, draftID: draftID)
    }

    func removeJournalDraft(tripID: String, draftID: String) throws {
        guard let draftStore else { throw CocoaError(.fileWriteUnknown) }
        try draftStore.removeJournal(tripID: tripID, draftID: draftID)
    }

    func discardJournalDraft(tripID: String, draftID: String, preserving stagedPhotoFileName: String? = nil) throws {
        guard let draftStore, let mediaStore else { throw CocoaError(.fileWriteUnknown) }
        let draftIDs = Set([draftID, "new"])
        for id in draftIDs {
            if let draft = try draftStore.loadJournal(tripID: tripID, draftID: id),
               let fileName = draft.stagedPhotoFileName,
               fileName != stagedPhotoFileName {
                try mediaStore.remove(try mediaStore.reference(tripID: tripID, fileName: fileName))
            }
        }
        for id in draftIDs { try draftStore.removeJournal(tripID: tripID, draftID: id) }
    }

    func memoryBackupData(tripID: String) async throws -> Data {
        guard let trip = trips.first(where: { $0.id == tripID }), let mediaStore, let reservationFiles else { throw CocoaError(.fileReadUnknown) }
        let data = try await reservationFiles.portableBackup(trip, photos: mediaStore)
        guard self.reservationFiles === reservationFiles else { throw BackupError.stale }
        return data
    }

    func reloadSavedPlaces() {
        do {
            guard let repository else { throw CocoaError(.fileReadUnknown) }
            savedPlaces = try repository.listSavedPlaces(); savedLoadError = nil
        } catch { savedLoadError = error.localizedDescription }
    }
    func saveFavorite(selection: PlaceSelection, draft: PlaceDraft, id: String) throws -> SavedPlaceDocument {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        let saved = try repository.savePlace(selection: selection, draft: draft, id: id)
        savedPlaces = try repository.listSavedPlaces(); savedLoadError = nil
        if saved.id == id { markLocalDataChanged() }
        return saved
    }
    func deleteFavorite(id: String) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        try repository.deleteSavedPlace(id: id); savedPlaces = try repository.listSavedPlaces(); markLocalDataChanged()
    }

    func save(draft: TripDraft, original: TripDocument?) throws -> String {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        let trip = try original?.edited(draft: draft) ?? TripDocument.create(draft: draft)
        try repository.save(trip)
        trips.removeAll { $0.id == trip.id }
        trips.insert(trip, at: 0)
        markLocalDataChanged()
        return trip.id
    }

    func delete(_ trip: TripDocument) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        try repository.delete(id: trip.id)
        trips.removeAll { $0.id == trip.id }
        nearbyOrderUndo.removeValue(forKey: trip.id)
        markLocalDataChanged()
        if let reservationFiles {
            Task { try? await reservationFiles.removeFiles(tripID: trip.id) }
        }
    }

    func applySchedule(tripID: String, change: ScheduleChange) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        _ = try repository.applySchedule(tripID: tripID, change: change)
        if case .remove(_, let item) = change, let reservationFiles {
            Task { try? await reservationFiles.removeFiles(tripID: tripID, item: item) }
        }
        trips = try repository.list()
        markLocalDataChanged()
    }

    func applyNearbyOrder(_ order: NearbyScheduleOrder, to tripID: String) throws {
        try applySchedule(tripID: tripID, change: .applyNearbyOrder(order))
        nearbyOrderUndo[tripID, default: [:]][order.day] = order
    }

    func canUndoNearbyOrder(in trip: TripDocument, day: Int) -> Bool {
        nearbyOrderUndo[trip.id]?[day]?.canUndo(in: trip) == true
    }

    func undoNearbyOrder(in tripID: String, day: Int) throws {
        guard let order = nearbyOrderUndo[tripID]?[day] else { return }
        try applySchedule(tripID: tripID, change: .undoNearbyOrder(order))
        nearbyOrderUndo[tripID]?.removeValue(forKey: day)
    }

    func canUndoExpenseChange(tripID: String) -> Bool {
        expenseUndoHistory[tripID]?.isEmpty == false
    }

    func changeExpenses(tripID: String, change: ExpenseChange) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        let result = try repository.changeExpenses(tripID: tripID, change: change)
        guard let undo = result.undo else { return }
        let previous = expenseUndoHistory[tripID] ?? []
        expenseUndoHistory[tripID] = Array((previous + [undo]).suffix(20))
        try refreshAfterExpenseChange()
    }

    func undoExpenseChange(tripID: String) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        guard let undo = expenseUndoHistory[tripID]?.last else { return }
        do {
            _ = try repository.undoExpenseChange(tripID: tripID, undo: undo)
            expenseUndoHistory[tripID]?.removeLast()
        } catch ExpenseChangeError.staleUndo {
            expenseUndoHistory.removeValue(forKey: tripID)
            throw ExpenseChangeError.staleUndo
        }
        try refreshAfterExpenseChange()
    }

    private func refreshAfterExpenseChange() throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        defer { markLocalDataChanged() }
        trips = try repository.list()
    }

    func updateBudgetSettings(tripID: String, values: [String: Any]) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        _ = try repository.updateBudgetSettings(tripID: tripID, values: values)
        trips = try repository.list()
        markLocalDataChanged()
    }

    func addPreparationExpenseLabel(_ input: String, tripID: String) throws -> String {
        guard let name = TripExpense.normalizedPreparationLabel(input) else { throw ExpenseChangeError.invalidPreparationLabel }
        guard let trip = trips.first(where: { $0.id == tripID }) else { throw TripError.invalidDocument }
        if let existing = TripExpense.preparationLabels(in: trip).first(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let settings = trip.raw["budgetSettings"] as? [String: Any]
        let current = (settings?["preTripExpenseLabels"] as? [Any] ?? []).compactMap(TripExpense.normalizedPreparationLabel)
        try updateBudgetSettings(tripID: tripID, values: ["preTripExpenseLabels": current + [name]])
        return name
    }

    func updateParticipants(tripID: String, participants: [[String: Any]]) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        _ = try repository.updateSettlementParticipants(tripID: tripID, participants: participants)
        trips = try repository.list()
        markLocalDataChanged()
    }
    func applyMemoryChange(tripID: String, change: MemoryChange) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        _ = try repository.applyMemoryChange(tripID: tripID, change: change)
        trips = try repository.list()
        markLocalDataChanged()
    }
    func prepareImport(url: URL) async throws -> ImportPreview {
        guard let repository else { throw CocoaError(.fileReadUnknown) }
        let preview = try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let candidate = try TripBackup.decode(TripBackup.readFile(url))
            return try repository.prepareImport(candidate)
        }.value
        guard self.repository === repository else { throw BackupError.stale }
        preparedImport = (preview.candidate.sourceHash, preview.targetID)
        return preview
    }
    func commitImport(_ preview: ImportPreview, decision: ImportDecision) async throws -> ImportOutcome {
        guard let repository, let mediaStore, let reservationFiles,
              preparedImport?.hash == preview.candidate.sourceHash, preparedImport?.target == preview.targetID else { throw BackupError.stale }
        let outcome = try await reservationFiles.importBackup(preview, decision: decision, repository: repository, photos: mediaStore)
        guard self.repository === repository else { throw BackupError.stale }
        trips = try repository.list()
        preparedImport = nil
        markLocalDataChanged()
        return outcome
    }

    func syncSnapshot() -> [NativeSyncLocalRecord] {
        let tripRecords = trips.map { NativeSyncLocalRecord(type: .trip, id: $0.id, payload: $0.raw) }
        let placeRecords = savedPlaces.map { NativeSyncLocalRecord(type: .savedPlace, id: $0.id, payload: $0.payload) }
        return tripRecords + placeRecords
    }

    func canSync(accountID: String) -> Bool {
        activeAccountID == accountID && repository != nil && loadError == nil && savedLoadError == nil
    }

    func syncRecord(type: NativeSyncRecordType, id: String) -> NativeSyncLocalRecord? {
        let payload: [String: Any]?
        switch type {
        case .trip: payload = trips.first { $0.id == id }?.raw
        case .savedPlace: payload = savedPlaces.first { $0.id == id }?.payload
        }
        return payload.map { NativeSyncLocalRecord(type: type, id: id, payload: $0) }
    }

    func applyRemoteSyncRecord(type: NativeSyncRecordType, id: String, payload: [String: Any]?, deleted: Bool, updatedAt: Double) throws {
        guard let repository else { throw CocoaError(.fileWriteUnknown) }
        switch type {
        case .trip:
            if deleted {
                try repository.delete(id: id)
            } else if var payload {
                payload["id"] = id
                payload.removeValue(forKey: "localOnly")
                payload.removeValue(forKey: "sharedManagementToken")
                let local = trips.first(where: { $0.id == id })
                payload = MemoryBackup.syncTrip(payload, retaining: local?.raw)
                if let local {
                    if payload["sharedId"] == nil, let localShareID = local.raw["sharedId"] {
                        payload["sharedId"] = localShareID
                    }
                    if let localToken = local.raw["sharedManagementToken"] {
                        payload["sharedManagementToken"] = localToken
                    }
                }
                let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
                try repository.save(TripDocument(data: data))
            }
            trips = try repository.list()
        case .savedPlace:
            try repository.applySyncSavedPlace(id: id, payload: deleted ? nil : payload, updatedAt: updatedAt)
            savedPlaces = try repository.listSavedPlaces()
        }
    }

    private func markLocalDataChanged() { localDataRevision &+= 1 }
}
