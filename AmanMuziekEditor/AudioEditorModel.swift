import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// Alle instellingen die zowel bij het afspelen als bij het exporteren
/// exact dezelfde audioketen doorlopen.
struct ExportSettings: Sendable {
    var tempo: Double          // 0,5 ... 2,0
    var pitchSemitones: Double // -12 ... +12
    var eqGains: [Double]      // 8 banden, -12 ... +12 dB
    var eqEnabled: Bool        // false = equalizer doet niets (bypass)
    var volume: Double         // 0 ... 1,5
    var normalize: Bool
    var mp3Bitrate: Int        // 128 / 192 / 320
    var fadeIn: Double         // seconden
    var fadeOut: Double        // seconden
    var slowedEnabled: Bool = false
    var slowedFactor: Double = 1.0   // 0,5 ... 1,0
    var reverbAmount: Double = 0     // 0 ... 1 (wet/dry)
    var reverbSpace: String = "groot" // klein / groot / kathedraal
    var trimStart: Double = 0  // knippunt begin (seconden in origineel)
    var trimEnd: Double = 0    // knippunt einde; 0 = tot het einde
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

/// Frequenties van de 8 equalizerbanden (gedeeld door afspelen en export).
enum EQBands {
    static let frequencies: [Float] = [60, 150, 400, 1000, 2000, 4000, 8000, 16000]
    static let labels: [String] = ["60", "150", "400", "1K", "2K", "4K", "8K", "16K"]
    static let count = 8
    static var zeros: [Double] { [Double](repeating: 0, count: count) }

    /// Zet bewaarde instellingen om naar 8 banden. De 5 banden uit
    /// v1/v2 (60, 230, 910, 3600, 14000 Hz) worden logaritmisch
    /// geïnterpoleerd naar de nieuwe frequenties, zodat oude versies
    /// ongeveer hetzelfde blijven klinken en badges kloppen.
    static func migrated(_ gains: [Double]) -> [Double] {
        if gains.count == count { return gains }
        guard gains.count == 5 else { return zeros }
        let oldFrequencies: [Double] = [60, 230, 910, 3600, 14000]
        return frequencies.map { frequency in
            let f = Double(frequency)
            if f <= oldFrequencies[0] { return gains[0] }
            if f >= oldFrequencies[4] { return gains[4] }
            for i in 0..<4 where f >= oldFrequencies[i] && f <= oldFrequencies[i + 1] {
                let fraction = (log(f) - log(oldFrequencies[i]))
                    / (log(oldFrequencies[i + 1]) - log(oldFrequencies[i]))
                return gains[i] + fraction * (gains[i + 1] - gains[i])
            }
            return 0
        }
    }
}

/// Aparte afspeelklok: alleen de voortgangsbalk/golfvorm
/// observeert deze, zodat de speeltijd (20× per seconde) niet
/// de hele app opnieuw tekent. Dat was een belangrijke oorzaak
/// van de lage fps in v3.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTime: Double = 0
}

@MainActor
final class AudioEditorModel: ObservableObject {
    let clock = PlaybackClock()
    // Bestand
    @Published private(set) var fileURL: URL?
    @Published private(set) var fileName: String = ""
    @Published private(set) var duration: Double = 0
    @Published private(set) var sampleRate: Double = 44100
    /// Exacte grootte van het geopende bestand, in bytes.
    @Published private(set) var currentFileSize: Int64 = 0
    /// Exacte grootte van de laatste export, in bytes.
    @Published private(set) var exportedFileSize: Int64 = 0
    /// Speeltijd via de aparte klok (zie PlaybackClock).
    var currentTime: Double {
        get { clock.currentTime }
        set { clock.currentTime = newValue }
    }
    @Published private(set) var isPlaying: Bool = false
    /// Golfvorm-pieken (0...1) van het geopende nummer, op de
    /// achtergrond berekend en per bestand onthouden.
    @Published private(set) var waveformPeaks: [Float] = []
    private var waveformCache: [String: [Float]] = [:]

    // Bewerking
    @Published var tempo: Double = 1.0 { didSet { applySettings(); saveLastSettings() } }
    @Published var pitchSemitones: Double = 0 { didSet { applySettings(); saveLastSettings() } }
    @Published var eqGains: [Double] = EQBands.zeros { didSet { applySettings(); saveLastSettings() } }
    /// Equalizer aan/uit (bypass). Uit = EQ doet niets, ook niet in
    /// de export; de bandinstellingen blijven staan.
    @Published var eqEnabled: Bool = true { didSet { applySettings(); saveLastSettings() } }
    @Published var volume: Double = 1.0 { didSet { applySettings(); saveLastSettings() } }
    @Published var normalize: Bool = true { didSet { saveLastSettings() } }
    @Published var mp3Bitrate: Int = 320 { didSet { saveLastSettings() } }
    @Published var fadeIn: Double = 0 { didSet { saveLastSettings() } }
    @Published var fadeOut: Double = 0 { didSet { saveLastSettings() } }
    /// Stapgrootte van de terug/vooruit-knoppen, in seconden.
    @Published var skipSeconds: Double = 10 {
        didSet {
            UserDefaults.standard.set(skipSeconds, forKey: "stapSeconden")
            MPRemoteCommandCenter.shared().skipForwardCommand.preferredIntervals = [NSNumber(value: skipSeconds)]
            MPRemoteCommandCenter.shared().skipBackwardCommand.preferredIntervals = [NSNumber(value: skipSeconds)]
        }
    }
    /// A/B-vergelijking: true = origineel horen, zonder bewerking.
    @Published var hearOriginal: Bool = false { didSet { applySettings() } }
    /// Slowed & Reverb: eigen sectie onder Tempo & Pitch.
    /// Regel: Slowed werkt bovenop tempo/pitch — de snelheid wordt
    /// tempo × slowed en de toonhoogte zakt mee (zoals slowed hoort).
    @Published var slowedEnabled: Bool = false { didSet { applySettings(); saveLastSettings() } }
    @Published var slowedFactor: Double = 1.0 { didSet { applySettings(); saveLastSettings() } }
    @Published var reverbAmount: Double = 0 { didSet { applySettings(); saveLastSettings() } }
    @Published var reverbSpace: String = "groot" {
        didSet { applyReverbSpace(); applySettings(); saveLastSettings() }
    }
    /// Effectieve slowed-factor (1 = geen effect).
    var effectiveSlowed: Double { slowedEnabled ? slowedFactor : 1.0 }
    /// Knippunten in seconden van het geopende nummer.
    @Published private(set) var trimStart: Double = 0
    @Published private(set) var trimEnd: Double = 0
    private var trimPreviewActive = false

    var effectiveTrimEnd: Double {
        trimEnd > 0 ? min(trimEnd, duration) : duration
    }
    var isTrimmed: Bool {
        duration > 0 && (trimStart > 0.05 || effectiveTrimEnd < duration - 0.05)
    }
    /// Lengte van het geknipte deel (vóór tempo).
    var trimmedDuration: Double {
        max(0, effectiveTrimEnd - trimStart)
    }

    func setTrimStart(_ value: Double) {
        trimStart = min(max(0, value), max(0, effectiveTrimEnd - 0.5))
    }

    func setTrimEnd(_ value: Double) {
        trimEnd = min(max(value, trimStart + 0.5), duration)
    }

    func resetTrim() {
        trimStart = 0
        trimEnd = duration
        trimPreviewActive = false
    }

    /// Speel alleen het geknipte deel af en stop aan het einde.
    func previewTrim() {
        guard hasFile else { return }
        playbackMode = .editor
        currentPlayerItemID = nil
        applySettings()
        seek(to: trimStart)
        trimPreviewActive = true
        play()
    }

    // Bibliotheek (Origineel / Bewerkt / Recent)
    @Published private(set) var libraryItems: [LibraryItem] = []
    private(set) var currentItemID: UUID?
    private(set) var currentSourceItemID: UUID?

