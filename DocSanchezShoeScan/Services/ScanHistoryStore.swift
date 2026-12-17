import Foundation
import Observation

struct ScanRecord: Codable, Identifiable, Sendable, Equatable {
    var id: UUID
    var shoeID: UUID
    var shoeName: String
    var side: ShoeSide
    var createdAt: Date
    var result: ShoeAnalysisResult
    /// angle.rawValue -> thumbnail filename
    var thumbnails: [String: String]
}

struct ShoeHistoryGroup: Identifiable, Sendable {
    var id: UUID { shoe.id }
    var shoe: ShoeProfile
    /// Newest first.
    var scans: [ScanRecord]
}

/// Local persistence: JSON index in Application Support + JPEG thumbnails on disk.
@MainActor
@Observable
final class ScanHistoryStore {
    private(set) var shoes: [ShoeProfile] = []
    private(set) var scans: [ScanRecord] = []

    let directory: URL
    private var thumbnailsDirectory: URL { directory.appending(path: "Thumbnails", directoryHint: .isDirectory) }
    private var indexURL: URL { directory.appending(path: "scan-history.json") }

    private struct Index: Codable {
        var shoes: [ShoeProfile]
        var scans: [ScanRecord]
    }

    nonisolated static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "DocSanchezShoeScan", directoryHint: .isDirectory)
    }

    init(directory: URL = ScanHistoryStore.defaultDirectory()) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        load()
    }

    // MARK: Shoes

    @discardableResult
    func addShoe(named rawName: String) -> ShoeProfile {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = shoes.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let shoe = ShoeProfile(name: name.isEmpty ? "My Shoe" : name)
        shoes.append(shoe)
        save()
        return shoe
    }

    func deleteShoe(_ shoe: ShoeProfile) {
        for scan in scans where scan.shoeID == shoe.id { removeThumbnails(for: scan) }
        scans.removeAll { $0.shoeID == shoe.id }
        shoes.removeAll { $0.id == shoe.id }
        save()
    }

    // MARK: Scans

    @discardableResult
    func addScan(shoe: ShoeProfile, side: ShoeSide, result: ShoeAnalysisResult,
                 images: [ShoeAngle: CapturedShoeImage], date: Date = Date()) -> ScanRecord {
        if !shoes.contains(where: { $0.id == shoe.id }) { shoes.append(shoe) }
        let id = UUID()
        var thumbs: [String: String] = [:]
        for (angle, img) in images {
            let name = "\(id.uuidString)-\(angle.rawValue).jpg"
            let data = ImageNormalizer.thumbnailJPEG(img.jpegData) ?? img.jpegData
            try? data.write(to: thumbnailsDirectory.appending(path: name), options: .atomic)
            thumbs[angle.rawValue] = name
        }
        let record = ScanRecord(id: id, shoeID: shoe.id, shoeName: shoe.name, side: side,
                                createdAt: date, result: result, thumbnails: thumbs)
        scans.append(record)
        save()
        return record
    }

    func deleteScan(_ record: ScanRecord) {
        removeThumbnails(for: record)
        scans.removeAll { $0.id == record.id }
        save()
    }

    func thumbnailData(for record: ScanRecord, angle: ShoeAngle) -> Data? {
        guard let name = record.thumbnails[angle.rawValue] else { return nil }
        return try? Data(contentsOf: thumbnailsDirectory.appending(path: name))
    }

    /// Scans grouped by shoe. Shoes with scans come first (most recently scanned first), then empty shoes.
    var groups: [ShoeHistoryGroup] {
        let grouped = Dictionary(grouping: scans, by: \.shoeID)
        return shoes
            .map { shoe in
                ShoeHistoryGroup(shoe: shoe, scans: (grouped[shoe.id] ?? []).sorted { $0.createdAt > $1.createdAt })
            }
            .sorted { a, b in
                switch (a.scans.first?.createdAt, b.scans.first?.createdAt) {
                case let (l?, r?): return l > r
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.shoe.createdAt < b.shoe.createdAt
                }
            }
    }

    // MARK: Persistence

    func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let index = try? decoder.decode(Index.self, from: data) {
            shoes = index.shoes
            scans = index.scans
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Index(shoes: shoes, scans: scans)) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: indexURL, options: .atomic)
    }

    private func removeThumbnails(for record: ScanRecord) {
        for name in record.thumbnails.values {
            try? FileManager.default.removeItem(at: thumbnailsDirectory.appending(path: name))
        }
    }

    func resetAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        shoes = []
        scans = []
    }
}
