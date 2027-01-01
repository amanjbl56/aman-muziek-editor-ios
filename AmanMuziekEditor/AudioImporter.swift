import AVFoundation
import CoreMedia
import Foundation

/// Importpijplijn: elk gekozen bestand (audio of video) wordt eerst
/// gedecodeerd naar een genormaliseerd WAV-bestand (16-bit PCM stereo)
/// in de app-sandbox. Daarna werken afspelen, bewerken en exporteren
/// altijd op dat ene bestand, ongeacht het oorspronkelijke formaat.
///
/// Route 1: AVAudioFile — dekt de audioformaten die Core Audio kan openen
/// (MP3, WAV, M4A/AAC, FLAC, AIFF, CAF, AMR, ...).
/// Route 2: AVAssetReader op alleen de audiotrack — haalt het geluid uit
/// video's en containers (MP4, MOV, M4V, 3GP, ...).
/// Lukt geen van beide (bijv. OGG/Opus, WMA, MKV: iOS heeft daar geen
/// decoder voor), dan volgt een eerlijke Nederlandse foutmelding.
/// Metadata uit het originele bestand, om de velden bij het bewaren
/// vooraf in te vullen. Alles optioneel: niet elk formaat heeft dit.
struct ImportedMetadata: Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var artworkData: Data?
}

enum AudioImporter {
    struct ImportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Lees titel/artiest/album/hoes uit het bronbestand als die erin
    /// zitten. Faalt stil (lege metadata) als dat niet lukt.
    static func readMetadata(sourceURL: URL) async -> ImportedMetadata {
        var result = ImportedMetadata()
        let asset = AVURLAsset(url: sourceURL)
        guard let items = try? await asset.load(.commonMetadata) else { return result }
        for item in items {
            switch item.commonKey {
            case .commonKeyTitle:
                if let value = try? await item.load(.stringValue) { result.title = value }
            case .commonKeyArtist:
                if let value = try? await item.load(.stringValue) { result.artist = value }
            case .commonKeyAlbumName:
                if let value = try? await item.load(.stringValue) { result.album = value }
            case .commonKeyArtwork:
                if let value = try? await item.load(.dataValue) { result.artworkData = value }
            default:
                break
            }
        }
        return result
    }

