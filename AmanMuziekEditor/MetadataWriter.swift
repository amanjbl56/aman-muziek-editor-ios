import Foundation

/// Metadata die bij het bewaren in het geëxporteerde bestand wordt
/// geschreven. De hoesfoto is JPEG-data (alleen MP3 kan die bewaren).
struct ExportMetadata: Sendable {
    var title: String
    var artist: String
    var album: String
    var coverJPEGData: Data?
}

/// Schrijft metadata in geëxporteerde bestanden:
/// - MP3: ID3v2.3-tag vóór de audiodata (TIT2/TPE1/TALB/APIC).
/// - WAV: LIST/INFO-chunk achteraan (INAM/IART/IPRD), RIFF-grootte
///   wordt bijgewerkt. Een hoesfoto past niet standaard in WAV.
enum MetadataWriter {

    // MARK: - MP3 (ID3v2.3)

    /// Bouw de ID3v2.3-tag. Leeg als er helemaal geen metadata is.
    /// Tekstframes gebruiken UTF-16LE met BOM (encoding-byte 1), zodat
    /// ook tekens buiten ASCII goed overkomen. Frame-groottes zijn in
    /// v2.3 gewone 32-bit getallen; alleen de tag-grootte in de header
    /// is synchsafe (7 bits per byte).
    static func id3v2Tag(metadata: ExportMetadata) -> Data {
        var frames = Data()
        frames.append(textFrame(id: "TIT2", text: metadata.title))
        frames.append(textFrame(id: "TPE1", text: metadata.artist))
        frames.append(textFrame(id: "TALB", text: metadata.album))
        if let cover = metadata.coverJPEGData, !cover.isEmpty {
            frames.append(coverFrame(jpegData: cover))
        }
        guard !frames.isEmpty else { return Data() }

        var tag = Data()
        tag.append(contentsOf: Array("ID3".utf8))
        tag.append(contentsOf: [3, 0, 0]) // versie 2.3, geen flags
        tag.append(synchsafe(frames.count))
        tag.append(frames)
        return tag
    }

    private static func textFrame(id: String, text: String) -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        var payload = Data([1]) // UTF-16 met BOM
        payload.append(contentsOf: [0xFF, 0xFE]) // BOM: little-endian
        payload.append(trimmed.data(using: .utf16LittleEndian) ?? Data())
        return frame(id: id, payload: payload)
    }

    private static func coverFrame(jpegData: Data) -> Data {
        var payload = Data([0]) // encoding: ISO-8859-1 (mime/beschrijving)
        payload.append(contentsOf: Array("image/jpeg".utf8))
        payload.append(0) // einde mime-type
        payload.append(3) // picture type: voorkant hoes
        payload.append(0) // lege beschrijving, afgesloten met 0
        payload.append(jpegData)
        return frame(id: "APIC", payload: payload)
    }

    private static func frame(id: String, payload: Data) -> Data {
        var frame = Data()
        frame.append(contentsOf: Array(id.utf8))
        frame.append(bigEndian32(payload.count)) // v2.3: niet synchsafe
        frame.append(contentsOf: [0, 0]) // geen frame-flags
        frame.append(payload)
        return frame
    }

    private static func synchsafe(_ value: Int) -> Data {
        Data([
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ])
    }

    private static func bigEndian32(_ value: Int) -> Data {
        Data([
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ])
    }

    /// Zet de ID3-tag vóór een bestaand MP3-bestand en schrijf het
    /// resultaat naar `outputURL`.
    static func prependID3(metadata: ExportMetadata, mp3URL: URL, outputURL: URL) throws {
        let tag = id3v2Tag(metadata: metadata)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        guard !tag.isEmpty else {
            try FileManager.default.copyItem(at: mp3URL, to: outputURL)
            return
        }
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let writer = try FileHandle(forWritingTo: outputURL)
        defer { try? writer.close() }
        try writer.write(contentsOf: tag)
        let reader = try FileHandle(forReadingFrom: mp3URL)
        defer { try? reader.close() }
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            try writer.write(contentsOf: chunk)
        }
    }

    // MARK: - WAV (LIST/INFO)

    /// Voeg een LIST/INFO-chunk toe aan het einde van een WAV-bestand
    /// en werk de RIFF-grootte bij. Zonder metadata gebeurt er niets.
    static func appendWAVInfo(metadata: ExportMetadata, wavURL: URL) throws {
        var subChunks = Data()
        subChunks.append(infoSubChunk(id: "INAM", text: metadata.title))
        subChunks.append(infoSubChunk(id: "IART", text: metadata.artist))
        subChunks.append(infoSubChunk(id: "IPRD", text: metadata.album))
        guard !subChunks.isEmpty else { return }

        var list = Data()
        list.append(contentsOf: Array("LIST".utf8))
        list.append(littleEndian32(4 + subChunks.count))
        list.append(contentsOf: Array("INFO".utf8))
        list.append(subChunks)
        if list.count % 2 == 1 { list.append(0) } // chunks zijn even

        let handle = try FileHandle(forUpdating: wavURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        try handle.write(contentsOf: list)
        // RIFF-grootte (bytes 4..<8) = totale bestandsgrootte - 8.
        let riffSize = Int(end) + list.count - 8
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: littleEndian32(riffSize))
    }

    private static func infoSubChunk(id: String, text: String) -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }
        var payload = trimmed.data(using: .utf8) ?? Data()
        payload.append(0) // null-afgesloten
        var chunk = Data()
        chunk.append(contentsOf: Array(id.utf8))
        chunk.append(littleEndian32(payload.count))
        chunk.append(payload)
        if payload.count % 2 == 1 { chunk.append(0) }
        return chunk
    }

    private static func littleEndian32(_ value: Int) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ])
    }
}
