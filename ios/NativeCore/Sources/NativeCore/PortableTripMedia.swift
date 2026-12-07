import Foundation

extension MemoryBackup {
    // Legacy web photos already live in the account. Device photos have only a local filename.
    public static func syncTrip(_ raw: [String: Any], retaining local: [String: Any]? = nil) -> [String: Any] {
        var clean = raw
        clean.removeValue(forKey: "reservationAttachments")
        guard var entries = raw["journalEntries"] as? [[String: Any]] else { return clean }
        var byID = [ItemKey: [String: Any]]()
        for row in local?["journalEntries"] as? [[String: Any]] ?? [] {
            if let id = row["id"].flatMap({ try? ItemKey(json: $0) }) { byID[id] = row }
        }
        for i in entries.indices {
            let id = entries[i]["id"].flatMap { try? ItemKey(json: $0) }
            let previous = id.flatMap { byID[$0] }
            entries[i]["imageFileName"] = previous?["imageFileName"]
            if entries[i]["imageDataUrl"] == nil {
                entries[i]["imageDataUrl"] = previous?["imageDataUrl"]
            }
        }
        clean["journalEntries"] = entries
        return clean
    }

    static func comparableTrip(_ raw: [String: Any]) -> [String: Any] {
        var clean = syncTrip(raw)
        if var entries = clean["journalEntries"] as? [[String: Any]] {
            for i in entries.indices { entries[i].removeValue(forKey: "imageDataUrl") }
            clean["journalEntries"] = entries
        }
        return clean
    }
}

extension ReservationFileStore {
    private func items(_ trip: TripDocument) -> [[String: Any]] {
        trip.days.flatMap { $0["items"] as? [[String: Any]] ?? [] } + (trip.raw["reserveItems"] as? [[String: Any]] ?? [])
    }

    public func portableBackup(_ trip: TripDocument, photos: TravelMediaStore) throws -> Data {
        var attachments = [[String: Any]]()
        var bytes = 0
        for item in items(trip) {
            guard let id = item["id"] else { continue }
            for file in try files(tripID: trip.id, item: ItemKey(json: id)) {
                bytes += 4 * ((file.byteCount + 2) / 3)
                guard bytes <= TripBackup.maxBytes else { throw BackupError.tooLarge }
                let data = try Data(contentsOf: file.url)
                attachments.append(["itemId": id, "id": file.id.uuidString.lowercased(), "name": file.name,
                                    "base64": data.base64EncodedString()])
            }
        }
        return try MemoryBackup.encode(trip, attachments: attachments) { fileName in
            let photo = try photos.read(photos.reference(tripID: trip.id, fileName: fileName))
            bytes += 4 * ((photo.count + 2) / 3)
            guard bytes <= TripBackup.maxBytes else { throw BackupError.tooLarge }
            return photo
        }
    }

    public func importBackup(_ preview: ImportPreview, decision: ImportDecision, repository: TripRepository,
                             photos: TravelMediaStore) throws -> ImportOutcome {
        let source = preview.candidate.trip
        let targetID = preview.targetID
        let existing = preview.disposition == .alreadyImported || preview.disposition == .identicalExisting
        let target: TripDocument
        if existing {
            guard let current = try repository.list().first(where: { $0.id == targetID }) else { throw BackupError.stale }
            target = current
        } else { target = source }

        var raw = target.raw
        raw["id"] = targetID
        raw.removeValue(forKey: "reservationAttachments")
        var addedFiles = [(ItemKey, UUID)]()
        var addedPhotos = [TravelMediaReference]()
        do {
            let sourceKeys = try Set(items(source).map { try ItemKey(json: $0["id"] as Any) })
            let targetKeys = try Set(items(target).map { try ItemKey(json: $0["id"] as Any) })
            if let value = source.raw["reservationAttachments"] {
                guard let files = value as? [[String: Any]] else { throw BackupError.invalid("예약 파일 목록이 잘못되었습니다.") }
                var seen = [ItemKey: Set<UUID>]()
                for file in files {
                    let owner = try ItemKey(json: file["itemId"] as Any)
                    guard sourceKeys.contains(owner), let key = file["id"] as? String, let id = UUID(uuidString: key),
                          seen[owner, default: []].insert(id).inserted,
                          let name = file["name"] as? String, let encoded = file["base64"] as? String,
                          let data = Data(base64Encoded: encoded) else { throw BackupError.invalid("예약 파일을 읽지 못했습니다.") }
                    if targetKeys.contains(owner), try restore(id: id, name: name, bytes: data, tripID: targetID, item: owner) {
                        addedFiles.append((owner, id))
                    }
                }
            }
            let sourceEntries = source.raw["journalEntries"] as? [[String: Any]] ?? []
            var entries = raw["journalEntries"] as? [[String: Any]] ?? []
            var indices = [ItemKey: Int]()
            for i in entries.indices {
                if let id = entries[i]["id"].flatMap({ try? ItemKey(json: $0) }) { indices[id] = i }
            }
            for (offset, entry) in sourceEntries.enumerated() {
                guard let url = entry["imageDataUrl"] as? String, !url.isEmpty else { continue }
                let id = entry["id"].flatMap { try? ItemKey(json: $0) }
                guard let index = existing ? id.flatMap({ indices[$0] }) : offset else { continue }
                if existing, let name = entries[index]["imageFileName"] as? String,
                   let ref = try? photos.reference(tripID: targetID, fileName: name), (try? photos.read(ref)) != nil { continue }
                // An account-backed image is already available and must stay account-backed.
                if existing, let legacy = entries[index]["imageDataUrl"] as? String, !legacy.isEmpty { continue }
                let parts = url.split(separator: ",", maxSplits: 1)
                guard parts.count == 2, ["data:image/png;base64", "data:image/jpeg;base64", "data:image/gif;base64",
                                        "data:image/webp;base64"].contains(String(parts[0])),
                      let data = Data(base64Encoded: String(parts[1])) else { throw BackupError.invalid("기록 사진을 읽지 못했습니다.") }
                let ref = try photos.write(data, tripID: targetID)
                addedPhotos.append(ref)
                entries[index]["imageFileName"] = ref.fileName
                entries[index].removeValue(forKey: "imageDataUrl")
            }
            raw["journalEntries"] = entries
            let localized = try TripDocument(data: JSONSerialization.data(withJSONObject: raw))
            return try repository.commitImport(preview, decision: decision, localized: localized)
        } catch {
            for (item, id) in addedFiles { try? remove(id: id, tripID: targetID, item: item) }
            for ref in addedPhotos { try? photos.remove(ref) }
            throw error
        }
    }
}
