import AVFoundation
import Foundation
import UIKit

/// Alle instellingen die zowel bij het afspelen als bij het exporteren
/// exact dezelfde audioketen doorlopen.
struct ExportSettings: Sendable {
    var tempo: Double          // 0,5 ... 2,0
    var pitchSemitones: Double // -12 ... +12
    var eqGains: [Double]      // 5 banden, -12 ... +12 dB
    var volume: Double         // 0 ... 1,5
    var normalize: Bool
    var mp3Bitrate: Int        // 128 / 192 / 320
}

enum ExportFormat: Sendable {
    case wav
    case mp3

    var fileExtension: String {
        switch self {
        case .wav: return "wav"
        case .mp3: return "mp3"
        }
    }

    var label: String {
        switch self {
        case .wav: return "WAV"
        case .mp3: return "MP3"
        }
    }
}

/// Frequenties van de 5 equalizerbanden (gedeeld door afspelen en export).
enum EQBands {
    static let frequencies: [Float] = [60, 230, 910, 3600, 14000]
    static let labels: [String] = ["60 Hz", "230 Hz", "910 Hz", "3,6 kHz", "14 kHz"]
}

@MainActor
final class AudioEditorModel: ObservableObject {
    // Bestand
    @Published private(set) var fileURL: URL?
    @Published private(set) var fileName: String = ""
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying: Bool = false

    // Bewerking
    @Published var tempo: Double = 1.0 { didSet { applySettings() } }
    @Published var pitchSemitones: Double = 0 { didSet { applySettings() } }
    @Published var eqGains: [Double] = [0, 0, 0, 0, 0] { didSet { applySettings() } }
    @Published var volume: Double = 1.0 { didSet { applySettings() } }
    @Published var normalize: Bool = true
    @Published var mp3Bitrate: Int = 320

    // Metadata bij het bewaren (vooraf ingevuld uit het bestand)
    @Published var metaTitle: String = ""
    @Published var metaArtist: String = ""
    @Published var metaAlbum: String = ""
    @Published var coverJPEGData: Data?

