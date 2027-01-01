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
    var fadeIn: Double         // seconden
    var fadeOut: Double        // seconden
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
    @Published private(set) var sampleRate: Double = 44100
    /// Exacte grootte van het geopende bestand, in bytes.
    @Published private(set) var currentFileSize: Int64 = 0
    /// Exacte grootte van de laatste export, in bytes.
    @Published private(set) var exportedFileSize: Int64 = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying: Bool = false

    // Bewerking
    @Published var tempo: Double = 1.0 { didSet { applySettings(); saveLastSettings() } }
    @Published var pitchSemitones: Double = 0 { didSet { applySettings(); saveLastSettings() } }
    @Published var eqGains: [Double] = [0, 0, 0, 0, 0] { didSet { applySettings(); saveLastSettings() } }
    @Published var volume: Double = 1.0 { didSet { applySettings(); saveLastSettings() } }
    @Published var normalize: Bool = true { didSet { saveLastSettings() } }
    @Published var mp3Bitrate: Int = 320 { didSet { saveLastSettings() } }
    @Published var fadeIn: Double = 0 { didSet { saveLastSettings() } }
    @Published var fadeOut: Double = 0 { didSet { saveLastSettings() } }
    /// A/B-vergelijking: true = origineel horen, zonder bewerking.
    @Published var hearOriginal: Bool = false { didSet { applySettings() } }

    // Bibliotheek (Origineel / Bewerkt / Recent)
    @Published private(set) var libraryItems: [LibraryItem] = []
    private(set) var currentItemID: UUID?
    private(set) var currentSourceItemID: UUID?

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
        libraryItems = LibraryStore.loadItems()
        loadLastSettings()
        applySettings()
        restoreLastImport()
    }

    // MARK: - Laatste instellingen onthouden

    private func saveLastSettings() {
        let defaults = UserDefaults.standard
        defaults.set(tempo, forKey: "laatsteTempo")
        defaults.set(pitchSemitones, forKey: "laatstePitch")
        defaults.set(eqGains, forKey: "laatsteEQ")
        defaults.set(volume, forKey: "laatsteVolume")
        defaults.set(normalize, forKey: "laatsteNormaliseren")
        defaults.set(mp3Bitrate, forKey: "laatsteBitrate")
        defaults.set(fadeIn, forKey: "laatsteFadeIn")
        defaults.set(fadeOut, forKey: "laatsteFadeOut")
    }

    private func loadLastSettings() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "laatsteTempo") != nil {
            tempo = defaults.double(forKey: "laatsteTempo")
            pitchSemitones = defaults.double(forKey: "laatstePitch")
            if let eq = defaults.array(forKey: "laatsteEQ") as? [Double], eq.count == 5 {
                eqGains = eq
            }
            volume = defaults.double(forKey: "laatsteVolume")
            normalize = defaults.bool(forKey: "laatsteNormaliseren")
            let bitrate = defaults.integer(forKey: "laatsteBitrate")
            if [128, 192, 320].contains(bitrate) { mp3Bitrate = bitrate }
            fadeIn = defaults.double(forKey: "laatsteFadeIn")
            fadeOut = defaults.double(forKey: "laatsteFadeOut")
        }
    }

    var hasFile: Bool { fileURL != nil }

    var settingsSnapshot: ExportSettings {
        ExportSettings(
            tempo: tempo,
            pitchSemitones: pitchSemitones,
            eqGains: eqGains,
            volume: volume,
            normalize: normalize,
            mp3Bitrate: mp3Bitrate,
            fadeIn: fadeIn,
            fadeOut: fadeOut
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

                // Bewaar als origineel in de bibliotheek (map Origineel).
                let item = try storeOriginal(normalizedURL: normalizedURL,
                                             displayName: displayName,
                                             imported: imported)
                try load(url: LibraryStore.fileURL(for: item) ?? normalizedURL,
                         displayName: displayName)
                currentItemID = item.id
                currentSourceItemID = item.id
                applyImportedMetadata(imported, displayName: displayName)
                if let index = libraryItems.firstIndex(where: { $0.id == item.id }) {
                    libraryItems[index].duration = duration
                    persistLibrary()
                }
                markOpened(item.id)
                UserDefaults.standard.set(item.id.uuidString, forKey: "huidigItem")
                statusMessage = "“\(fileName)” is geladen en staat in de map Origineel. Pas tempo, pitch en equalizer aan en bewaar daarna je versie."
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
        if let idString = UserDefaults.standard.string(forKey: "huidigItem"),
           let id = UUID(uuidString: idString),
           let item = libraryItems.first(where: { $0.id == id }),
           let url = LibraryStore.fileURL(for: item) {
            try? load(url: url, displayName: item.title)
            if hasFile {
                currentItemID = item.id
                currentSourceItemID = item.kind == .original ? item.id : item.sourceItemID
                metaTitle = item.title
                metaArtist = item.artist
                metaAlbum = item.album
                if let coverURL = LibraryStore.coverURL(for: item) {
                    coverJPEGData = try? Data(contentsOf: coverURL)
                }
            }
            return
        }
        // Oude v1-import als terugval.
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
        self.sampleRate = sampleRate
        currentFileSize = Self.fileSize(of: url)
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
        if hearOriginal {
            timePitch.rate = 1
            timePitch.pitch = 0
            for band in eq.bands { band.gain = 0 }
            eq.globalGain = 0
            return
        }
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


    // MARK: - Bibliotheek (Origineel / Bewerkt / Recent)

    var originalItems: [LibraryItem] {
        libraryItems.filter { $0.kind == .original }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var editedItems: [LibraryItem] {
        libraryItems.filter { $0.kind == .edited }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var recentItems: [LibraryItem] {
        libraryItems.filter { $0.lastOpenedAt != nil }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
    }

    private func persistLibrary() {
        LibraryStore.saveItems(libraryItems)
    }

    private func markOpened(_ id: UUID) {
        if let index = libraryItems.firstIndex(where: { $0.id == id }) {
            libraryItems[index].lastOpenedAt = Date()
            persistLibrary()
        }
    }

    /// Verplaats de genormaliseerde import naar map Origineel en maak
    /// er een bibliotheekitem van.
    private func storeOriginal(normalizedURL: URL, displayName: String,
                               imported: ImportedMetadata) throws -> LibraryItem {
        let id = UUID()
        let dir = try LibraryStore.folder(for: .original)
        let base = AudioExporter.sanitizedFileName(
            (displayName as NSString).deletingPathExtension
        )
        let fileName = LibraryStore.uniqueFileName(base: base, ext: "wav", in: dir)
        let destination = dir.appendingPathComponent(fileName)
        try FileManager.default.moveItem(at: normalizedURL, to: destination)

        var coverFileName: String?
        if let artwork = imported.artworkData, let image = UIImage(data: artwork),
           let jpeg = CoverPhotoPicker.jpegData(from: image) {
            coverFileName = LibraryStore.saveCover(jpeg, itemID: id)
        }

        let title = imported.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = LibraryItem(
            id: id, kind: .original,
            title: (title?.isEmpty == false) ? title! : (displayName as NSString).deletingPathExtension,
            artist: imported.artist ?? "", album: imported.album ?? "",
            fileName: fileName, coverFileName: coverFileName,
            duration: 0, createdAt: Date(), lastOpenedAt: Date(),
            sourceItemID: nil, tempo: 1, pitchSemitones: 0,
            eqGains: [0, 0, 0, 0, 0], volume: 1, formatLabel: ""
        )
        libraryItems.append(item)
        persistLibrary()
        return item
    }

    /// Open een item om af te spelen zoals het is (geen extra bewerking).
    func playLibraryItem(_ item: LibraryItem) {
        guard let url = LibraryStore.fileURL(for: item) else { return }
        do {
            try load(url: url, displayName: item.title)
            currentItemID = item.id
            currentSourceItemID = item.kind == .original ? item.id : item.sourceItemID
            tempo = 1; pitchSemitones = 0; eqGains = [0, 0, 0, 0, 0]; volume = 1
            hearOriginal = false
            metaTitle = item.title; metaArtist = item.artist; metaAlbum = item.album
            coverJPEGData = LibraryStore.coverURL(for: item).flatMap { try? Data(contentsOf: $0) }
            markOpened(item.id)
            UserDefaults.standard.set(item.id.uuidString, forKey: "huidigItem")
            play()
        } catch {
            errorMessage = "Dit nummer kon niet worden geopend.\n\n(\(error.localizedDescription))"
        }
    }

    /// Open een item om opnieuw te bewerken: bij een bewerkte versie
    /// wordt het origineel geladen met de bewaarde instellingen,
    /// zodat de bewerking niet dubbel wordt toegepast.
    func editLibraryItem(_ item: LibraryItem) {
        let sourceItem = item.kind == .edited
            ? libraryItems.first(where: { $0.id == item.sourceItemID })
            : item
        guard let loadItem = sourceItem ?? (item.kind == .original ? item : nil),
              let url = LibraryStore.fileURL(for: loadItem) else {
            // Origineel is weg: bewerk dan de bewaarde versie zelf, neutraal.
            playLibraryItem(item)
            pause()
            statusMessage = "Het origineel van deze versie is verwijderd; je bewerkt nu de bewaarde versie zelf."
            return
        }
        do {
            try load(url: url, displayName: loadItem.title)
            currentItemID = loadItem.id
            currentSourceItemID = loadItem.id
            if item.kind == .edited {
                tempo = item.tempo
                pitchSemitones = item.pitchSemitones
                eqGains = item.eqGains.count == 5 ? item.eqGains : [0, 0, 0, 0, 0]
                volume = item.volume
            } else {
                tempo = 1; pitchSemitones = 0; eqGains = [0, 0, 0, 0, 0]; volume = 1
            }
            hearOriginal = false
            metaTitle = item.title; metaArtist = item.artist; metaAlbum = item.album
            coverJPEGData = LibraryStore.coverURL(for: item).flatMap { try? Data(contentsOf: $0) }
            markOpened(item.id)
            UserDefaults.standard.set(loadItem.id.uuidString, forKey: "huidigItem")
            statusMessage = "“\(item.title)” staat klaar om te bewerken."
        } catch {
            errorMessage = "Dit nummer kon niet worden geopend.\n\n(\(error.localizedDescription))"
        }
    }

    func renameLibraryItem(_ item: LibraryItem, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = libraryItems.firstIndex(where: { $0.id == item.id }) else { return }
        libraryItems[index].title = trimmed
        persistLibrary()
        if currentItemID == item.id {
            metaTitle = trimmed
            fileName = trimmed
        }
    }

    /// Verwijder één item inclusief bestand en hoesfoto.
    func deleteLibraryItem(_ item: LibraryItem) {
        LibraryStore.deleteFiles(for: item)
        libraryItems.removeAll { $0.id == item.id }
        persistLibrary()
        if currentItemID == item.id || currentSourceItemID == item.id {
            clearEditor()
        }
        statusMessage = "“\(item.title)” is verwijderd."
    }

    /// Maak een hele map leeg (met bevestiging in de UI).
    func clearFolder(_ kind: LibraryItem.Kind) {
        let doomed = libraryItems.filter { $0.kind == kind }
        for item in doomed { LibraryStore.deleteFiles(for: item) }
        libraryItems.removeAll { $0.kind == kind }
        persistLibrary()
        if let currentItemID,
           doomed.contains(where: { $0.id == currentItemID || $0.id == currentSourceItemID }) {
            clearEditor()
        }
        statusMessage = kind == .original
            ? "De map Origineel is leeggemaakt."
            : "De map Bewerkt is leeggemaakt."
    }

    /// Wis alleen de recente lijst; bewaarde versies blijven staan.
    func clearRecent() {
        for index in libraryItems.indices {
            libraryItems[index].lastOpenedAt = nil
        }
        persistLibrary()
        statusMessage = "De recente lijst is gewist. Je muziek in Origineel en Bewerkt blijft staan."
    }

    private func clearEditor() {
        stopPlayback()
        engine.stop()
        audioFile = nil
        fileURL = nil
        fileName = ""
        duration = 0
        currentTime = 0
        exportedURL = nil
        exportedFileSize = 0
        currentFileSize = 0
        currentItemID = nil
        currentSourceItemID = nil
        UserDefaults.standard.removeObject(forKey: "huidigItem")
    }

    static func fileSize(of url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// Duur na tempo-aanpassing.
    var editedDuration: Double {
        tempo > 0 ? duration / tempo : duration
    }

    /// Verwachte WAV-grootte: exact te berekenen (16-bit stereo PCM
    /// plus header en INFO-chunk met de metadata).
    var expectedWAVSize: Int64 {
        let frames = Int64(editedDuration * sampleRate)
        var infoBytes: Int64 = 0
        for text in [metaTitle, metaArtist, metaAlbum] {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                var payload = Int64(trimmed.utf8.count) + 1
                if payload % 2 == 1 { payload += 1 }
                infoBytes += 8 + payload
            }
        }
        let listBytes: Int64 = infoBytes > 0 ? 12 + infoBytes : 0
        return 44 + frames * 2 * 2 + listBytes
    }

    /// Verwachte MP3-grootte: schatting uit bitrate × duur plus de
    /// ID3-tag (inclusief hoesfoto).
    var expectedMP3Size: Int64 {
        let audioBytes = Int64(Double(mp3Bitrate) * 1000.0 / 8.0 * editedDuration)
        var tagBytes: Int64 = 10
        for text in [metaTitle, metaArtist, metaAlbum] {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                tagBytes += 10 + 1 + 2 + Int64(trimmed.utf16.count) * 2
            }
        }
        if let cover = coverJPEGData {
            tagBytes += 10 + 1 + 10 + 1 + 1 + 1 + Int64(cover.count)
        }
        return audioBytes + tagBytes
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
                let storedURL = storeEditedVersion(exportedURL: url, format: format,
                                                   metadata: metadata, settings: settings)
                exportedURL = storedURL
                exportedFileSize = Self.fileSize(of: storedURL)
                statusMessage = "Klaar: \(storedURL.lastPathComponent) (\(FileSizeFormat.text(bytes: exportedFileSize))) staat in de map Bewerkt. Tik op “Deel / bewaar” om het ook in Bestanden te zetten of te delen."
            } catch {
                errorMessage = "Exporteren als \(format.label) is mislukt.\n\n(\(error.localizedDescription))"
                statusMessage = nil
            }
            isExporting = false
        }
    }

    /// Zet de export in de map Bewerkt als apart item met badges.
    private func storeEditedVersion(exportedURL: URL, format: ExportFormat,
                                    metadata: ExportMetadata,
                                    settings: ExportSettings) -> URL {
        do {
            let id = UUID()
            let dir = try LibraryStore.folder(for: .edited)
            let base = AudioExporter.sanitizedFileName(metadata.title)
            let fileName = LibraryStore.uniqueFileName(
                base: base, ext: format.fileExtension, in: dir
            )
            let destination = dir.appendingPathComponent(fileName)
            try FileManager.default.moveItem(at: exportedURL, to: destination)

            var coverFileName: String?
            if let cover = metadata.coverJPEGData {
                coverFileName = LibraryStore.saveCover(cover, itemID: id)
            }
            let item = LibraryItem(
                id: id, kind: .edited,
                title: metadata.title, artist: metadata.artist, album: metadata.album,
                fileName: fileName, coverFileName: coverFileName,
                duration: settings.tempo > 0 ? duration / settings.tempo : duration,
                createdAt: Date(), lastOpenedAt: Date(),
                sourceItemID: currentSourceItemID,
                tempo: settings.tempo, pitchSemitones: settings.pitchSemitones,
                eqGains: settings.eqGains, volume: settings.volume,
                formatLabel: format.label
            )
            libraryItems.append(item)
            persistLibrary()
            return destination
        } catch {
            return exportedURL
        }
    }
}