    /// Extensies die vrijwel altijd een container/video zijn: die gaan
    /// direct via de audiotrack-route.
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp", "3gpp", "3g2", "avi", "mkv", "webm",
        "ts", "mts", "m2ts", "mpg", "mpeg", "wmv", "flv"
    ]

    /// Decodeer `sourceURL` naar een WAV in Documents/Import en geef
    /// die URL terug. De aanroeper houdt security-scoped toegang open
    /// zolang deze functie loopt.
    static func normalize(sourceURL: URL, displayName: String) async throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let importDir = documents.appendingPathComponent("Import", isDirectory: true)
        try FileManager.default.createDirectory(at: importDir, withIntermediateDirectories: true)

        let base = sanitizedBaseName(displayName)
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let destination = importDir.appendingPathComponent("\(base)-\(suffix).wav")

        let ext = sourceURL.pathExtension.lowercased()
        do {
            if videoExtensions.contains(ext) {
                try await decodeAudioTrack(sourceURL: sourceURL, destination: destination)
            } else {
                do {
                    try decodeAudioFile(sourceURL: sourceURL, destination: destination)
                } catch {
                    // Misschien toch een container met een andere extensie.
                    try? FileManager.default.removeItem(at: destination)
                    try await decodeAudioTrack(sourceURL: sourceURL, destination: destination)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw ImportError(message: unsupportedMessage(displayName: displayName, ext: ext))
        }
        return destination
    }

    private static func unsupportedMessage(displayName: String, ext: String) -> String {
        let formatText = ext.isEmpty ? "dit bestand" : "een .\(ext)-bestand"
        return """
        “\(displayName)” kon niet worden geopend: iOS kan \(formatText) niet decoderen, \
        of het bestand bevat geen bruikbaar geluid.

        Wat wel werkt: MP3, WAV, M4A/AAC, FLAC, AIFF, CAF, AMR en video's \
        zoals MP4, MOV en M4V (daar haalt de app het geluid uit). \
        OGG/Opus, WMA en MKV kan iOS helaas niet openen; zet zo'n bestand \
        eerst om naar MP3 of M4A en kies het dan opnieuw.
        """
    }

    private static func sanitizedBaseName(_ displayName: String) -> String {
        var base = (displayName as NSString).deletingPathExtension
        base = base.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? "muziek" : base
    }

    // MARK: - Route 1: AVAudioFile (pure audioformaten)

    private static func decodeAudioFile(sourceURL: URL, destination: URL) throws {
        let sourceFile = try AVAudioFile(forReading: sourceURL)
        let sourceFormat = sourceFile.processingFormat
        guard sourceFormat.sampleRate > 0, sourceFile.length > 0 else {
            throw ImportError(message: "Leeg audiobestand.")
        }

        let outputFile = try makeWAVFile(at: destination, sampleRate: sourceFormat.sampleRate)
        let chunkFrames: AVAudioFrameCount = 16384
        guard let readBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkFrames),
              let writeBuffer = AVAudioPCMBuffer(pcmFormat: outputFile.processingFormat, frameCapacity: chunkFrames),
              let outSamples = writeBuffer.int16ChannelData
        else {
            throw ImportError(message: "Audiobuffer kon niet worden gemaakt.")
        }

        var framesWritten: Int64 = 0
        while sourceFile.framePosition < sourceFile.length {
            try sourceFile.read(into: readBuffer)
            let frameCount = Int(readBuffer.frameLength)
            if frameCount == 0 { break }
            guard let channels = readBuffer.floatChannelData else {
                throw ImportError(message: "Audio kon niet worden gelezen.")
            }
            let left = channels[0]
            let right = sourceFormat.channelCount > 1 ? channels[1] : channels[0]
            writeBuffer.frameLength = AVAudioFrameCount(frameCount)
            let samples = outSamples[0]
            for i in 0..<frameCount {
                samples[i * 2] = int16Sample(left[i])
                samples[i * 2 + 1] = int16Sample(right[i])
            }
            try outputFile.write(from: writeBuffer)
            framesWritten += Int64(frameCount)
        }
        guard framesWritten > 0 else {
            throw ImportError(message: "Geen geluid gevonden in dit bestand.")
        }
    }

    // MARK: - Route 2: audiotrack uit video/container

    private static func decodeAudioTrack(sourceURL: URL, destination: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw ImportError(message: "Geen audiotrack in dit bestand.")
        }

        var sampleRate = 44100.0
        if let descriptions = try? await track.load(.formatDescriptions),
           let first = descriptions.first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(first) {
            let rate = basic.pointee.mSampleRate
            if rate > 0 { sampleRate = rate }
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw ImportError(message: "Audiotrack kan niet worden gelezen.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw ImportError(message: "Audiotrack kan niet worden gelezen.")
        }

        let outputFile = try makeWAVFile(at: destination, sampleRate: sampleRate)
        var framesWritten: Int64 = 0

        while reader.status == .reading {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
            guard frameCount > 0 else { continue }

            var blockBuffer: CMBlockBuffer?
            var bufferList = AudioBufferList()
            let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                sampleBuffer,
                bufferListSizeNeededOut: nil,
                bufferListOut: &bufferList,
                bufferListSize: MemoryLayout<AudioBufferList>.size,
                blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil,
                flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
                blockBufferOut: &blockBuffer
            )
            guard status == noErr,
                  let data = bufferList.mBuffers.mData,
                  bufferList.mBuffers.mDataByteSize > 0,
                  let writeBuffer = AVAudioPCMBuffer(
                      pcmFormat: outputFile.processingFormat,
                      frameCapacity: AVAudioFrameCount(frameCount)
                  ),
                  let outSamples = writeBuffer.int16ChannelData
            else {
                continue
            }
            let byteCount = min(
                Int(bufferList.mBuffers.mDataByteSize),
                frameCount * 2 * MemoryLayout<Int16>.size
            )
            writeBuffer.frameLength = AVAudioFrameCount(frameCount)
            memcpy(outSamples[0], data, byteCount)
            try outputFile.write(from: writeBuffer)
            framesWritten += Int64(frameCount)
        }

        if reader.status == .failed {
            throw ImportError(message: "Audiotrack lezen is mislukt.")
        }
        guard framesWritten > 0 else {
            throw ImportError(message: "Geen geluid gevonden in dit bestand.")
        }
    }

    // MARK: - Hulp

    private static func makeWAVFile(at url: URL, sampleRate: Double) throws -> AVAudioFile {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        return try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
    }

    private static func int16Sample(_ value: Float) -> Int16 {
        let clamped = min(max(value, -1.0), 1.0)
        return Int16(clamped * 32767)
    }
}