    // Export / meldingen
    @Published private(set) var isImporting: Bool = false
    @Published private(set) var isExporting: Bool = false
    @Published private(set) var exportedURL: URL?
    @Published private(set) var statusMessage: String?
    @Published var errorMessage: String?

    
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 5)

    private var audioFile: AVAudioFile?
    private var startOffsetTime: Double = 0
    private var scheduleGeneration: Int = 0
    private var timer: Timer?

    init() {
        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(eq)
        for (index, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = EQBands.frequencies[index]
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        applySettings()
        restoreLastImport()
    }

    var hasFile: Bool { fileURL != nil }

    var settingsSnapshot: ExportSettings {
        ExportSettings(
            tempo: tempo,
            pitchSemitones: pitchSemitones,
            eqGains: eqGains,
            volume: volume,
            normalize: normalize,
            mp3Bitrate: mp3Bitrate
        )
    }

    // MARK: - Importeren

    /// Bestand uit Bestanden: decodeer naar een genormaliseerde WAV in
    /// de app (werkt voor vrijwel alle audioformaten én voor video's,
    /// waar alleen het geluid uit wordt gehaald).
    func importFile(from pickedURL: URL) {
        startImport(sourceURL: pickedURL, displayName: pickedURL.lastPathComponent,
                    securityScoped: true, deleteSourceAfter: false)
    }

    /// Video uit Foto's, al gekopieerd naar de sandbox door de kiezer.
    func importFromPhotos(copiedURL: URL, displayName: String) {
        startImport(sourceURL: copiedURL, displayName: displayName,
                    securityScoped: false, deleteSourceAfter: true)
    }

    private func startImport(sourceURL: URL, displayName: String,
                             securityScoped: Bool, deleteSourceAfter: Bool) {
        guard !isImporting, !isExporting else { return }
        isImporting = true
        statusMessage = "Muziek laden…"
        let previousURL = fileURL

        Task {
            do {
                let (normalizedURL, imported) = try await Task.detached(priority: .userInitiated) {
                    let scoped = securityScoped && sourceURL.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { sourceURL.stopAccessingSecurityScopedResource() }
                        if deleteSourceAfter { try? FileManager.default.removeItem(at: sourceURL) }
                    }
                    let metadata = await AudioImporter.readMetadata(sourceURL: sourceURL)
                    let url = try await AudioImporter.normalize(
                        sourceURL: sourceURL, displayName: displayName
                    )
                    return (url, metadata)
                }.value

                try load(url: normalizedURL, displayName: displayName)
                applyImportedMetadata(imported, displayName: displayName)
                UserDefaults.standard.set(normalizedURL.lastPathComponent, forKey: "laatsteImport")
                UserDefaults.standard.set(displayName, forKey: "laatsteImportNaam")
                if let previousURL, previousURL != normalizedURL {
                    try? FileManager.default.removeItem(at: previousURL)
                }
                statusMessage = "“\(fileName)” is geladen. Pas tempo, pitch en equalizer aan en exporteer daarna."
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = nil
            }
            isImporting = false
        }
    }

    /// Vul titel/artiest/album/hoes vooraf in: uit het bestand als het
    /// die heeft, anders de bestandsnaam als titel.
    private func applyImportedMetadata(_ imported: ImportedMetadata, displayName: String) {
        let baseName = (displayName as NSString).deletingPathExtension
        metaTitle = imported.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? imported.title!
            : baseName
        metaArtist = imported.artist ?? ""
        metaAlbum = imported.album ?? ""
        if let artwork = imported.artworkData, let image = UIImage(data: artwork) {
            coverJPEGData = CoverPhotoPicker.jpegData(from: image)
        } else {
            coverJPEGData = nil
        }
    }

    private func restoreLastImport() {
        guard let name = UserDefaults.standard.string(forKey: "laatsteImport") else { return }
        guard let documents = try? FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) else { return }
        let url = documents.appendingPathComponent("Import", isDirectory: true)
            .appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let displayName = UserDefaults.standard.string(forKey: "laatsteImportNaam") ?? name
        try? load(url: url, displayName: displayName)
        if hasFile {
            metaTitle = (displayName as NSString).deletingPathExtension
        }
    }

    private func load(url: URL, displayName: String) throws {
        let file = try AVAudioFile(forReading: url)
        let sampleRate = file.processingFormat.sampleRate
        let channels = min(AVAudioChannelCount(2), file.processingFormat.channelCount)
        guard sampleRate > 0, file.length > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)
        else {
            throw NSError(domain: "AmanMuziekEditor", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Het audiobestand lijkt leeg of wordt niet ondersteund."
            ])
        }

        stopPlayback()
        engine.stop()
        engine.disconnectNodeOutput(player)
        engine.disconnectNodeOutput(timePitch)
        engine.disconnectNodeOutput(eq)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: engine.mainMixerNode, format: format)

        audioFile = file
        fileURL = url
        fileName = displayName
        duration = Double(file.length) / sampleRate
        currentTime = 0
        exportedURL = nil
        applySettings()
        scheduleSegment(from: 0)
    }

    // MARK: - Afspelen

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard audioFile != nil else { return }
        if currentTime >= duration - 0.05 {
            scheduleSegment(from: 0)
            currentTime = 0
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            player.play()
            isPlaying = true
            startTimer()
        } catch {
            errorMessage = "Afspelen lukt niet.\n\n(\(error.localizedDescription))"
        }
    }

    func pause() {
        updateCurrentTime()
        player.pause()
        isPlaying = false
        stopTimer()
    }

    func seek(to time: Double) {
        guard audioFile != nil else { return }
        let clamped = min(max(0, time), max(0, duration - 0.01))
        let wasPlaying = isPlaying
        scheduleSegment(from: clamped)
        currentTime = clamped
        if wasPlaying {
            do {
                if !engine.isRunning {
                    engine.prepare()
                    try engine.start()
                }
                player.play()
            } catch {
                isPlaying = false
                errorMessage = "Afspelen lukt niet.\n\n(\(error.localizedDescription))"
            }
        }
    }

    private func stopPlayback() {
        scheduleGeneration += 1
        player.stop()
        isPlaying = false
        stopTimer()
    }

    private func scheduleSegment(from time: Double) {
        guard let file = audioFile else { return }
        scheduleGeneration += 1
        let generation = scheduleGeneration
        player.stop()

        let sampleRate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(time * sampleRate)
        let remaining = file.length - startFrame
        guard remaining > 0 else { return }
        startOffsetTime = time

        player.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: AVAudioFrameCount(remaining),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.scheduleGeneration == generation else { return }
                self.isPlaying = false
                self.currentTime = self.duration
                self.stopTimer()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateCurrentTime()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func updateCurrentTime() {
        guard isPlaying, let file = audioFile,
              let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime)
        else { return }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return }
        let position = startOffsetTime + Double(playerTime.sampleTime) / sampleRate
        currentTime = min(max(0, position), duration)
    }

    // MARK: - Instellingen

    private func applySettings() {
        timePitch.rate = Float(tempo)
        timePitch.pitch = Float(pitchSemitones * 100)
        for (index, band) in eq.bands.enumerated() where index < eqGains.count {
            band.gain = Float(eqGains[index])
        }
        eq.globalGain = volume > 0.001 ? Float(20 * log10(volume)) : -96
    }

    func applyPreset(_ gains: [Double]) {
        eqGains = gains
    }

    func resetAll() {
        tempo = 1.0
        pitchSemitones = 0
        eqGains = [0, 0, 0, 0, 0]
        volume = 1.0
        statusMessage = "Alle instellingen staan weer op normaal."
    }

    // MARK: - Exporteren

    func export(format: ExportFormat) {
        guard let sourceURL = fileURL, !isExporting else { return }
        isExporting = true
        exportedURL = nil
        statusMessage = "Bezig met exporteren als \(format.label)…"

        let settings = settingsSnapshot
        // De gekozen titel wordt de bestandsnaam; leeg = originele naam.
        let chosenTitle = metaTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = chosenTitle.isEmpty
            ? (fileName as NSString).deletingPathExtension
            : chosenTitle
        let metadata = ExportMetadata(
            title: chosenTitle.isEmpty ? baseName : chosenTitle,
            artist: metaArtist.trimmingCharacters(in: .whitespacesAndNewlines),
            album: metaAlbum.trimmingCharacters(in: .whitespacesAndNewlines),
            coverJPEGData: coverJPEGData
        )

        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try AudioExporter.export(
                        sourceURL: sourceURL,
                        baseName: baseName,
                        settings: settings,
                        format: format,
                        metadata: metadata
                    )
                }.value
                exportedURL = url
                statusMessage = "Klaar: \(url.lastPathComponent). Tik op “Deel / bewaar” om het bestand in Bestanden te zetten of te delen."
            } catch {
                errorMessage = "Exporteren als \(format.label) is mislukt.\n\n(\(error.localizedDescription))"
                statusMessage = nil
            }
            isExporting = false
        }
    }
}
