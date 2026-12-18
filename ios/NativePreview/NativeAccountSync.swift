import CryptoKit
import Foundation
import NativeCore

enum NativeSyncRecordType: String, Codable {
    case trip
    case savedPlace
}

struct NativeSyncLocalRecord {
    let type: NativeSyncRecordType
    let id: String
    let payload: [String: Any]
}

private struct RemoteSyncRecord {
    let type: NativeSyncRecordType
    let id: String
    let payload: [String: Any]?
    let revision: Int
    let updatedAt: Double
    let deletedAt: Double?
    var isDeleted: Bool { deletedAt != nil }
}

private struct SyncBaseline: Codable {
    var records: [String: Entry] = [:]
    var recoveredLegacyGooglePlaces: Bool?

    struct Entry: Codable {
        let revision: Int
        let payloadHash: String?
        let deleted: Bool
    }
}

struct NativeSyncConflict: Identifiable {
    let type: NativeSyncRecordType
    let recordID: String
    let serverRevision: Int
    let localHash: String?
    let title: String
    let localDeleted: Bool
    let cloudDeleted: Bool

    var id: String { "\(type.rawValue):\(recordID)" }
}

struct NativeSyncSummary {
    let downloaded: Int
    let uploaded: Int
    let deleted: Int
    let conflicts: Int
    let review: [NativeSyncConflict]

    var changes: [String] {
        var parts: [String] = []
        if downloaded > 0 { parts.append("웹에서 \(downloaded)개 가져옴") }
        if uploaded > 0 { parts.append("웹에 \(uploaded)개 저장") }
        if deleted > 0 { parts.append("삭제 \(deleted)개 반영") }
        return parts
    }

    var message: String {
        var parts = changes
        if parts.isEmpty && conflicts == 0 { parts.append("최신 상태") }
        if conflicts > 0 { parts.append("내용 확인 \(conflicts)개") }
        return parts.joined(separator: " · ")
    }
}

@MainActor
final class NativeAccountSyncService {
    private let client: NativeSupabaseClient
    private static let columns = "user_id,record_type,record_id,payload,revision,updated_at,deleted_at"

    init(client: NativeSupabaseClient) { self.client = client }