    // Player: één gedeelde audioketen met Bewerken. De modus bepaalt
    // welke instellingen gelden (Player = neutraal + eigen volume),
    // zodat er nooit dubbele audio speelt.
    enum PlaybackMode { case editor, player }
    enum RepeatMode: String { case off, all, one }
    @Published private(set) var playbackMode: PlaybackMode = .editor
    @Published private(set) var currentPlayerItemID: UUID?
    @Published var shuffleOn: Bool = false {
        didSet { UserDefaults.standard.set(shuffleOn, forKey: "playerShuffle") }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "playerHerhalen") }
    }
    /// Volume in de Player (0...1), los van het bewerkvolume.
    @Published var playerVolume: Double = 1.0 {
        didSet {
            UserDefaults.standard.set(playerVolume, forKey: "playerVolume")
            applySettings()
        }
    }
    /// Voortgang bij het toevoegen van meerdere nummers aan de Player.
    @Published private(set) var isAddingToPlayer: Bool = false
    @Published private(set) var playerAddDone: Int = 0
    @Published private(set) var playerAddTotal: Int = 0
    /// Wachtrij van de Player (item-id's in afspeelvolgorde).
    private var playerQueue: [UUID] = []
    /// De Player is losgekoppeld van de Bibliotheek: alleen deze
    /// nummers staan in de Player-lijst. Nieuwe nummers komen er
    /// alleen bij als je ze in de Player zelf importeert (plus
    /// rechtsboven); muziek uit Bewerken/Bibliotheek komt er nooit
    /// vanzelf bij. Bewaard in UserDefaults, zie
    /// loadPlayerMembership() voor de migratie vanaf v5.
    @Published private(set) var playerItemIDs: Set<UUID> = []
    /// Nummers die alleen in de Player staan: daar geïmporteerd en
    /// nog niet naar de Bibliotheek verplaatst. Deze zijn onzichtbaar
    /// in Origineel/Bewerkt/Recent en worden ook niet meegeteld of
    /// meegewist met die mappen.
    @Published private(set) var playerOnlyItemIDs: Set<UUID> = []

    // Metadata bij het bewaren (vooraf ingevuld uit het bestand)
    @Published var metaTitle: String = "" { didSet { scheduleNowPlayingUpdate() } }
    @Published var metaArtist: String = "" { didSet { scheduleNowPlayingUpdate() } }
    @Published var metaAlbum: String = "" { didSet { scheduleNowPlayingUpdate() } }
    @Published var coverJPEGData: Data? { didSet { scheduleNowPlayingUpdate() } }

    // Export / meldingen
    @Published private(set) var isImporting: Bool = false
    @Published private(set) var isExporting: Bool = false
    @Published private(set) var exportedURL: URL?
    @Published private(set) var statusMessage: String?
    @Published var errorMessage: String?

    
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: EQBands.count)
    private let reverb = AVAudioUnitReverb()
    private var wasPlayingBeforeInterruption = false
    // Soepele parameter-overgangen: de audioketen volgt de doelwaarden
    // met een korte ramp, zodat schuiven geen klikken of sprongen geeft.
    private var appliedTempo: Double = 1.0
    private var appliedPitch: Double = 0
    private var appliedEQGains: [Double] = EQBands.zeros
    private var appliedVolume: Double = 1.0
    private var appliedReverb: Double = 0
    private var smoothingTimer: Timer?
    private var saveSettingsWorkItem: DispatchWorkItem?
    private var lastNowPlayingRateUpdate: Date = .distantPast

    private var audioFile: AVAudioFile?
    private var startOffsetTime: Double = 0
    private var scheduleGeneration: Int = 0
    private var importGeneration: Int = 0
    private var timer: Timer?

    init() {
        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(reverb)
        reverb.wetDryMix = 0
        for (index, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = EQBands.frequencies[index]
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        // Niveau-tap voor de muziek-loop: alleen RMS-meting op de
        // mixer, geen @Published, dus geen extra schermverversingen.
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            let samples = channels[0]
            var sum: Double = 0
            var count = 0
            var index = 0
            while index < Int(buffer.frameLength) {
                let value = Double(samples[index])
                sum += value * value
                count += 1
                index += 4
            }
            if count > 0 {
                AudioLevelMeter.shared.update(rms: sqrt(sum / Double(count)))
            }
        }
        libraryItems = LibraryStore.loadItems()
        loadPlayerMembership()
        loadCopiedAndPresets()
        loadLastSettings()
        applySettings()
        configureAudioSession()
        setupRemoteCommands()
        observeInterruptions()
        restoreLastImport()
        updateNowPlaying()
    }

    // MARK: - Laatste instellingen onthouden

    private func saveLastSettings() {
        // Debounce: tijdens slepen niet bij elke pixel naar schijf
        // schrijven, maar pas als de waarde even stilstaat.
        saveSettingsWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.writeLastSettings()
        }
        saveSettingsWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: workItem)
    }

    private func writeLastSettings() {
        let defaults = UserDefaults.standard
        defaults.set(tempo, forKey: "laatsteTempo")
        defaults.set(pitchSemitones, forKey: "laatstePitch")
        defaults.set(eqGains, forKey: "laatsteEQ")
        defaults.set(eqEnabled, forKey: "eqAan")
        defaults.set(volume, forKey: "laatsteVolume")
        defaults.set(normalize, forKey: "laatsteNormaliseren")
        defaults.set(mp3Bitrate, forKey: "laatsteBitrate")
        defaults.set(fadeIn, forKey: "laatsteFadeIn")
        defaults.set(fadeOut, forKey: "laatsteFadeOut")
        defaults.set(slowedEnabled, forKey: "slowedAan")
        defaults.set(slowedFactor, forKey: "laatsteSlowed")
        defaults.set(reverbAmount, forKey: "laatsteReverb")
        defaults.set(reverbSpace, forKey: "reverbRuimte")
    }

    private func loadLastSettings() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "laatsteTempo") != nil {
            tempo = defaults.double(forKey: "laatsteTempo")
            pitchSemitones = defaults.double(forKey: "laatstePitch")
            if let eq = defaults.array(forKey: "laatsteEQ") as? [Double] {
                eqGains = EQBands.migrated(eq)
            }
            if defaults.object(forKey: "eqAan") != nil {
                eqEnabled = defaults.bool(forKey: "eqAan")
            }
            volume = defaults.double(forKey: "laatsteVolume")
            normalize = defaults.bool(forKey: "laatsteNormaliseren")
            let bitrate = defaults.integer(forKey: "laatsteBitrate")
            if [128, 192, 320].contains(bitrate) { mp3Bitrate = bitrate }
            fadeIn = defaults.double(forKey: "laatsteFadeIn")
            fadeOut = defaults.double(forKey: "laatsteFadeOut")
            slowedEnabled = defaults.bool(forKey: "slowedAan")
            let slowed = defaults.double(forKey: "laatsteSlowed")
            if slowed >= 0.5, slowed <= 1.0 { slowedFactor = slowed }
            reverbAmount = min(1, max(0, defaults.double(forKey: "laatsteReverb")))
            if let space = defaults.string(forKey: "reverbRuimte"),
               ["klein", "groot", "kathedraal"].contains(space) {
                reverbSpace = space
            }
            let skip = defaults.double(forKey: "stapSeconden")
            if [5.0, 10.0, 15.0, 30.0].contains(skip) { skipSeconds = skip }
        }
        if defaults.object(forKey: "playerVolume") != nil {
            playerVolume = min(1, max(0, defaults.double(forKey: "playerVolume")))
        }
        shuffleOn = defaults.bool(forKey: "playerShuffle")
        if let raw = defaults.string(forKey: "playerHerhalen"),
           let mode = RepeatMode(rawValue: raw) {
            repeatMode = mode
        }
    }

    var hasFile: Bool { fileURL != nil }

    var settingsSnapshot: ExportSettings {
        ExportSettings(
            tempo: tempo,
            pitchSemitones: pitchSemitones,
            eqGains: EQBands.migrated(eqGains),
            eqEnabled: eqEnabled,
            volume: volume,
            normalize: normalize,
            mp3Bitrate: mp3Bitrate,
            fadeIn: fadeIn,
            fadeOut: fadeOut,
            slowedEnabled: slowedEnabled,
            slowedFactor: slowedFactor,
            reverbAmount: reverbAmount,
            reverbSpace: reverbSpace,
            trimStart: isTrimmed ? trimStart : 0,
            trimEnd: isTrimmed ? effectiveTrimEnd : 0
        )
    }

    // MARK: - Importeren

    /// Bestand uit Bestanden: de UIKit-picker (asCopy) heeft het al
    /// naar onze sandbox gekopieerd, dus geen security-scoped toegang
    /// nodig. Decodeer naar een genormaliseerde WAV in de app (werkt
    /// voor vrijwel alle audioformaten én voor video's, waar alleen
    /// het geluid uit wordt gehaald) en ruim de kopie daarna op.
    func importFile(from copiedURL: URL, displayName: String) {
        startImport(sourceURL: copiedURL, displayName: displayName,
                    securityScoped: false, deleteSourceAfter: true)
    }

    /// Video uit Foto's, al gekopieerd naar de sandbox door de kiezer.
    func importFromPhotos(copiedURL: URL, displayName: String) {
        startImport(sourceURL: copiedURL, displayName: displayName,
                    securityScoped: false, deleteSourceAfter: true)
    }

    private func startImport(sourceURL: URL, displayName: String,
                             securityScoped: Bool, deleteSourceAfter: Bool) {
        guard !isImporting, !isExporting else { return }
        playbackMode = .editor
        currentPlayerItemID = nil
        isImporting = true
        statusMessage = "Muziek laden…"
        importGeneration += 1
        let generation = importGeneration

        // Waakhond: de import mag nooit stil blijven hangen. Duurt
        // het laden/converteren langer dan 2 minuten (bijv. een heel
        // groot bestand), dan stopt de app met een zichtbare melding
        // in plaats van eindeloos "laden" te tonen. Een laat resultaat
        // wordt daarna genegeerd via de generatie.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard let self, self.isImporting, self.importGeneration == generation else { return }
            self.importGeneration += 1
            self.isImporting = false
            self.statusMessage = nil
            let ext = (displayName as NSString).pathExtension
            self.errorMessage = "Het laden van deze muziek duurt te lang en is gestopt. Probeer het opnieuw, of kies een kleiner bestand.\n\nBestand: \(displayName)\(ext.isEmpty ? " (geen extensie)" : " (.\(ext))")"
        }

        Task {
            do {
                let (normalizedURL, imported) = try await Task.detached(priority: .userInitiated) {
                    let scoped = securityScoped && sourceURL.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { sourceURL.stopAccessingSecurityScopedResource() }
                        if deleteSourceAfter { try? FileManager.default.removeItem(at: sourceURL) }
                    }
                    // Diagnose vóór de conversie: bestaat het bestand
                    // echt en is het niet leeg? Zo krijgt Amaŋ altijd
                    // een zichtbare reden in plaats van stil falen.
                    let ext = (displayName as NSString).pathExtension
                    guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                        throw NSError(domain: "AmanMuziekEditor", code: 10, userInfo: [
                            NSLocalizedDescriptionKey: "Het gekozen bestand kon niet worden gelezen. Het staat misschien nog in iCloud of in een map van een andere app. Download het eerst in Bestanden en probeer het opnieuw.\n\nBestand: \(displayName)\(ext.isEmpty ? " (geen extensie)" : " (.\(ext))")"
                        ])
                    }
                    if AudioEditorModel.fileSize(of: sourceURL) == 0 {
                        throw NSError(domain: "AmanMuziekEditor", code: 11, userInfo: [
                            NSLocalizedDescriptionKey: "Het gekozen bestand is leeg (0 bytes) en bevat geen muziek.\n\nBestand: \(displayName)\(ext.isEmpty ? " (geen extensie)" : " (.\(ext))")"
                        ])
                    }
                    let metadata = await AudioImporter.readMetadata(sourceURL: sourceURL)
                    let url = try await AudioImporter.normalize(
                        sourceURL: sourceURL, displayName: displayName
                    )
                    return (url, metadata)
                }.value

                // Time-out geweest? Dan is er al een melding getoond.
                guard importGeneration == generation else { return }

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
                guard importGeneration == generation else { return }
                // Altijd een zichtbare Nederlandse fout met diagnose
                // (bestandsnaam + extensie), zodat een screenshot
                // genoeg is om de oorzaak te zien.
                let ext = (displayName as NSString).pathExtension
                let diagnose = "Bestand: \(displayName)\(ext.isEmpty ? " (geen extensie)" : " (.\(ext))")"
                let message = error.localizedDescription
                errorMessage = message.contains("Bestand:")
                    ? message
                    : "Deze muziek kon niet worden geladen.\n\n\(message)\n\n\(diagnose)"
                statusMessage = nil
            }
            if importGeneration == generation {
                isImporting = false
            }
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
        engine.disconnectNodeOutput(reverb)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)

        audioFile = file
        fileURL = url
        fileName = displayName
        self.sampleRate = sampleRate
        currentFileSize = Self.fileSize(of: url)
        duration = Double(file.length) / sampleRate
        trimStart = 0
        trimEnd = duration
        trimPreviewActive = false
        currentTime = 0
        exportedURL = nil
        applySettings()
        scheduleSegment(from: 0)
        updateNowPlaying()
        computeWaveform(for: url)
    }

    // MARK: - Afspelen

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Afspelen vanuit Bewerken: bewerkingen gelden weer.
    func editorTogglePlayPause() {
        if playbackMode != .editor {
            playbackMode = .editor
            currentPlayerItemID = nil
            applySettings()
            updateNowPlaying()
        }
        togglePlayPause()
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
            updateNowPlaying()
        } catch {
            errorMessage = "Afspelen lukt niet.\n\n(\(error.localizedDescription))"
        }
    }

    func pause() {
        trimPreviewActive = false
        updateCurrentTime()
        player.pause()
        isPlaying = false
        stopTimer()
        updateNowPlaying()
    }

    func seek(to time: Double) {
        guard audioFile != nil else { return }
        let clamped = min(max(0, time), max(0, duration - 0.01))
        let wasPlaying = isPlaying
        scheduleSegment(from: clamped)
        currentTime = clamped
        updateNowPlaying()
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
                if self.playbackMode == .player {
                    // Einde van het nummer: herhaal of ga door naar
                    // het volgende nummer in de wachtrij.
                    if self.repeatMode == .one {
                        self.seek(to: 0)
                        self.play()
                        return
                    }
                    if self.advancePlayer(auto: true) { return }
                }
                self.isPlaying = false
                self.currentTime = self.duration
                self.stopTimer()
                self.updateNowPlaying()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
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
        // Voorbeeld van het geknipte deel: stop netjes aan het einde
        // en ga terug naar het begin van de selectie.
        if trimPreviewActive, playbackMode == .editor,
           currentTime >= effectiveTrimEnd - 0.02 {
            pause()
            seek(to: trimStart)
        }
    }

    // MARK: - Instellingen

    /// Doelwaarden voor de audioketen (A/B: origineel = neutraal,
    /// EQ uit = alle banden vlak).
    private var targetTempo: Double {
        playbackMode == .player || hearOriginal ? 1.0 : tempo * effectiveSlowed
    }
    private var targetPitch: Double {
        if playbackMode == .player || hearOriginal { return 0 }
        // Slowed verlaagt de toonhoogte mee: 80% = ongeveer -3,9 halve tonen.
        let slowedPitch = effectiveSlowed > 0 ? 12 * log2(effectiveSlowed) : 0
        return pitchSemitones + slowedPitch
    }
    private var targetReverb: Double {
        playbackMode == .player || hearOriginal || !slowedEnabled ? 0 : reverbAmount
    }

    private func applyReverbSpace() {
        switch reverbSpace {
        case "klein": reverb.loadFactoryPreset(.smallRoom)
        case "kathedraal": reverb.loadFactoryPreset(.cathedral)
        default: reverb.loadFactoryPreset(.largeRoom)
        }
        reverb.wetDryMix = Float(appliedReverb * 100)
    }
    private var targetEQGains: [Double] {
        if playbackMode == .player || hearOriginal || !eqEnabled { return EQBands.zeros }
        return EQBands.migrated(eqGains)
    }
    private var targetVolume: Double {
        if playbackMode == .player { return playerVolume }
        return hearOriginal ? 1.0 : volume
    }
    /// Snelheid voor Now Playing (Player speelt altijd op 100%).
    private var effectiveRate: Double {
        playbackMode == .player || hearOriginal ? 1.0 : tempo
    }

    private func applySettings() {
        updateNowPlayingRate()
        if !isPlaying {
            // Niet aan het spelen: meteen op de doelwaarde zetten.
            smoothingTimer?.invalidate()
            smoothingTimer = nil
            appliedTempo = targetTempo
            appliedPitch = targetPitch
            appliedEQGains = targetEQGains
            appliedVolume = targetVolume
            appliedReverb = targetReverb
            pushAppliedSettings()
            return
        }
        startSmoothing()
    }

    /// Laat tempo/pitch/EQ/volume in ~100 ms vloeiend naar de nieuwe
    /// stand bewegen in plaats van te springen: geen klikken, kraken
    /// of positieverlies tijdens het slepen of A/B-schakelen.
    private func startSmoothing() {
        guard smoothingTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.smoothingStep()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        smoothingTimer = timer
    }

    private func smoothingStep() {
        let alpha = 0.5
        appliedTempo += (targetTempo - appliedTempo) * alpha
        appliedPitch += (targetPitch - appliedPitch) * alpha
        appliedVolume += (targetVolume - appliedVolume) * alpha
        appliedReverb += (targetReverb - appliedReverb) * alpha
        let targets = targetEQGains
        for index in appliedEQGains.indices where index < targets.count {
            appliedEQGains[index] += (targets[index] - appliedEQGains[index]) * alpha
        }
        let settled = abs(targetTempo - appliedTempo) < 0.0005
            && abs(targetPitch - appliedPitch) < 0.005
            && abs(targetVolume - appliedVolume) < 0.0005
            && abs(targetReverb - appliedReverb) < 0.0005
            && zip(targets, appliedEQGains).allSatisfy { abs($0 - $1) < 0.01 }
        if settled {
            appliedTempo = targetTempo
            appliedPitch = targetPitch
            appliedVolume = targetVolume
            appliedReverb = targetReverb
            appliedEQGains = targets
            smoothingTimer?.invalidate()
            smoothingTimer = nil
        }
        pushAppliedSettings()
    }

    private func pushAppliedSettings() {
        timePitch.rate = Float(appliedTempo)
        timePitch.pitch = Float(appliedPitch * 100)
        for (index, band) in eq.bands.enumerated() {
            band.gain = index < appliedEQGains.count ? Float(appliedEQGains[index]) : 0
        }
        // Volume via globalGain; EQ-bypass raakt het volume niet.
        eq.globalGain = appliedVolume > 0.001 ? Float(20 * log10(appliedVolume)) : -96
        // Reverb alleen actief als de sectie aanstaat en > 0.
        reverb.wetDryMix = Float(min(1, max(0, appliedReverb)) * 100)
    }

    func applyPreset(_ gains: [Double]) {
        eqGains = EQBands.migrated(gains)
        eqEnabled = true
    }

    // MARK: - Reset per sectie

    func resetTempoPitch() {
        tempo = 1.0
        pitchSemitones = 0
        statusMessage = "Tempo en pitch staan weer op normaal (100% en 0)."
    }

    func resetEqualizer() {
        eqGains = EQBands.zeros
        eqEnabled = true
        statusMessage = "De equalizer staat weer vlak (alle banden op 0 dB)."
    }

    func resetSlowedReverb() {
        slowedEnabled = false
        slowedFactor = 1.0
        reverbAmount = 0
        reverbSpace = "groot"
        statusMessage = "Slowed & Reverb staat weer uit en op normaal."
    }

    func applySlowedPreset(factor: Double, reverb: Double, space: String) {
        slowedEnabled = true
        slowedFactor = factor
        reverbAmount = reverb
        reverbSpace = space
    }

    /// Eén glooiend-preset: alles in één tik klaar, daarna bij te
    /// stellen. pitchTotal is de totale toonverlaging; de
    /// pitch-schuif krijgt het verschil met het slowed-effect,
    /// zodat het totaal exact klopt zonder dubbel effect.
    struct GlooiendPreset: Identifiable {
        let name: String
        let slowed: Double
        let pitchTotal: Double
        let reverb: Double
        let space: String
        let eq: [Double]
        let fadeIn: Double
        let fadeOut: Double
        var id: String { name }
        var pitchSlider: Double {
            pitchTotal - 12 * log2(slowed)
        }
    }

    static let glooiendPresets: [GlooiendPreset] = [
        GlooiendPreset(name: "Glooiend Licht", slowed: 0.92, pitchTotal: -1,
                       reverb: 0.25, space: "groot",
                       eq: [2, 2, 0, 0, 0, 0, -1, -1], fadeIn: 1, fadeOut: 2.5),
        GlooiendPreset(name: "Glooiend", slowed: 0.88, pitchTotal: -2,
                       reverb: 0.35, space: "kathedraal",
                       eq: [4, 3, 0, 0, 0, 0, -2, -2], fadeIn: 1.5, fadeOut: 3.5),
        GlooiendPreset(name: "Glooiend Diep", slowed: 0.82, pitchTotal: -3,
                       reverb: 0.45, space: "kathedraal",
                       eq: [5, 4, 1, 0, 0, -1, -3, -3], fadeIn: 2, fadeOut: 4),
        GlooiendPreset(name: "Glooiend Droom", slowed: 0.78, pitchTotal: -4,
                       reverb: 0.55, space: "kathedraal",
                       eq: [4, 3, 0, -1, -1, -2, -4, -4], fadeIn: 2.5, fadeOut: 5),
        GlooiendPreset(name: "Glooiend Nacht", slowed: 0.85, pitchTotal: -2.5,
                       reverb: 0.40, space: "groot",
                       eq: [4, 3, 1, 0, -1, -1, -2, -3], fadeIn: 2, fadeOut: 4)
    ]

    func applyGlooiendPreset(_ preset: GlooiendPreset) {
        slowedEnabled = true
        slowedFactor = preset.slowed
        reverbAmount = preset.reverb
        reverbSpace = preset.space
        pitchSemitones = preset.pitchSlider
        eqEnabled = true
        eqGains = preset.eq
        fadeIn = preset.fadeIn
        fadeOut = preset.fadeOut
        normalize = true
        volume = 1.0
        hearOriginal = false
        statusMessage = "Preset \(preset.name) staat klaar: slowed \(Int((preset.slowed * 100).rounded()))%, reverb \(Int((preset.reverb * 100).rounded()))%. Stel gerust bij."
    }

    /// Actief zolang alle waarden nog precies van de preset zijn.
    func isGlooiendPresetActive(_ preset: GlooiendPreset) -> Bool {
        slowedEnabled
            && abs(slowedFactor - preset.slowed) < 0.001
            && abs(reverbAmount - preset.reverb) < 0.001
            && reverbSpace == preset.space
            && abs(pitchSemitones - preset.pitchSlider) < 0.01
            && eqEnabled
            && zip(eqGains, preset.eq).allSatisfy { abs($0 - $1) < 0.001 }
            && abs(fadeIn - preset.fadeIn) < 0.01
            && abs(fadeOut - preset.fadeOut) < 0.01
            && normalize
            && abs(volume - 1.0) < 0.001
    }

    func resetVolumeEffects() {
        volume = 1.0
        fadeIn = 0
        fadeOut = 0
        normalize = true
        hearOriginal = false
        statusMessage = "Volume en effecten staan weer op normaal."
    }

    func resetAll() {
        tempo = 1.0
        pitchSemitones = 0
        eqGains = EQBands.zeros
        eqEnabled = true
        volume = 1.0
        fadeIn = 0
        fadeOut = 0
        normalize = true
        hearOriginal = false
        slowedEnabled = false
        slowedFactor = 1.0
        reverbAmount = 0
        reverbSpace = "groot"
        resetTrim()
        statusMessage = "Alle instellingen staan weer op normaal."
    }

    // MARK: - Golfvorm

    /// Bereken 72 pieken voor de golfvorm-speler. Gebeurt op de
    /// achtergrond en wordt per bestand gecachet, zodat de UI
    /// soepel blijft; mislukt het, dan blijft de gewone balk staan.
    private func computeWaveform(for url: URL) {
        let key = url.path
        if let cached = waveformCache[key] {
            waveformPeaks = cached
            return
        }
        waveformPeaks = []
        Task.detached(priority: .utility) {
            let peaks = AudioEditorModel.readPeaks(url: url, buckets: 72)
            await MainActor.run { [weak self] in
                guard let self, self.fileURL?.path == key else { return }
                self.waveformCache[key] = peaks
                self.waveformPeaks = peaks
            }
        }
    }

    nonisolated private static func readPeaks(url: URL, buckets: Int) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return [] }
        let format = file.processingFormat
        let framesPerBucket = max(1, Int(file.length) / buckets)
        var peaks: [Float] = []
        peaks.reserveCapacity(buckets)
        var remaining = file.length
        while peaks.count < buckets, remaining > 0 {
            let frames = AVAudioFrameCount(min(Int64(framesPerBucket), remaining))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  (try? file.read(into: buffer, frameCount: frames)) != nil,
                  buffer.frameLength > 0,
                  let channels = buffer.floatChannelData else { break }
            var peak: Float = 0
            let channelCount = Int(format.channelCount)
            for channel in 0..<channelCount {
                let samples = channels[channel]
                var index = 0
                while index < Int(buffer.frameLength) {
                    peak = max(peak, abs(samples[index]))
                    index += 16 // steekproef: snel genoeg, zelfde beeld
                }
            }
            peaks.append(min(1, peak))
            remaining -= Int64(buffer.frameLength)
        }
        return peaks
    }

    // MARK: - Now Playing, achtergrond en AirPlay-bediening

    /// Zet de audiosessie klaar voor achtergrondweergave, zodat de
    /// muziek blijft spelen met het scherm uit en de app in het
    /// Bedieningspaneel / op het vergrendelscherm verschijnt.
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType)
            else { return }
            Task { @MainActor in
                switch type {
                case .began:
                    // Bijv. een telefoongesprek: netjes pauzeren.
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    if self.isPlaying { self.pause() }
                case .ended:
                    let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                    if options.contains(.shouldResume), self.wasPlayingBeforeInterruption {
                        self.play()
                    }
                    self.wasPlayingBeforeInterruption = false
                @unknown default:
                    break
                }
            }
        }
    }

    /// Bediening vanuit Bedieningspaneel, vergrendelscherm en AirPlay.
    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.stopCommand.isEnabled = true
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pause()
                self?.seek(to: 0)
            }
            return .success
        }
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: skipSeconds)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seek(to: min(self.duration, self.currentTime + self.skipSeconds))
            }
            return .success
        }
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipSeconds)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seek(to: max(0, self.currentTime - self.skipSeconds))
            }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playerNext() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playerPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    /// Werk het "nu speelt"-scherm bij (Bedieningspaneel en
    /// vergrendelscherm): titel, artiest, album, hoes, duur,
    /// verstreken tijd en snelheid (tempo meegerekend).
    private var nowPlayingWorkItem: DispatchWorkItem?

    /// Metadata-typen in het bewaarscherm niet bij elke letter het
    /// hele Now Playing-scherm (met hoes) opnieuw laten opbouwen.
    private func scheduleNowPlayingUpdate() {
        nowPlayingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.updateNowPlaying()
        }
        nowPlayingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    func updateNowPlaying() {
        guard hasFile else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [:]
        let title = metaTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        info[MPMediaItemPropertyTitle] = title.isEmpty
            ? (fileName as NSString).deletingPathExtension
            : title
        if !metaArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            info[MPMediaItemPropertyArtist] = metaArtist
        }
        if !metaAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = metaAlbum
        }
        if let coverJPEGData, let image = UIImage(data: coverJPEGData) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? effectiveRate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = effectiveRate
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Alleen de snelheid bijwerken (bij tempo-wijziging tijdens het
    /// spelen), zodat het vergrendelscherm goed blijft meetellen.
    private func updateNowPlayingRate() {
        // Niet bij elke pixel verversen tijdens het slepen.
        guard Date().timeIntervalSince(lastNowPlayingRateUpdate) > 0.5 else { return }
        lastNowPlayingRateUpdate = Date()
        guard hasFile, isPlaying,
              var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = effectiveRate
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = effectiveRate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }


    // MARK: - Bibliotheek (Origineel / Bewerkt / Recent)

    // Player-eigen nummers (alleen in de Player geïmporteerd)
    // horen niet in de Bibliotheek, tot je ze er zelf naartoe
    // verplaatst vanuit de Player.
    var originalItems: [LibraryItem] {
        libraryItems.filter { $0.kind == .original && !playerOnlyItemIDs.contains($0.id) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var editedItems: [LibraryItem] {
        libraryItems.filter { $0.kind == .edited && !playerOnlyItemIDs.contains($0.id) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var recentItems: [LibraryItem] {
        libraryItems.filter { $0.lastOpenedAt != nil && !playerOnlyItemIDs.contains($0.id) }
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
            eqGains: EQBands.zeros, eqEnabled: true, volume: 1, formatLabel: ""
        )
        libraryItems.append(item)
        persistLibrary()
        return item
    }

    /// Open een item om af te spelen zoals het is (geen extra
    /// bewerking), in de Player met alleen dit nummer in de wachtrij.
    func playLibraryItem(_ item: LibraryItem) {
        playInPlayer(item, queue: [item])
    }

    /// Open een item om opnieuw te bewerken: bij een bewerkte versie
    /// wordt het origineel geladen met de bewaarde instellingen,
    /// zodat de bewerking niet dubbel wordt toegepast.
    func editLibraryItem(_ item: LibraryItem) {
        playbackMode = .editor
        currentPlayerItemID = nil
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
                // Knippunten herstellen op het origineel: de knip
                // wordt niet dubbel toegepast.
                trimStart = min(max(0, item.trimStart ?? 0), max(0, duration - 0.5))
                trimEnd = min(max(item.trimEnd ?? duration, trimStart + 0.5), duration)
                tempo = item.tempo
                pitchSemitones = item.pitchSemitones
                eqGains = EQBands.migrated(item.eqGains)
                eqEnabled = item.eqEnabled
                volume = item.volume
                fadeIn = item.fadeIn ?? 0
                fadeOut = item.fadeOut ?? 0
                normalize = item.normalize ?? true
                slowedFactor = item.slowedFactor ?? 1.0
                reverbAmount = item.reverbAmount ?? 0
                slowedEnabled = item.slowedFactor != nil || item.reverbAmount != nil
                if let space = item.reverbSpace { reverbSpace = space }
            } else {
                tempo = 1; pitchSemitones = 0; eqGains = EQBands.zeros; eqEnabled = true; volume = 1
                slowedEnabled = false; slowedFactor = 1.0; reverbAmount = 0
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
        playerQueue.removeAll { $0 == item.id }
        playerItemIDs.remove(item.id)
        playerOnlyItemIDs.remove(item.id)
        persistPlayerMembership()
        if currentPlayerItemID == item.id { currentPlayerItemID = nil }
        persistLibrary()
        if currentItemID == item.id || currentSourceItemID == item.id {
            clearEditor()
        }
        statusMessage = "“\(item.title)” is verwijderd."
    }

    /// Maak een hele map leeg (met bevestiging in de UI).
    func clearFolder(_ kind: LibraryItem.Kind) {
        // Player-eigen nummers staan los van de Bibliotheek en
        // worden dus nooit meegewist met een map.
        let doomed = libraryItems.filter {
            $0.kind == kind && !playerOnlyItemIDs.contains($0.id)
        }
        for item in doomed { LibraryStore.deleteFiles(for: item) }
        libraryItems.removeAll { item in doomed.contains { $0.id == item.id } }
        playerQueue.removeAll { id in doomed.contains { $0.id == id } }
        for item in doomed { playerItemIDs.remove(item.id) }
        persistPlayerMembership()
        if let currentPlayerItemID, doomed.contains(where: { $0.id == currentPlayerItemID }) {
            self.currentPlayerItemID = nil
        }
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
        currentPlayerItemID = nil
        waveformPeaks = []
        UserDefaults.standard.removeObject(forKey: "huidigItem")
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Totale grootte van een map in de bibliotheek, in bytes
    /// (wordt in de UI alleen als MB/KB getoond).
    func storageBytes(for kind: LibraryItem.Kind) -> Int64 {
        libraryItems.filter { $0.kind == kind && !playerOnlyItemIDs.contains($0.id) }
            .reduce(0) { $0 + LibraryStore.fileSize(for: $1) }
    }

    /// Aantal nummers in de Player en hun totale grootte.
    var playerItemCount: Int { playerItems.count }
    var playerStorageBytes: Int64 {
        playerItems.reduce(0) { $0 + LibraryStore.fileSize(for: $1) }
    }

    /// Ruim tijdelijke bestanden op (renders/importkopieën).
    func clearTemporaryFiles() {
        let temp = FileManager.default.temporaryDirectory
        if let files = try? FileManager.default.contentsOfDirectory(
            at: temp, includingPropertiesForKeys: nil
        ) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
        statusMessage = "Tijdelijke bestanden zijn opgeruimd."
    }

    nonisolated static func fileSize(of url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// Duur na knippen én tempo-aanpassing.
    var editedDuration: Double {
        let speed = tempo * effectiveSlowed
        return speed > 0 ? trimmedDuration / speed : trimmedDuration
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

    // MARK: - Player (afspeellijst met volgende/vorige)

    /// Alle nummers die in de Player staan: alleen wat daar zelf
    /// is geïmporteerd (plus, na de migratie, wat er in v5 al in
    /// stond). Bibliotheek-muziek komt hier nooit vanzelf bij.
    var playerItems: [LibraryItem] {
        libraryItems.filter { playerItemIDs.contains($0.id) }
    }

    func isInPlayer(_ item: LibraryItem) -> Bool {
        playerItemIDs.contains(item.id)
    }

    /// true als het nummer alleen in de Player staat (daar
    /// geïmporteerd en nog niet naar de Bibliotheek verplaatst).
    func isPlayerOnly(_ item: LibraryItem) -> Bool {
        playerOnlyItemIDs.contains(item.id)
    }

    /// Laad welke nummers van de Player zijn, of migreer vanaf v5.
    /// Migratie: wat in v5 in de Player stond (inPlayer) blijft in
    /// de Player staan, en alles blijft ook in de Bibliotheek
    /// zoals het was — er wordt niets toegevoegd of verwijderd.
    /// Vanaf nu bepaalt alleen deze id-lijst de Player, zodat een
    /// nieuw Bibliotheek-nummer (import in Bewerken of een
    /// bewaarde bewerking, die inPlayer standaard aan hebben) er
    /// niet meer vanzelf in verschijnt.
    private func loadPlayerMembership() {
        let defaults = UserDefaults.standard
        let existing = Set(libraryItems.map { $0.id })
        if defaults.bool(forKey: "playerLosgekoppeldV6"),
           defaults.object(forKey: "playerNummersV6") != nil {
            playerItemIDs = Set(
                (defaults.stringArray(forKey: "playerNummersV6") ?? [])
                    .compactMap { UUID(uuidString: $0) }
            ).intersection(existing)
            playerOnlyItemIDs = Set(
                (defaults.stringArray(forKey: "playerAlleenNummersV6") ?? [])
                    .compactMap { UUID(uuidString: $0) }
            ).intersection(existing)
        } else {
            playerItemIDs = Set(libraryItems.filter { $0.inPlayer }.map { $0.id })
            playerOnlyItemIDs = []
            defaults.set(true, forKey: "playerLosgekoppeldV6")
            persistPlayerMembership()
        }
    }

    private func persistPlayerMembership() {
        let defaults = UserDefaults.standard
        defaults.set(playerItemIDs.map { $0.uuidString }, forKey: "playerNummersV6")
        defaults.set(playerOnlyItemIDs.map { $0.uuidString }, forKey: "playerAlleenNummersV6")
    }

    /// Speel een nummer in de Player met de gegeven wachtrij
    /// (bijv. de zichtbare lijst), zodat volgende/vorige werken.
    func playInPlayer(_ item: LibraryItem, queue: [LibraryItem]) {
        playerQueue = queue.map { $0.id }
        if !playerQueue.contains(item.id) { playerQueue.append(item.id) }
        loadPlayerItem(item, autoplay: true)
    }

    /// Alles spelen: wachtrij = de zichtbare lijst; bij shuffle
    /// begint hij op een willekeurig nummer.
    func playAllInPlayer(_ items: [LibraryItem]) {
        guard !items.isEmpty else { return }
        playerQueue = items.map { $0.id }
        let first = shuffleOn ? items.randomElement()! : items[0]
        loadPlayerItem(first, autoplay: true)
    }

    func playerTogglePlayPause() {
        if playbackMode == .player {
            togglePlayPause()
            return
        }
        // Er staat nog een Player-nummer klaar: speel dat in de
        // Player. Anders gewoon de gedeelde afspeeltoestand
        // omzetten, zodat er nooit dubbele audio speelt.
        if let currentPlayerItemID,
           let item = libraryItems.first(where: { $0.id == currentPlayerItemID }),
           playerItemIDs.contains(item.id) {
            playInPlayer(item, queue: playerItems)
            return
        }
        if hasFile { togglePlayPause() }
    }

    func playerNext() {
        guard playbackMode == .player else {
            if let first = playerItems.first {
                playInPlayer(first, queue: playerItems)
            }
            return
        }
        _ = advancePlayer(auto: false)
    }

    func playerPrevious() {
        guard playbackMode == .player, let currentPlayerItemID else { return }
        // Standaard gedrag: na 3 seconden eerst naar het begin,
        // daarvoor naar het vorige nummer.
        if currentTime > 3 {
            seek(to: 0)
            if !isPlaying { play() }
            return
        }
        let queue = validPlayerQueue()
        guard let index = queue.firstIndex(of: currentPlayerItemID) else { return }
        let previousIndex = index - 1
        if previousIndex >= 0,
           let item = libraryItems.first(where: { $0.id == queue[previousIndex] }) {
            loadPlayerItem(item, autoplay: true)
        } else if repeatMode == .all, let lastID = queue.last,
                  let item = libraryItems.first(where: { $0.id == lastID }) {
            loadPlayerItem(item, autoplay: true)
        } else {
            seek(to: 0)
        }
    }

    /// Ga naar het volgende nummer. Geeft false als de lijst op is
    /// (en herhalen uit staat), zodat de aanroeper netjes stopt.
    @discardableResult
    private func advancePlayer(auto: Bool) -> Bool {
        let queue = validPlayerQueue()
        guard !queue.isEmpty else { return false }
        guard let currentPlayerItemID,
              let index = queue.firstIndex(of: currentPlayerItemID) else {
            if let first = libraryItems.first(where: { $0.id == queue[0] }) {
                loadPlayerItem(first, autoplay: true)
                return true
            }
            return false
        }
        if shuffleOn, queue.count > 1 {
            var nextID = queue.randomElement()!
            while nextID == currentPlayerItemID {
                nextID = queue.randomElement()!
            }
            if let item = libraryItems.first(where: { $0.id == nextID }) {
                loadPlayerItem(item, autoplay: true)
                return true
            }
            return false
        }
        let nextIndex = index + 1
        if nextIndex < queue.count,
           let item = libraryItems.first(where: { $0.id == queue[nextIndex] }) {
            loadPlayerItem(item, autoplay: true)
            return true
        }
        if repeatMode == .all || !auto,
           let item = libraryItems.first(where: { $0.id == queue[0] }) {
            // Handmatig volgende aan het einde springt terug naar
            // het begin; automatisch alleen met herhalen aan.
            if repeatMode == .all || !auto {
                loadPlayerItem(item, autoplay: true)
                return true
            }
        }
        return false
    }

    /// Wachtrij zonder verwijderde/verborgen nummers.
    private func validPlayerQueue() -> [UUID] {
        let valid = playerQueue.filter { id in
            playerItemIDs.contains(id)
                && libraryItems.contains { $0.id == id }
        }
        return valid.isEmpty ? playerItems.map { $0.id } : valid
    }

    private func loadPlayerItem(_ item: LibraryItem, autoplay: Bool) {
        guard let url = LibraryStore.fileURL(for: item) else { return }
        do {
            playbackMode = .player
            try load(url: url, displayName: item.title)
            currentItemID = item.id
            currentSourceItemID = item.kind == .original ? item.id : item.sourceItemID
            currentPlayerItemID = item.id
            hearOriginal = false
            metaTitle = item.title
            metaArtist = item.artist
            metaAlbum = item.album
            coverJPEGData = LibraryStore.coverURL(for: item).flatMap { try? Data(contentsOf: $0) }
            if let index = libraryItems.firstIndex(where: { $0.id == item.id }),
               libraryItems[index].duration <= 0 {
                libraryItems[index].duration = duration
                persistLibrary()
            }
            // Bewust geen markOpened/huidigItem: spelen in de
            // Player zet niets in Recent en opent niets in
            // Bewerken bij de volgende start. De Player staat los.
            applySettings()
            updateNowPlaying()
            if autoplay { play() }
        } catch {
            errorMessage = "“\(item.title)” kon niet worden afgespeeld.\n\n(\(error.localizedDescription))"
        }
    }

    /// Uit de Player-lijst halen. Staat het nummer ook in de
    /// Bibliotheek (uit v5), dan blijft het daar gewoon staan.
    /// Staat het alleen in de Player, dan wordt het bestand ook
    /// uit de app verwijderd — anders zou het nergens meer te
    /// vinden zijn. De UI waarschuwt daar vooraf voor.
    func removeFromPlayer(_ item: LibraryItem) {
        let wasPlayerOnly = playerOnlyItemIDs.contains(item.id)
        playerItemIDs.remove(item.id)
        playerOnlyItemIDs.remove(item.id)
        persistPlayerMembership()
        playerQueue.removeAll { $0 == item.id }
        if currentPlayerItemID == item.id {
            pause()
            currentPlayerItemID = nil
        }
        if wasPlayerOnly {
            LibraryStore.deleteFiles(for: item)
            libraryItems.removeAll { $0.id == item.id }
            persistLibrary()
            if currentItemID == item.id || currentSourceItemID == item.id {
                clearEditor()
            }
            statusMessage = "“\(item.title)” is uit de Player verwijderd."
        } else {
            if let index = libraryItems.firstIndex(where: { $0.id == item.id }) {
                libraryItems[index].inPlayer = false
                persistLibrary()
            }
            statusMessage = "“\(item.title)” is uit de Player verwijderd. Het staat nog in de Bibliotheek."
        }
    }

    /// Verplaats een Player-nummer naar de Bibliotheek (map
    /// Origineel) en haal het uit de Player. Alleen als je dit
    /// zelf kiest in het menu van het nummer; verder hebben
    /// Player en Bibliotheek niets met elkaar te maken. Stond het
    /// nummer al in de Bibliotheek (uit v5), dan gaat het alleen
    /// uit de Player.
    func movePlayerItemToLibrary(_ item: LibraryItem) {
        guard playerItemIDs.contains(item.id) else { return }
        let wasPlayerOnly = playerOnlyItemIDs.contains(item.id)
        playerItemIDs.remove(item.id)
        playerOnlyItemIDs.remove(item.id)
        persistPlayerMembership()
        playerQueue.removeAll { $0 == item.id }
        if currentPlayerItemID == item.id {
            pause()
            currentPlayerItemID = nil
        }
        if let index = libraryItems.firstIndex(where: { $0.id == item.id }) {
            libraryItems[index].inPlayer = false
            persistLibrary()
        }
        statusMessage = wasPlayerOnly
            ? "“\(item.title)” staat nu in de Bibliotheek (map Origineel) en niet meer in de Player."
            : "“\(item.title)” stond al in de Bibliotheek en is uit de Player gehaald."
    }

    /// Voeg meerdere bestanden toe aan de Player (uit Bestanden of
    /// Foto's). Het originele bestand blijft gecomprimeerd bewaard
    /// (MP3/M4A/FLAC …), zodat al je muziek geen enorme WAV's wordt;
    /// alleen als iOS het niet direct kan afspelen (bijv. geluid uit
    /// een video) wordt het omgezet. Dubbele nummers (zelfde naam +
    /// grootte) worden overgeslagen en gemeld.
    func addFilesToPlayer(_ files: [(url: URL, displayName: String)]) {
        guard !files.isEmpty, !isAddingToPlayer else { return }
        isAddingToPlayer = true
        playerAddDone = 0
        playerAddTotal = files.count
        statusMessage = "Muziek toevoegen aan de Player…"

        Task {
            var added = 0
            var skippedDuplicates = 0
            var failures: [String] = []
            for file in files {
                do {
                    let outcome = try await addOneFileToPlayer(
                        copiedURL: file.url, displayName: file.displayName
                    )
                    switch outcome {
                    case .added: added += 1
                    case .duplicate: skippedDuplicates += 1
                    }
                } catch {
                    failures.append("• \(file.displayName): \(error.localizedDescription)")
                }
                playerAddDone += 1
            }
            isAddingToPlayer = false
            var parts: [String] = []
            if added > 0 {
                parts.append(added == 1
                    ? "1 nummer toegevoegd aan de Player."
                    : "\(added) nummers toegevoegd aan de Player.")
            }
            if skippedDuplicates > 0 {
                parts.append(skippedDuplicates == 1
                    ? "1 nummer stond er al in en is overgeslagen."
                    : "\(skippedDuplicates) nummers stonden er al in en zijn overgeslagen.")
            }
            if !failures.isEmpty {
                parts.append("Niet gelukt:\n" + failures.joined(separator: "\n"))
            }
            statusMessage = parts.joined(separator: " ")
            if added == 0, skippedDuplicates == 0, !failures.isEmpty {
                errorMessage = "Geen muziek kunnen toevoegen.\n\n" + failures.joined(separator: "\n")
                statusMessage = nil
            }
        }
    }

    private enum PlayerAddOutcome { case added, duplicate }

    private func addOneFileToPlayer(copiedURL: URL, displayName: String) async throws -> PlayerAddOutcome {
        let size = Self.fileSize(of: copiedURL)
        guard FileManager.default.fileExists(atPath: copiedURL.path), size > 0 else {
            try? FileManager.default.removeItem(at: copiedURL)
            throw NSError(domain: "AmanMuziekEditor", code: 20, userInfo: [
                NSLocalizedDescriptionKey: "bestand is leeg of niet leesbaar"
            ])
        }
        let baseName = (displayName as NSString).deletingPathExtension
        // Deduplicatie op naam + grootte.
        let duplicate = libraryItems.first { item in
            item.kind == .original
                && item.title.lowercased() == baseName.lowercased()
                && LibraryStore.fileSize(for: item) == size
        }
        if let duplicate {
            try? FileManager.default.removeItem(at: copiedURL)
            if playerItemIDs.contains(duplicate.id) {
                // Staat al in de Player: geen dubbele rij.
                return .duplicate
            }
            // Hetzelfde bestand staat al in de Bibliotheek en je
            // importeert het nu zelf in de Player: zet het in de
            // Player-lijst in plaats van een tweede kopie te maken.
            playerItemIDs.insert(duplicate.id)
            persistPlayerMembership()
            if let index = libraryItems.firstIndex(where: { $0.id == duplicate.id }) {
                libraryItems[index].inPlayer = true
                persistLibrary()
            }
            return .added
        }

        let metadata = await AudioImporter.readMetadata(sourceURL: copiedURL)
        let id = UUID()
        let dir = try LibraryStore.folder(for: .original)
        let safeBase = AudioExporter.sanitizedFileName(baseName)
        var ext = copiedURL.pathExtension.lowercased()
        var durationSeconds: Double = 0
        var storedURL: URL

        if let audioFile = try? AVAudioFile(forReading: copiedURL), audioFile.length > 0 {
            // Direct afspeelbaar: origineel gecomprimeerd bewaren.
            durationSeconds = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            if ext.isEmpty { ext = "mp3" }
            let fileName = LibraryStore.uniqueFileName(base: safeBase, ext: ext, in: dir)
            storedURL = dir.appendingPathComponent(fileName)
            try FileManager.default.moveItem(at: copiedURL, to: storedURL)
        } else {
            // Video/container of onbekend formaat: geluid eruit halen
            // naar WAV (zoals de editor-import), kopie daarna weg.
            let normalized = try await AudioImporter.normalize(
                sourceURL: copiedURL, displayName: displayName
            )
            try? FileManager.default.removeItem(at: copiedURL)
            if let audioFile = try? AVAudioFile(forReading: normalized) {
                durationSeconds = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            }
            ext = "wav"
            let fileName = LibraryStore.uniqueFileName(base: safeBase, ext: ext, in: dir)
            storedURL = dir.appendingPathComponent(fileName)
            try FileManager.default.moveItem(at: normalized, to: storedURL)
        }

        var coverFileName: String?
        if let artwork = metadata.artworkData, let image = UIImage(data: artwork),
           let jpeg = CoverPhotoPicker.jpegData(from: image) {
            coverFileName = LibraryStore.saveCover(jpeg, itemID: id)
        }
        let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = LibraryItem(
            id: id, kind: .original,
            title: (title?.isEmpty == false) ? title! : baseName,
            artist: metadata.artist ?? "", album: metadata.album ?? "",
            fileName: storedURL.lastPathComponent, coverFileName: coverFileName,
            duration: durationSeconds, createdAt: Date(), lastOpenedAt: nil,
            sourceItemID: nil, tempo: 1, pitchSemitones: 0,
            eqGains: EQBands.zeros, eqEnabled: true, volume: 1,
            formatLabel: ext.uppercased(), inPlayer: true
        )
        libraryItems.append(item)
        // Alleen van de Player: onzichtbaar in de Bibliotheek tot
        // je het zelf verplaatst via het menu van het nummer.
        playerItemIDs.insert(item.id)
        playerOnlyItemIDs.insert(item.id)
        persistPlayerMembership()
        persistLibrary()
        return .added
    }

    // MARK: - Bewerkingen kopiëren/plakken en Mijn presets

    /// Alle bewerkingsinstellingen samen, om te kopiëren naar een
    /// ander nummer of als eigen preset te bewaren. Knippen zit er
    /// bewust niet in (ander nummer, andere lengte), net als
    /// titel/artiest/hoes.
    struct EditSettingsSnapshot: Codable, Equatable {
        var tempo: Double
        var pitchSemitones: Double
        var slowedEnabled: Bool
        var slowedFactor: Double
        var reverbAmount: Double
        var reverbSpace: String
        var eqGains: [Double]
        var eqEnabled: Bool
        var volume: Double
        var normalize: Bool
        var fadeIn: Double
        var fadeOut: Double
        var sourceTitle: String
    }

    struct UserPreset: Codable, Identifiable, Equatable {
        var id: UUID
        var name: String
        var settings: EditSettingsSnapshot
    }

    @Published private(set) var copiedSettings: EditSettingsSnapshot?
    @Published private(set) var userPresets: [UserPreset] = []

    var currentSettingsSnapshot: EditSettingsSnapshot {
        EditSettingsSnapshot(
            tempo: tempo, pitchSemitones: pitchSemitones,
            slowedEnabled: slowedEnabled, slowedFactor: slowedFactor,
            reverbAmount: reverbAmount, reverbSpace: reverbSpace,
            eqGains: EQBands.migrated(eqGains), eqEnabled: eqEnabled,
            volume: volume, normalize: normalize,
            fadeIn: fadeIn, fadeOut: fadeOut,
            sourceTitle: metaTitle.isEmpty ? fileName : metaTitle
        )
    }

    func loadCopiedAndPresets() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "gekopieerdeBewerkingen") {
            copiedSettings = try? JSONDecoder().decode(EditSettingsSnapshot.self, from: data)
        }
        if let data = defaults.data(forKey: "mijnPresets") {
            userPresets = (try? JSONDecoder().decode([UserPreset].self, from: data)) ?? []
        }
    }

    private func persistCopied() {
        let defaults = UserDefaults.standard
        if let copiedSettings,
           let data = try? JSONEncoder().encode(copiedSettings) {
            defaults.set(data, forKey: "gekopieerdeBewerkingen")
        } else {
            defaults.removeObject(forKey: "gekopieerdeBewerkingen")
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(userPresets) {
            UserDefaults.standard.set(data, forKey: "mijnPresets")
        }
    }

    /// Kopieer de huidige instellingen in Bewerken.
    func copyCurrentSettings() {
        copiedSettings = currentSettingsSnapshot
        persistCopied()
        statusMessage = "Bewerkingen van “\(copiedSettings?.sourceTitle ?? "")” gekopieerd. Open een ander nummer en tik op Plakken. Knippen en titel/hoes worden niet meegekopieerd."
    }

    /// Kopieer de bewerkingen van een bewaarde versie (Bibliotheek).
    func copySettings(from item: LibraryItem) {
        copiedSettings = EditSettingsSnapshot(
            tempo: item.tempo, pitchSemitones: item.pitchSemitones,
            slowedEnabled: item.slowedFactor != nil || item.reverbAmount != nil,
            slowedFactor: item.slowedFactor ?? 1.0,
            reverbAmount: item.reverbAmount ?? 0,
            reverbSpace: item.reverbSpace ?? "groot",
            eqGains: EQBands.migrated(item.eqGains), eqEnabled: item.eqEnabled,
            volume: item.volume, normalize: item.normalize ?? true,
            fadeIn: item.fadeIn ?? 0, fadeOut: item.fadeOut ?? 0,
            sourceTitle: item.title
        )
        persistCopied()
        statusMessage = "Bewerkingen van “\(item.title)” gekopieerd. Ga naar Bewerken, open een ander nummer en tik op Plakken. Knippen en titel/hoes worden niet meegekopieerd."
    }

    func clearCopiedSettings() {
        copiedSettings = nil
        persistCopied()
    }

    /// Plak de gekopieerde bewerkingen op het geopende nummer.
    func pasteCopiedSettings() {
        guard let copiedSettings else { return }
        applySettingsSnapshot(copiedSettings)
        statusMessage = "Bewerkingen van “\(copiedSettings.sourceTitle)” geplakt. Stel gerust bij en bewaar als nieuwe versie."
    }

    func applySettingsSnapshot(_ snapshot: EditSettingsSnapshot) {
        tempo = snapshot.tempo
        pitchSemitones = snapshot.pitchSemitones
        slowedEnabled = snapshot.slowedEnabled
        slowedFactor = snapshot.slowedFactor
        reverbAmount = snapshot.reverbAmount
        reverbSpace = snapshot.reverbSpace
        eqGains = EQBands.migrated(snapshot.eqGains)
        eqEnabled = snapshot.eqEnabled
        volume = snapshot.volume
        normalize = snapshot.normalize
        fadeIn = snapshot.fadeIn
        fadeOut = snapshot.fadeOut
        hearOriginal = false
    }

    func saveUserPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        userPresets.append(UserPreset(
            id: UUID(), name: trimmed, settings: currentSettingsSnapshot
        ))
        persistPresets()
        statusMessage = "Preset “\(trimmed)” bewaard in Mijn presets."
    }

    func applyUserPreset(_ preset: UserPreset) {
        applySettingsSnapshot(preset.settings)
        statusMessage = "Preset “\(preset.name)” toegepast. Stel gerust bij."
    }

    func renameUserPreset(_ preset: UserPreset, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = userPresets.firstIndex(where: { $0.id == preset.id }) else { return }
        userPresets[index].name = trimmed
        persistPresets()
    }

    func deleteUserPreset(_ preset: UserPreset) {
        userPresets.removeAll { $0.id == preset.id }
        persistPresets()
        statusMessage = "Preset “\(preset.name)” verwijderd."
    }

    /// Actief zolang alle waarden nog precies van de preset zijn.
    func isUserPresetActive(_ preset: UserPreset) -> Bool {
        let current = currentSettingsSnapshot
        let saved = preset.settings
        return abs(current.tempo - saved.tempo) < 0.001
            && abs(current.pitchSemitones - saved.pitchSemitones) < 0.01
            && current.slowedEnabled == saved.slowedEnabled
            && abs(current.slowedFactor - saved.slowedFactor) < 0.001
            && abs(current.reverbAmount - saved.reverbAmount) < 0.001
            && current.reverbSpace == saved.reverbSpace
            && current.eqEnabled == saved.eqEnabled
            && zip(current.eqGains, saved.eqGains).allSatisfy { abs($0 - $1) < 0.001 }
            && abs(current.volume - saved.volume) < 0.001
            && current.normalize == saved.normalize
            && abs(current.fadeIn - saved.fadeIn) < 0.01
            && abs(current.fadeOut - saved.fadeOut) < 0.01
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
                duration: editedDuration,
                createdAt: Date(), lastOpenedAt: Date(),
                sourceItemID: currentSourceItemID,
                tempo: settings.tempo, pitchSemitones: settings.pitchSemitones,
                eqGains: settings.eqGains, eqEnabled: settings.eqEnabled, volume: settings.volume,
                formatLabel: format.label,
                fadeIn: fadeIn, fadeOut: fadeOut, normalize: normalize,
                slowedFactor: slowedEnabled && slowedFactor < 0.999 ? slowedFactor : nil,
                reverbAmount: slowedEnabled && reverbAmount > 0.001 ? reverbAmount : nil,
                reverbSpace: slowedEnabled ? reverbSpace : nil,
                trimStart: isTrimmed ? trimStart : nil,
                trimEnd: isTrimmed ? effectiveTrimEnd : nil
            )
            libraryItems.append(item)
            persistLibrary()
            return destination
        } catch {
            return exportedURL
        }
    }
}
