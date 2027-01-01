import AVFoundation
import Foundation
import LAME

/// Offline export met exact dezelfde keten als het afspelen:
/// speler -> tempo/pitch -> equalizer -> volume.
///
/// Stap 1 rendert de bewerking naar een tijdelijk WAV-bestand (float32).
/// Stap 2 schrijft dat om naar het eindformaat: WAV (16-bit PCM) of
/// MP3 via de meegeleverde LAME-encoder. Normaliseren gebeurt in stap 2,
/// zodat de piek eerst gemeten kan worden.
enum AudioExporter {
    struct ExportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func export(
        sourceURL: URL,
        baseName: String,
        settings: ExportSettings,
        format: ExportFormat,
        metadata: ExportMetadata
    ) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let exportDir = documents.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

        // De gekozen titel is de bestandsnaam (veilig gemaakt).
        let safeBase = sanitizedFileName(baseName)
        let outputURL = exportDir.appendingPathComponent("\(safeBase).\(format.fileExtension)")

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("render-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try renderToTempWAV(sourceURL: sourceURL, settings: settings, format: format, tempURL: tempURL)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        switch format {
        case .wav:
            try writeWAV(tempURL: tempURL, outputURL: outputURL, normalize: settings.normalize, fadeIn: settings.fadeIn, fadeOut: settings.fadeOut)
            // Titel/artiest/album in een LIST/INFO-chunk. Een hoesfoto
            // kan niet standaard in WAV; die werkt volledig bij MP3.
            try MetadataWriter.appendWAVInfo(metadata: metadata, wavURL: outputURL)
        case .mp3:
            let encodedURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mp3-\(UUID().uuidString).mp3")
            defer { try? FileManager.default.removeItem(at: encodedURL) }
            try writeMP3(tempURL: tempURL, outputURL: encodedURL,
                         bitrate: settings.mp3Bitrate, normalize: settings.normalize,
                         fadeIn: settings.fadeIn, fadeOut: settings.fadeOut)
            // ID3v2-tag met titel/artiest/album/hoesfoto ervóór zetten.
            try MetadataWriter.prependID3(metadata: metadata, mp3URL: encodedURL, outputURL: outputURL)
        }
        return outputURL
    }

    /// Maak een titel veilig als bestandsnaam.
    static func sanitizedFileName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            .union(.controlCharacters)
        var cleaned = name.components(separatedBy: illegal).joined(separator: "-")
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if cleaned.count > 100 {
            cleaned = String(cleaned.prefix(100))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        }
        return cleaned.isEmpty ? "muziek" : cleaned
    }

    // MARK: - Stap 1: offline renderen

    private static func renderToTempWAV(
        sourceURL: URL,
        settings: ExportSettings,
        format: ExportFormat,
        tempURL: URL
    ) throws {
        let sourceFile = try AVAudioFile(forReading: sourceURL)
        let sourceRate = sourceFile.processingFormat.sampleRate
        guard sourceRate > 0, sourceFile.length > 0 else {
            throw ExportError(message: "Het bronbestand is leeg of wordt niet ondersteund.")
        }

        // LAME ondersteunt alleen standaard sample rates tot 48 kHz.
        let renderRate: Double
        if format == .mp3 {
            let supported: [Double] = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]
            renderRate = supported.contains(sourceRate) ? sourceRate : 44100
        } else {
            renderRate = sourceRate
        }

        guard let renderFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: renderRate,
            channels: 2,
            interleaved: false
        ) else {
            throw ExportError(message: "Audioformaat voor export kon niet worden gemaakt.")
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: EQBands.count)

        let slowed = settings.slowedEnabled ? settings.slowedFactor : 1.0
        timePitch.rate = Float(settings.tempo * slowed)
        let slowedPitch = slowed > 0 ? 12 * log2(slowed) : 0
        timePitch.pitch = Float((settings.pitchSemitones + slowedPitch) * 100)
        for (index, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = EQBands.frequencies[index]
            band.bandwidth = 1.0
            // EQ uit = bypass: alle banden op 0 dB, ook in de export.
            band.gain = (settings.eqEnabled && index < settings.eqGains.count) ? Float(settings.eqGains[index]) : 0
            band.bypass = false
        }
        eq.globalGain = settings.volume > 0.001 ? Float(20 * log10(settings.volume)) : -96

        let reverb = AVAudioUnitReverb()
        switch settings.reverbSpace {
        case "klein": reverb.loadFactoryPreset(.smallRoom)
        case "kathedraal": reverb.loadFactoryPreset(.cathedral)
        default: reverb.loadFactoryPreset(.largeRoom)
        }
        reverb.wetDryMix = settings.slowedEnabled
            ? Float(min(1, max(0, settings.reverbAmount)) * 100) : 0
        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(reverb)
        engine.connect(player, to: timePitch, format: renderFormat)
        engine.connect(timePitch, to: eq, format: renderFormat)
        engine.connect(eq, to: reverb, format: renderFormat)
        engine.connect(reverb, to: engine.mainMixerNode, format: renderFormat)

        let maxFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: renderFormat, maximumFrameCount: maxFrames)

        let tempSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: renderRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false
        ]
        let tempFile = try AVAudioFile(
            forWriting: tempURL,
            settings: tempSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        // Alleen het geknipte deel renderen (of alles zonder knip).
        let trimStartFrame = AVAudioFramePosition(
            min(max(0, settings.trimStart), Double(sourceFile.length) / sourceRate) * sourceRate
        )
        let trimEndSeconds = settings.trimEnd > 0
            ? min(settings.trimEnd, Double(sourceFile.length) / sourceRate)
            : Double(sourceFile.length) / sourceRate
        let trimFrames = max(
            AVAudioFrameCount(1),
            AVAudioFrameCount(max(0, trimEndSeconds * sourceRate - Double(trimStartFrame)))
        )
        player.scheduleSegment(
            sourceFile,
            startingFrame: trimStartFrame,
            frameCount: trimFrames,
            at: nil
        )
        try engine.start()
        player.play()

        guard let buffer = AVAudioPCMBuffer(pcmFormat: renderFormat, frameCapacity: maxFrames) else {
            engine.stop()
            throw ExportError(message: "Audiobuffer voor export kon niet worden gemaakt.")
        }

        // Verwachte lengte na tempo-aanpassing, plus een korte staart
        // voor de vertraging van het tempo/pitch-effect.
        let expectedFrames = Int64(ceil(Double(trimFrames) / (settings.tempo * slowed) * (renderRate / sourceRate)))
            + Int64(renderRate * (settings.slowedEnabled && settings.reverbAmount > 0.001 ? 1.5 : 0.05))
        var rendered: Int64 = 0

        while rendered < expectedFrames {
            let framesToRender = AVAudioFrameCount(min(Int64(maxFrames), expectedFrames - rendered))
            let status = try engine.renderOffline(framesToRender, to: buffer)
            switch status {
            case .success:
                if buffer.frameLength > 0 {
                    try tempFile.write(from: buffer)
                    rendered += Int64(buffer.frameLength)
                } else {
                    rendered = expectedFrames
                }
            case .insufficientDataFromInputNode:
                rendered = expectedFrames
            case .cannotDoInCurrentContext:
                engine.stop()
                throw ExportError(message: "Exporteren kan nu niet worden uitgevoerd. Probeer het opnieuw.")
            case .error:
                engine.stop()
                throw ExportError(message: "Er ging iets mis tijdens het renderen van de audio.")
            @unknown default:
                engine.stop()
                throw ExportError(message: "Er ging iets mis tijdens het renderen van de audio.")
            }
        }

        player.stop()
        engine.stop()
    }

    // MARK: - Stap 2a: WAV schrijven

    private static func writeWAV(tempURL: URL, outputURL: URL, normalize: Bool, fadeIn: Double, fadeOut: Double) throws {
        let tempFile = try AVAudioFile(forReading: tempURL)
        let sampleRate = tempFile.processingFormat.sampleRate
        let gain = try normalizationGain(tempFile: tempFile, normalize: normalize)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let outputFile = try AVAudioFile(
            forWriting: outputURL,
            settings: settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )

        let totalFrames = tempFile.length
        try processChunks(tempFile: tempFile) { left, right, frameCount, startFrame in
            guard let outBuffer = AVAudioPCMBuffer(
                pcmFormat: outputFile.processingFormat,
                frameCapacity: AVAudioFrameCount(frameCount)
            ), let channels = outBuffer.int16ChannelData else {
                throw ExportError(message: "Audiobuffer voor WAV-export kon niet worden gemaakt.")
            }
            outBuffer.frameLength = AVAudioFrameCount(frameCount)
            let samples = channels[0]
            for i in 0..<frameCount {
                let fade = fadeGain(frame: startFrame + Int64(i), totalFrames: totalFrames,
                                    sampleRate: sampleRate, fadeIn: fadeIn, fadeOut: fadeOut)
                samples[i * 2] = int16Sample(left[i] * gain * fade)
                samples[i * 2 + 1] = int16Sample(right[i] * gain * fade)
            }
            try outputFile.write(from: outBuffer)
        }
    }

    // MARK: - Stap 2b: MP3 schrijven (LAME)

    private static func writeMP3(tempURL: URL, outputURL: URL, bitrate: Int, normalize: Bool, fadeIn: Double, fadeOut: Double) throws {
        let tempFile = try AVAudioFile(forReading: tempURL)
        let sampleRate = Int32(tempFile.processingFormat.sampleRate)
        let gain = try normalizationGain(tempFile: tempFile, normalize: normalize)

        guard let lame = lame_init() else {
            throw ExportError(message: "De MP3-encoder kon niet starten.")
        }
        defer { lame_close(lame) }

        lame_set_in_samplerate(lame, sampleRate)
        lame_set_num_channels(lame, 2)
        lame_set_brate(lame, Int32(bitrate))
        lame_set_quality(lame, 2)
        guard lame_init_params(lame) >= 0 else {
            throw ExportError(message: "De MP3-encoder kon niet worden ingesteld.")
        }

        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outputURL)
        defer { try? handle.close() }

        let totalFrames = tempFile.length
        let rate = tempFile.processingFormat.sampleRate
        try processChunks(tempFile: tempFile) { left, right, frameCount, startFrame in
            var interleaved = [Int16](repeating: 0, count: frameCount * 2)
            for i in 0..<frameCount {
                let fade = fadeGain(frame: startFrame + Int64(i), totalFrames: totalFrames,
                                    sampleRate: rate, fadeIn: fadeIn, fadeOut: fadeOut)
                interleaved[i * 2] = int16Sample(left[i] * gain * fade)
                interleaved[i * 2 + 1] = int16Sample(right[i] * gain * fade)
            }
            let mp3Capacity = Int(1.25 * Double(frameCount)) + 7200
            var mp3Buffer = [UInt8](repeating: 0, count: mp3Capacity)
            let written: Int32 = interleaved.withUnsafeMutableBufferPointer { pcmPtr in
                mp3Buffer.withUnsafeMutableBufferPointer { mp3Ptr in
                    guard let pcmBase = pcmPtr.baseAddress, let mp3Base = mp3Ptr.baseAddress else {
                        return -1
                    }
                    return lame_encode_buffer_interleaved(
                        lame, pcmBase, Int32(frameCount), mp3Base, Int32(mp3Capacity)
                    )
                }
            }
            guard written >= 0 else {
                throw ExportError(message: "MP3-encoderen is mislukt.")
            }
            if written > 0 {
                try handle.write(contentsOf: Data(mp3Buffer.prefix(Int(written))))
            }
        }

        var flushBuffer = [UInt8](repeating: 0, count: 7200)
        let flushed: Int32 = flushBuffer.withUnsafeMutableBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return -1 }
            return lame_encode_flush(lame, base, Int32(7200))
        }
        guard flushed >= 0 else {
            throw ExportError(message: "MP3-encoderen is mislukt bij het afronden.")
        }
        if flushed > 0 {
            try handle.write(contentsOf: Data(flushBuffer.prefix(Int(flushed))))
        }
    }

    // MARK: - Hulp

    /// Leest het gerenderde bestand in blokken en geeft linker- en
    /// rechterkanaal (float) door aan de schrijver.
    private static func processChunks(
        tempFile: AVAudioFile,
        write: (_ left: [Float], _ right: [Float], _ frameCount: Int, _ startFrame: Int64) throws -> Void
    ) throws {
        tempFile.framePosition = 0
        let chunkFrames: AVAudioFrameCount = 8192
        guard let buffer = AVAudioPCMBuffer(pcmFormat: tempFile.processingFormat, frameCapacity: chunkFrames) else {
            throw ExportError(message: "Audiobuffer voor export kon niet worden gemaakt.")
        }
        while tempFile.framePosition < tempFile.length {
            try tempFile.read(into: buffer)
            let frameCount = Int(buffer.frameLength)
            if frameCount == 0 { break }
            guard let channels = buffer.floatChannelData else {
                throw ExportError(message: "De gerenderde audio kon niet worden gelezen.")
            }
            let left = Array(UnsafeBufferPointer(start: channels[0], count: frameCount))
            let right: [Float]
            if tempFile.processingFormat.channelCount > 1 {
                right = Array(UnsafeBufferPointer(start: channels[1], count: frameCount))
            } else {
                right = left
            }
            try write(left, right, frameCount, tempFile.framePosition - Int64(frameCount))
        }
    }

    /// Fade-versterking op een framepositie (lineair in/uit).
    private static func fadeGain(frame: Int64, totalFrames: Int64,
                                 sampleRate: Double, fadeIn: Double, fadeOut: Double) -> Float {
        var gain = 1.0
        if fadeIn > 0 {
            let fadeFrames = fadeIn * sampleRate
            if Double(frame) < fadeFrames { gain = min(gain, Double(frame) / fadeFrames) }
        }
        if fadeOut > 0 {
            let fadeFrames = fadeOut * sampleRate
            let remaining = Double(totalFrames - frame)
            if remaining < fadeFrames { gain = min(gain, max(0, remaining / fadeFrames)) }
        }
        return Float(gain)
    }

    /// Versterking zodat de luidste piek op 99% uitkomt (max. +12 dB),
    /// of 1,0 als normaliseren uit staat.
    private static func normalizationGain(tempFile: AVAudioFile, normalize: Bool) throws -> Float {
        guard normalize else { return 1.0 }
        var peak: Float = 0
        try processChunks(tempFile: tempFile) { left, right, _, _ in
            for sample in left { peak = max(peak, abs(sample)) }
            for sample in right { peak = max(peak, abs(sample)) }
        }
        guard peak > 0 else { return 1.0 }
        return min(0.99 / peak, 4.0)
    }

    private static func int16Sample(_ value: Float) -> Int16 {
        let clamped = min(max(value, -1.0), 1.0)
        return Int16(clamped * 32767)
    }
}