    func synchronize(session: NativeAuthSession, store: NativeTripStore) async throws -> NativeSyncSummary {
        try checkScope(session, store: store)
        var remote = try await listAllRecords(userID: session.userID, accessToken: session.accessToken)
        try checkScope(session, store: store)
        var remoteKeys = Set(remote.map { Self.key($0.type, $0.id) })
        var baseline = try loadBaseline(userID: session.userID)
        let initialImport = baseline.records.isEmpty
        if initialImport || baseline.recoveredLegacyGooglePlaces != true {
            var recoveryExclusions: Set<String>?
            if !initialImport {
                let prefix = Self.key(.savedPlace, "")
                var known = Set(baseline.records.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
                for row in remote where row.type == .savedPlace {
                    known.insert(row.id)
                    if let payload = row.payload { known.formUnion(PlacePresentation.googlePlaceIDs(in: payload)) }
                }
                for row in store.savedPlaces {
                    known.insert(row.id)
                    known.formUnion(PlacePresentation.googlePlaceIDs(in: row.payload))
                }
                recoveryExclusions = known
            }
            for candidate in try await listLegacyRecords(userID: session.userID, accessToken: session.accessToken,
                                                         recoveryExclusions: recoveryExclusions)
            where !remoteKeys.contains(Self.key(candidate.type, candidate.id)) {
                try checkScope(session, store: store)
                // Check current local state after each await, including a matching place stored under another ID.
                if !initialImport && store.savedPlaces.contains(where: {
                    $0.id == candidate.id || PlacePresentation.googlePlaceIDs(in: $0.payload).contains(candidate.id)
                }) { continue }
                let result = try await apply(type: candidate.type, id: candidate.id, payload: Self.syncPayload(candidate),
                                             deletedAt: nil, expectedRevision: 0, accessToken: session.accessToken)
                guard let record = result.record else { throw NativeAccountError.invalidResponse }
                remote.append(record)
                remoteKeys.insert(Self.key(record.type, record.id))
            }
        }
        try checkScope(session, store: store)
        let local = store.syncSnapshot().compactMap { record -> (String, NativeSyncLocalRecord, String)? in
            guard let payload = Self.syncPayload(record) else { return nil }
            let safe = NativeSyncLocalRecord(type: record.type, id: record.id, payload: payload)
            guard let hash = Self.fingerprint(payload) else { return nil }
            return (Self.key(safe.type, safe.id), safe, hash)
        }
        let localByKey = Dictionary(local.map { ($0.0, ($0.1, $0.2)) }, uniquingKeysWith: { _, newest in newest })
        let remoteByKey = Dictionary(remote.map { (Self.key($0.type, $0.id), $0) }, uniquingKeysWith: { _, newest in newest })
        var downloaded = 0
        var uploaded = 0
        var deleted = 0
        var conflicts = 0
        var review = [NativeSyncConflict]()
        let allKeys = Set(localByKey.keys).union(remoteByKey.keys).union(baseline.records.keys).sorted()

        for key in allKeys {
            try checkScope(session, store: store)
            let localValue = localByKey[key]
            let remoteValue = remoteByKey[key]
            let known = baseline.records[key]
            if let row = localValue?.0 {
                guard Self.localHash(store.syncRecord(type: row.type, id: row.id)) == localValue?.1 else { continue }
            } else if let row = remoteValue {
                guard store.syncRecord(type: row.type, id: row.id) == nil else { continue }
            }

            switch (localValue, remoteValue) {
            case (nil, nil):
                continue

            case (nil, .some(let server)):
                if known == nil || known?.deleted == true {
                    if !server.isDeleted, let payload = server.payload {
                        do {
                            try store.applyRemoteSyncRecord(type: server.type, id: server.id, payload: payload,
                                                            deleted: false, updatedAt: server.updatedAt)
                            downloaded += 1
                            baseline.records[key] = .init(revision: server.revision,
                                                          payloadHash: Self.fingerprint(payload), deleted: false)
                        } catch { conflicts += 1 }
                    } else {
                        baseline.records[key] = .init(revision: server.revision, payloadHash: nil, deleted: true)
                    }
                    continue
                }
                if server.isDeleted {
                    baseline.records[key] = .init(revision: server.revision, payloadHash: nil, deleted: true)
                } else if server.revision == known?.revision {
                    let result = try await apply(type: server.type, id: server.id, payload: nil,
                                                 deletedAt: Date(), expectedRevision: server.revision,
                                                 accessToken: session.accessToken)
                    if let applied = result.record, result.status != "conflict" {
                        baseline.records[key] = .init(revision: applied.revision, payloadHash: nil, deleted: true)
                        deleted += 1
                    } else {
                        conflicts += 1
                        if let current = result.record { review.append(Self.conflict(local: nil, server: current)) }
                    }
                } else {
                    conflicts += 1
                    review.append(Self.conflict(local: nil, server: server))
                }

            case (.some(let localValue), nil):
                guard known == nil else {
                    conflicts += 1
                    continue
                }
                let result = try await apply(type: localValue.0.type, id: localValue.0.id,
                                             payload: localValue.0.payload, deletedAt: nil,
                                             expectedRevision: 0,
                                             accessToken: session.accessToken)
                if let applied = result.record, result.status != "conflict" {
                    baseline.records[key] = .init(revision: applied.revision, payloadHash: localValue.1, deleted: false)
                    uploaded += 1
                } else {
                    conflicts += 1
                    if let current = result.record { review.append(Self.conflict(local: localValue.0, server: current)) }
                }

            case (.some(let localValue), .some(let server)):
                let localHash = localValue.1
                if server.isDeleted {
                    if let known, localHash == known.payloadHash {
                        try store.applyRemoteSyncRecord(type: server.type, id: server.id, payload: nil,
                                                        deleted: true, updatedAt: server.updatedAt)
                        baseline.records[key] = .init(revision: server.revision, payloadHash: nil, deleted: true)
                        deleted += 1
                    } else {
                        conflicts += 1
                        review.append(Self.conflict(local: localValue.0, server: server))
                    }
                    continue
                }
                guard let remotePayload = server.payload,
                      let remoteHash = Self.fingerprint(remotePayload) else {
                    conflicts += 1
                    continue
                }
                switch AccountSyncDecision.activeRecord(local: localHash, remote: remoteHash, revision: server.revision,
                                                       baselineHash: known?.payloadHash, baselineRevision: known?.revision) {
                case .matched:
                    baseline.records[key] = .init(revision: server.revision, payloadHash: remoteHash, deleted: false)
                case .upload:
                    let result = try await apply(type: localValue.0.type, id: localValue.0.id,
                                                 payload: localValue.0.payload, deletedAt: nil,
                                                 expectedRevision: server.revision,
                                                 accessToken: session.accessToken)
                    if let applied = result.record, result.status != "conflict" {
                        baseline.records[key] = .init(revision: applied.revision, payloadHash: localHash, deleted: false)
                        uploaded += 1
                    } else {
                        conflicts += 1
                        if let current = result.record { review.append(Self.conflict(local: localValue.0, server: current)) }
                    }
                case .download:
                    do {
                        try store.applyRemoteSyncRecord(type: server.type, id: server.id, payload: remotePayload,
                                                        deleted: false, updatedAt: server.updatedAt)
                        baseline.records[key] = .init(revision: server.revision, payloadHash: remoteHash, deleted: false)
                        downloaded += 1
                    } catch { conflicts += 1 }
                case .review:
                    conflicts += 1
                    review.append(Self.conflict(local: localValue.0, server: server))
                }
            }
        }

        try checkScope(session, store: store)
        baseline.recoveredLegacyGooglePlaces = true
        try saveBaseline(baseline, userID: session.userID)
        return NativeSyncSummary(downloaded: downloaded, uploaded: uploaded, deleted: deleted, conflicts: conflicts, review: review)
    }

    func resolve(_ choice: NativeSyncConflict, useDevice: Bool, session: NativeAuthSession, store: NativeTripStore) async throws {
        let data = try await client.dataRequest(
            path: "rest/v1/user_sync_records",
            query: [URLQueryItem(name: "select", value: Self.columns),
                    URLQueryItem(name: "user_id", value: "eq.\(session.userID)"),
                    URLQueryItem(name: "record_type", value: "eq.\(choice.type.rawValue)"),
                    URLQueryItem(name: "record_id", value: "eq.\(choice.recordID)"), URLQueryItem(name: "limit", value: "1")],
            accessToken: session.accessToken
        )
        try checkScope(session, store: store)
        let local = store.syncRecord(type: choice.type, id: choice.recordID)
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let row = rows.first else { throw Self.staleConflict }
        let remote = try Self.decodeRecord(row)
        guard remote.revision == choice.serverRevision, Self.localHash(local) == choice.localHash else {
            throw Self.staleConflict
        }
        let localPayload = local.flatMap(Self.syncPayload)
        try backUpConflict(choice, local: localPayload, remote: remote, userID: session.userID)
        let applied: RemoteSyncRecord
        if useDevice {
            let result = try await apply(type: choice.type, id: choice.recordID, payload: localPayload,
                                         deletedAt: local == nil ? Date() : nil, expectedRevision: remote.revision,
                                         accessToken: session.accessToken)
            guard result.status != "conflict", let saved = result.record else { throw Self.staleConflict }
            applied = saved
            try checkScope(session, store: store)
        } else {
            try store.applyRemoteSyncRecord(type: remote.type, id: remote.id, payload: remote.payload,
                                            deleted: remote.isDeleted, updatedAt: remote.updatedAt)
            applied = remote
        }
        var baseline = try loadBaseline(userID: session.userID)
        baseline.records[choice.id] = .init(revision: applied.revision,
                                            payloadHash: applied.payload.flatMap(Self.fingerprint), deleted: applied.isDeleted)
        try saveBaseline(baseline, userID: session.userID)
    }

    private static let staleConflict = NativeAccountError.unavailable("다른 기기에서 다시 수정했습니다. 지금 동기화한 후 최신 내용을 선택해주세요.")

    private func checkScope(_ session: NativeAuthSession, store: NativeTripStore) throws {
        try Task.checkCancellation()
        guard store.canSync(accountID: session.userID) else {
            throw NativeAccountError.unavailable("이 계정의 기기 데이터를 열지 못했습니다.")
        }
    }

    private static func localHash(_ record: NativeSyncLocalRecord?) -> String? {
        record.flatMap(syncPayload).flatMap(fingerprint)
    }

    private static func conflict(local: NativeSyncLocalRecord?, server: RemoteSyncRecord) -> NativeSyncConflict {
        let title = [local?.payload, server.payload].compactMap { $0 }
            .compactMap { ($0["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ($0["name"] as? String) }
            .first ?? (server.type == .trip ? "여행" : "저장 장소")
        return .init(type: server.type, recordID: server.id, serverRevision: server.revision,
                     localHash: localHash(local), title: title, localDeleted: local == nil, cloudDeleted: server.isDeleted)
    }

    private func backUpConflict(_ choice: NativeSyncConflict, local: [String: Any]?, remote: RemoteSyncRecord, userID: String) throws {
        let directory = try scopeURL(userID: userID).appendingPathComponent("sync-conflicts", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let snapshot: [String: Any] = [
            "type": choice.type.rawValue, "id": choice.recordID, "revision": remote.revision,
            "local": local as Any? ?? NSNull(), "cloud": remote.payload as Any? ?? NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
        try data.write(to: directory.appendingPathComponent("\(UUID().uuidString).json"),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func listAllRecords(userID: String, accessToken: String) async throws -> [RemoteSyncRecord] {
        var result: [RemoteSyncRecord] = []
        var offset = 0
        while true {
            let data = try await client.dataRequest(
                path: "rest/v1/user_sync_records",
                query: [URLQueryItem(name: "select", value: Self.columns),
                        URLQueryItem(name: "user_id", value: "eq.\(userID)"),
                        URLQueryItem(name: "order", value: "record_type.asc,record_id.asc"),
                        URLQueryItem(name: "limit", value: "500"),
                        URLQueryItem(name: "offset", value: String(offset))],
                accessToken: accessToken
            )
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw NativeAccountError.invalidResponse
            }
            let page = try rows.map(Self.decodeRecord)
            result.append(contentsOf: page)
            if page.count < 500 { break }
            offset += page.count
        }
        return result
    }

    private func listLegacyRecords(userID: String, accessToken: String,
                                   recoveryExclusions: Set<String>?) async throws -> [NativeSyncLocalRecord] {
        let data = try await client.dataRequest(
            path: "rest/v1/user_state",
            query: [URLQueryItem(name: "select", value: "key,value"),
                    URLQueryItem(name: "user_id", value: "eq.\(userID)"),
                    URLQueryItem(name: "key", value: recoveryExclusions == nil
                                 ? "in.(world_pro_trips_v1,world_pro_fav_v1)" : "eq.world_pro_fav_v1")],
            accessToken: accessToken
        )
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NativeAccountError.invalidResponse
        }
        if let recoveryExclusions {
            var places: [[String: Any]] = []
            for row in rows where row["key"] as? String == "world_pro_fav_v1" {
                guard let entries = row["value"] as? [Any] else { throw NativeAccountError.invalidResponse }
                places += entries.compactMap { $0 as? [String: Any] }
            }
            return SavedPlaceDocument.legacyGoogleRecoveryPayloads(places, userID: userID, excluding: recoveryExclusions)
                .compactMap { payload in
                    guard let id = payload["id"] as? String else { return nil }
                    return NativeSyncLocalRecord(type: .savedPlace, id: id, payload: payload)
                }
        }
        var candidates: [String: NativeSyncLocalRecord] = [:]
        var duplicateKeys = Set<String>()
        for row in rows {
            guard let key = row["key"] as? String,
                  let entries = row["value"] as? [Any],
                  ["world_pro_trips_v1", "world_pro_fav_v1"].contains(key) else { continue }
            for value in entries {
                guard var payload = value as? [String: Any] else { continue }
                let type: NativeSyncRecordType
                let id: String
                if key == "world_pro_trips_v1" {
                    if (payload["localOnly"] as? Bool) == true { continue }
                    guard let rawID = payload["id"] else { continue }
                    id = String(describing: rawID).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !id.isEmpty else { continue }
                    payload.removeValue(forKey: "localOnly")
                    payload.removeValue(forKey: "sharedManagementToken")
                    payload.removeValue(forKey: "sharedDraft")
                    type = .trip
                } else {
                    guard let saved = SavedPlaceDocument.legacySyncPayload(payload, userID: userID),
                          let recordID = saved["id"] as? String else { continue }
                    payload = saved
                    id = recordID
                    type = .savedPlace
                }
                guard id.count <= 200 else { continue }
                payload["id"] = id
                let candidate = NativeSyncLocalRecord(type: type, id: id, payload: payload)
                let candidateKey = Self.key(type, id)
                if let previous = candidates[candidateKey], Self.fingerprint(previous.payload) != Self.fingerprint(payload) {
                    duplicateKeys.insert(candidateKey)
                } else {
                    candidates[candidateKey] = candidate
                }
            }
        }
        return candidates.filter { !duplicateKeys.contains($0.key) }.map(\.value)
    }

    private func apply(type: NativeSyncRecordType, id: String, payload: [String: Any]?, deletedAt: Date?,
                       expectedRevision: Int, accessToken: String) async throws -> (status: String, record: RemoteSyncRecord?) {
        let formatter = ISO8601DateFormatter()
        let operation: [String: Any] = [
            "p_record_type": type.rawValue,
            "p_record_id": id,
            "p_expected_revision": expectedRevision,
            "p_operation_id": UUID().uuidString.lowercased(),
            "p_payload": deletedAt == nil ? (payload as Any? ?? NSNull()) : NSNull(),
            "p_deleted_at": deletedAt.map { formatter.string(from: $0) } as Any? ?? NSNull()
        ]
        let data = try await client.dataRequest(path: "rest/v1/rpc/apply_user_sync_operation", query: [],
                                                method: "POST", body: operation, accessToken: accessToken)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = json["status"] as? String,
              ["applied", "replayed", "conflict"].contains(status) else { throw NativeAccountError.invalidResponse }
        let record: RemoteSyncRecord?
        if let value = json["record"] as? [String: Any] { record = try Self.decodeRecord(value) } else { record = nil }
        return (status, record)
    }

    private static func decodeRecord(_ json: [String: Any]) throws -> RemoteSyncRecord {
        guard let rawType = json["record_type"] as? String,
              let type = NativeSyncRecordType(rawValue: rawType),
              let id = json["record_id"],
              let revision = (json["revision"] as? NSNumber)?.intValue,
              let updated = json["updated_at"] as? String else { throw NativeAccountError.invalidResponse }
        return RemoteSyncRecord(type: type, id: String(describing: id), payload: json["payload"] as? [String: Any],
                                revision: revision, updatedAt: parseDate(updated),
                                deletedAt: (json["deleted_at"] as? String).map(parseDate))
    }

    private static func parseDate(_ value: String) -> Double {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        return (fractional.date(from: value) ?? standard.date(from: value) ?? Date()).timeIntervalSince1970 * 1000
    }

    private static func syncPayload(_ record: NativeSyncLocalRecord) -> [String: Any]? {
        var payload = record.payload
        payload["id"] = record.id
        if record.type == .trip {
            payload = MemoryBackup.syncTrip(payload)
            payload.removeValue(forKey: "localOnly")
            payload.removeValue(forKey: "sharedManagementToken")
            payload.removeValue(forKey: "sharedDraft")
        }
        return JSONSerialization.isValidJSONObject(payload) ? payload : nil
    }

    private static func fingerprint(_ payload: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func key(_ type: NativeSyncRecordType, _ id: String) -> String { "\(type.rawValue):\(id)" }

    private func scopeURL(userID: String) throws -> URL {
        guard let uuid = UUID(uuidString: userID) else { throw NativeAccountError.invalidResponse }
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return root.appendingPathComponent("TripPlotNative/accounts", isDirectory: true)
            .appendingPathComponent(uuid.uuidString.lowercased(), isDirectory: true)
    }

    private func loadBaseline(userID: String) throws -> SyncBaseline {
        let url = try scopeURL(userID: userID).appendingPathComponent("sync-baseline.json")
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return SyncBaseline() }
        return try JSONDecoder().decode(SyncBaseline.self, from: data)
    }

    private func saveBaseline(_ baseline: SyncBaseline, userID: String) throws {
        let directory = try scopeURL(userID: userID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("sync-baseline.json")
        let data = try JSONEncoder().encode(baseline)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
    }
}

@MainActor
extension NativeAccountStore {
    func syncNow(store: NativeTripStore) async {
        guard !isDeletingAccount else { return }
        if isSyncing {
            syncAgain = true
            return
        }
        guard let current = session else {
            statusMessage = "먼저 계정에 로그인해주세요."
            return
        }
        isSyncing = true
        errorMessage = nil
        statusMessage = "여행 데이터를 동기화하고 있습니다."
        defer { finishSync(store: store) }
        do {
            let validSession = try await sessionForRequest(current)
            let summary = try await NativeAccountSyncService(client: client).synchronize(session: validSession, store: store)
            guard session?.userID == current.userID else { return }
            lastSync = (summary, Date())
            statusMessage = summary.message
        } catch NativeAccountError.reauthenticationRequired {
            requireSignIn(for: current)
        } catch is CancellationError {
            statusMessage = lastSync?.summary.message
        } catch {
            guard session?.userID == current.userID else { return }
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    func resolveSyncConflict(_ choice: NativeSyncConflict, useDevice: Bool, store: NativeTripStore) async {
        guard !isDeletingAccount, !isSyncing, let current = session else { return }
        isSyncing = true
        errorMessage = nil
        do {
            let valid = try await sessionForRequest(current)
            try await NativeAccountSyncService(client: client).resolve(choice, useDevice: useDevice, session: valid, store: store)
            syncAgain = false
            isSyncing = false
            await syncNow(store: store)
        } catch NativeAccountError.reauthenticationRequired {
            requireSignIn(for: current)
            finishSync(store: store)
        } catch {
            if session?.userID == current.userID { errorMessage = error.localizedDescription }
            finishSync(store: store)
        }
    }

    private func finishSync(store: NativeTripStore) {
        isSyncing = false
        if syncAgain {
            syncAgain = false
            scheduleAutoSync(store: store)
        }
    }

    func scheduleAutoSync(store: NativeTripStore) {
        guard session != nil else { return }
        autoSyncTask?.cancel()
        autoSyncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            autoSyncTask = nil
            await syncNow(store: store)
        }
    }

    func checkForRemoteChanges(store: NativeTripStore) async {
        guard !isSyncing, let current = session else { return }
        let previous = remoteSyncProbe?.userID == current.userID ? remoteSyncProbe : nil
        if let previous, previous.fingerprint == nil, Date().timeIntervalSince(previous.checkedAt) < 120 { return }
        if current.expiresAt <= Date().timeIntervalSince1970 + 90 {
            await syncNow(store: store)
            return
        }
        let data = try? await client.dataRequest(path: "rest/v1/rpc/account_sync_fingerprint", query: [],
                                                 accessToken: current.accessToken)
        guard !Task.isCancelled, !isSyncing, session?.userID == current.userID else { return }
        let fingerprint = data.flatMap { try? JSONDecoder().decode(String.self, from: $0) }
        if let fingerprint, previous?.fingerprint == fingerprint { return }
        await syncNow(store: store)
        if session?.userID == current.userID {
            remoteSyncProbe = (current.userID, errorMessage == nil ? fingerprint : nil, Date())
        }
    }

    func sessionForRequest(_ previous: NativeAuthSession) async throws -> NativeAuthSession {
        guard let current = session, current.userID == previous.userID else { throw CancellationError() }
        if current.expiresAt > Date().timeIntervalSince1970 + 90 { return current }
        if let refresh = sessionRefresh, refresh.token == current.refreshToken {
            return try await refresh.task.value
        }

        let id = UUID()
        let task = Task {
            let data = try await client.authRequest(path: "auth/v1/token",
                                                    query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                                    body: ["refresh_token": current.refreshToken])
            let next = try Self.decodeSession(data, fallbackUserID: current.userID, fallbackEmail: current.email)
            guard session?.refreshToken == current.refreshToken, next.userID == current.userID else {
                throw CancellationError()
            }
            acceptRefreshedSession(next)
            return next
        }
        sessionRefresh = (id, current.refreshToken, task)
        defer { if sessionRefresh?.id == id { sessionRefresh = nil } }
        return try await task.value
    }
}
