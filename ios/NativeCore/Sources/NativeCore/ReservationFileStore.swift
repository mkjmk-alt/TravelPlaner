import CryptoKit
import Foundation
import UniformTypeIdentifiers

public struct ReservationFile: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let byteCount: Int
    public var name: String { url.lastPathComponent }
}

public actor ReservationFileStore {
    public static let maxFileBytes = 20 * 1_024 * 1_024
    public static let contentTypes: [UTType] = [.pdf, .jpeg, .png, .heic, .heif]
    public nonisolated let root: URL
    private let manager = FileManager.default

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    public func files(tripID: String, item: ItemKey) throws -> [ReservationFile] {
        let directory = itemDirectory(tripID: tripID, item: item)
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let folders = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles])
        return try folders.compactMap { folder -> ReservationFile? in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                  let url = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]).first
            else { return nil }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return ReservationFile(id: id, url: url, byteCount: size)
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    @discardableResult
    public func add(_ source: URL, tripID: String, item: ItemKey) throws -> ReservationFile {
        guard source.isFileURL, let type = UTType(filenameExtension: source.pathExtension.lowercased()),
              Self.contentTypes.contains(type) else { throw ImportError.unsupported }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let directory = itemDirectory(tripID: tripID, item: item)
        let staging = directory.appendingPathComponent(".import-" + id.uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        try excludeFromDeviceBackup()

        // Coordinate reads with Files providers before accessing the document's bytes.
        var coordinationError: NSError?
        var copyResult: Result<Int, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readable in
            copyResult = Result {
                let properties = try readable.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard properties.isRegularFile == true, let size = properties.fileSize, size > 0 else {
                    throw ImportError.unreadable
                }
                guard size <= Self.maxFileBytes else { throw ImportError.tooLarge }
                let pending = staging.appendingPathComponent(source.lastPathComponent)
                try manager.copyItem(at: readable, to: pending)
                #if os(iOS)
                try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: pending.path)
                #endif
                return size
            }
        }
        if let coordinationError { throw coordinationError }
        guard let byteCount = try copyResult?.get() else { throw ImportError.unreadable }
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        try manager.moveItem(at: staging, to: folder)
        return ReservationFile(id: id, url: folder.appendingPathComponent(source.lastPathComponent), byteCount: byteCount)
    }

    // The wire filename is untrusted. Only the generated UUID determines the directory.
    func restore(id: UUID, name: String, bytes: Data, tripID: String, item: ItemKey) throws -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 255,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
              let type = UTType(filenameExtension: (name as NSString).pathExtension.lowercased()),
              Self.contentTypes.contains(type), !bytes.isEmpty, bytes.count <= Self.maxFileBytes else {
            throw ImportError.unsupported
        }
        let directory = itemDirectory(tripID: tripID, item: item)
        let destination = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        if manager.fileExists(atPath: destination.path) { return false }
        let stage = directory.appendingPathComponent(".restore-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }
        try excludeFromDeviceBackup()
        #if os(iOS)
        try bytes.write(to: stage.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: stage.appendingPathComponent(name), options: .atomic)
        #endif
        try manager.moveItem(at: stage, to: destination)
        return true
    }

    public func remove(id: UUID, tripID: String, item: ItemKey) throws {
        let folder = itemDirectory(tripID: tripID, item: item).appendingPathComponent(id.uuidString, isDirectory: true)
        try removeDirectory(folder)
    }

    public func removeFiles(tripID: String, item: ItemKey? = nil) throws {
        let directory = item.map { itemDirectory(tripID: tripID, item: $0) } ?? tripDirectory(tripID)
        try removeDirectory(directory)
    }

    private func excludeFromDeviceBackup() throws {
        #if os(iOS)
        var directory = root
        if try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        #endif
    }

    private func removeDirectory(_ directory: URL) throws {
        if manager.fileExists(atPath: directory.path) { try manager.removeItem(at: directory) }
    }

    private func tripDirectory(_ tripID: String) -> URL {
        root.appendingPathComponent(Self.pathKey(tripID), isDirectory: true)
    }

    private func itemDirectory(tripID: String, item: ItemKey) -> URL {
        tripDirectory(tripID).appendingPathComponent(Self.pathKey(item.token), isDirectory: true)
    }

    private static func pathKey(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public enum ImportError: LocalizedError {
        case unsupported, tooLarge, unreadable

        public var errorDescription: String? {
            switch self {
            case .unsupported: return "PDF 또는 JPG, PNG, HEIC, HEIF 사진만 첨부할 수 있어요."
            case .tooLarge: return "파일 하나당 최대 20MB까지 첨부할 수 있어요."
            case .unreadable: return "파일을 읽을 수 없어요. 파일 앱에서 다시 확인해 주세요."
            }
        }
    }
}
