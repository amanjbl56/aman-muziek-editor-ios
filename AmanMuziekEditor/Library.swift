import Foundation

/// Eén item in de bibliotheek: een origineel nummer of een bewaarde
/// bewerkte versie. Bestanden staan in Documents/Library/Originals of
/// Documents/Library/Edited, hoesfoto's in Documents/Library/Covers,
/// en deze lijst zelf in Documents/Library/library.json.
struct LibraryItem: Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case original
        case edited
    }

    var id: UUID
    var kind: Kind
    var title: String
    var artist: String
    var album: String
    /// Bestandsnaam binnen de map van dit item (Originals/Edited).
    var fileName: String
    /// Bestandsnaam van de hoesfoto in Covers, als die er is.
    var coverFileName: String?
    var duration: Double
    var createdAt: Date
    /// Laatst geopend; nil = niet in Recent.
    var lastOpenedAt: Date?
    /// Bij een bewerkte versie: het origineel waar hij uit komt.
    var sourceItemID: UUID?
    /// De bewerking (alleen zinvol bij .edited).
    var tempo: Double
    var pitchSemitones: Double
    var eqGains: [Double]
    /// Equalizer stond aan bij deze versie (oudere items: aan).
    var eqEnabled: Bool = true
    var volume: Double
    var formatLabel: String
    /// Zichtbaar in de Player-lijst. Uit de Player verwijderen zet
    /// dit op false; het bestand blijft dan in de Bibliotheek.
    var inPlayer: Bool = true
    /// Knippunten in het origineel (alleen bij een geknipte versie).
    var fadeIn: Double? = nil
    var fadeOut: Double? = nil
    var normalize: Bool? = nil
    var slowedFactor: Double? = nil
    var reverbAmount: Double? = nil
    var reverbSpace: String? = nil
    var trimStart: Double? = nil
    var trimEnd: Double? = nil

    /// Labels die de bewerking zichtbaar maken, bijv. "Tempo 150%".
    var badges: [String] {
        var result: [String] = []
        if kind == .edited {
            if abs(tempo - 1.0) > 0.001 {
                result.append("Tempo \(Int((tempo * 100).rounded()))%")
            }
            if abs(pitchSemitones) > 0.001 {
                let value = String(format: "%.1f", pitchSemitones)
                    .replacingOccurrences(of: ".", with: ",")
                    .replacingOccurrences(of: ",0", with: "")
                result.append("Pitch \(pitchSemitones > 0 ? "+" : "")\(value)")
            }
            if eqEnabled {
                if let preset = EQPresets.name(for: eqGains) {
                    if preset != "Normaal" { result.append("EQ \(preset)") }
                } else if eqGains.contains(where: { abs($0) > 0.001 }) {
                    result.append("EQ aangepast")
                }
            }
            if let slowedFactor {
                result.append(reverbAmount != nil
                    ? "Slowed \(Int((slowedFactor * 100).rounded()))% + Reverb"
                    : "Slowed \(Int((slowedFactor * 100).rounded()))%")
            } else if reverbAmount != nil {
                result.append("Reverb")
            }
            if let trimStart, let trimEnd {
                result.append("Geknipt \(Self.timeText(trimStart))–\(Self.timeText(trimEnd))")
            }
            if abs(volume - 1.0) > 0.001 {
                result.append("Volume \(Int((volume * 100).rounded()))%")
            }
            if !formatLabel.isEmpty {
                result.append(formatLabel)
            }
            if result.isEmpty {
                result.append("Bewerkt")
            }
        }
        return result
    }

    static func timeText(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

enum EQPresets {
    static let all: [(name: String, gains: [Double])] = [
        ("Normaal", [0, 0, 0, 0, 0, 0, 0, 0]),
        ("Bas+", [7, 6, 3, 1, 0, 0, 0, 0]),
        ("Helder", [0, 0, 0, 1, 2, 4, 5, 6]),
        ("Stem", [-2, -1, 0, 3, 5, 4, 2, 0]),
        ("Dans", [6, 5, 2, 0, 1, 3, 4, 5])
    ]

    static func name(for gains: [Double]) -> String? {
        let migrated = EQBands.migrated(gains)
        return all.first { preset in
            zip(preset.gains, migrated).allSatisfy { abs($0 - $1) < 0.001 }
        }?.name
    }
}

/// Opslag van de bibliotheek op schijf.
enum LibraryStore {
    static func documents() throws -> URL {
        try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
    }

    static func libraryDir() throws -> URL {
        let dir = try documents().appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func folder(for kind: LibraryItem.Kind) throws -> URL {
        let name = kind == .original ? "Originals" : "Edited"
        let dir = try libraryDir().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func coversDir() throws -> URL {
        let dir = try libraryDir().appendingPathComponent("Covers", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(for item: LibraryItem) -> URL? {
        guard let dir = try? folder(for: item.kind) else { return nil }
        return dir.appendingPathComponent(item.fileName)
    }

    static func coverURL(for item: LibraryItem) -> URL? {
        guard let coverFileName = item.coverFileName,
              let dir = try? coversDir() else { return nil }
        return dir.appendingPathComponent(coverFileName)
    }

    static func loadItems() -> [LibraryItem] {
        guard let dir = try? libraryDir() else { return [] }
        let url = dir.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([LibraryItem].self, from: data)
        else { return [] }
        // Items waarvan het bestand verdwenen is, niet meer tonen.
        return items.filter { item in
            guard let fileURL = fileURL(for: item) else { return false }
            return FileManager.default.fileExists(atPath: fileURL.path)
        }
    }

    static func saveItems(_ items: [LibraryItem]) {
        guard let dir = try? libraryDir(),
              let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: dir.appendingPathComponent("library.json"), options: .atomic)
    }

    /// Cache van bestandsgroottes: rijen vragen dit bij elke render,
    /// en een schijfstat per rij per frame maakte wisselen traag.
    /// Bestandsnamen zijn uniek, dus de grootte verandert niet.
    private static var sizeCache: [String: Int64] = [:]
    private static let sizeCacheLock = NSLock()

    /// Exacte grootte van het bestand van een item, in bytes.
    static func fileSize(for item: LibraryItem) -> Int64 {
        guard let url = fileURL(for: item) else { return 0 }
        sizeCacheLock.lock()
        if let cached = sizeCache[url.path] {
            sizeCacheLock.unlock()
            return cached
        }
        sizeCacheLock.unlock()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        sizeCacheLock.lock()
        sizeCache[url.path] = size.int64Value
        sizeCacheLock.unlock()
        return size.int64Value
    }

    /// Verwijder bestand + hoesfoto van een item.
    static func deleteFiles(for item: LibraryItem) {
        if let fileURL = fileURL(for: item) {
            sizeCacheLock.lock()
            sizeCache.removeValue(forKey: fileURL.path)
            sizeCacheLock.unlock()
            try? FileManager.default.removeItem(at: fileURL)
        }
        if let coverURL = coverURL(for: item) {
            try? FileManager.default.removeItem(at: coverURL)
        }
    }

    /// Bewaar hoesfoto-data en geef de bestandsnaam terug.
    static func saveCover(_ data: Data, itemID: UUID) -> String? {
        guard let dir = try? coversDir() else { return nil }
        let name = "\(itemID.uuidString).jpg"
        do {
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// Unieke bestandsnaam in een map, bijv. "Titel.mp3", "Titel (2).mp3".
    static func uniqueFileName(base: String, ext: String, in dir: URL) -> String {
        var candidate = "\(base).\(ext)"
        var counter = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            candidate = "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        return candidate
    }
}


/// Bestandsgrootte in het Nederlands: alleen MB (2 decimalen,
/// komma), en bij bestanden kleiner dan 1 MB alleen hele KB.
/// Bijv. "4,82 MB" of "482 KB" — bewust geen bytes erbij.
enum FileSizeFormat {
    static func text(bytes: Int64) -> String {
        readable(bytes: bytes)
    }

    static func readable(bytes: Int64) -> String {
        let value = Double(bytes)
        if bytes < 1024 * 1024 {
            return "\(Int((value / 1024).rounded())) KB"
        } else if bytes < 1024 * 1024 * 1024 {
            return dutch(value / (1024 * 1024)) + " MB"
        } else {
            return dutch(value / (1024 * 1024 * 1024)) + " GB"
        }
    }

    private static func dutch(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }
}

extension LibraryItem {
    /// Eigen decoder zodat bibliotheken uit v1/v2 (zonder
    /// eqEnabled-veld) gewoon blijven laden; ontbreekt het veld,
    /// dan stond de equalizer aan.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        artist = try container.decode(String.self, forKey: .artist)
        album = try container.decode(String.self, forKey: .album)
        fileName = try container.decode(String.self, forKey: .fileName)
        coverFileName = try container.decodeIfPresent(String.self, forKey: .coverFileName)
        duration = try container.decode(Double.self, forKey: .duration)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
        sourceItemID = try container.decodeIfPresent(UUID.self, forKey: .sourceItemID)
        tempo = try container.decode(Double.self, forKey: .tempo)
        pitchSemitones = try container.decode(Double.self, forKey: .pitchSemitones)
        eqGains = EQBands.migrated(try container.decode([Double].self, forKey: .eqGains))
        eqEnabled = try container.decodeIfPresent(Bool.self, forKey: .eqEnabled) ?? true
        volume = try container.decode(Double.self, forKey: .volume)
        formatLabel = try container.decode(String.self, forKey: .formatLabel)
        inPlayer = try container.decodeIfPresent(Bool.self, forKey: .inPlayer) ?? true
        fadeIn = try container.decodeIfPresent(Double.self, forKey: .fadeIn)
        fadeOut = try container.decodeIfPresent(Double.self, forKey: .fadeOut)
        normalize = try container.decodeIfPresent(Bool.self, forKey: .normalize)
        slowedFactor = try container.decodeIfPresent(Double.self, forKey: .slowedFactor)
        reverbAmount = try container.decodeIfPresent(Double.self, forKey: .reverbAmount)
        reverbSpace = try container.decodeIfPresent(String.self, forKey: .reverbSpace)
        trimStart = try container.decodeIfPresent(Double.self, forKey: .trimStart)
        trimEnd = try container.decodeIfPresent(Double.self, forKey: .trimEnd)
    }
}
