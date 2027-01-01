import AVKit
import SwiftUI
import UIKit

/// Netjes gesorteerde indeling met drie tabbladen:
/// - Bewerken: rustig beginscherm met keuzeknoppen, speler en
///   gegroepeerde bewerksecties; bewaren via één knop + scherm.
/// - Bibliotheek: de mappen Origineel en Bewerkt.
/// - Recent: recente muziek met wis-optie.
struct ContentView: View {
    @StateObject private var model = AudioEditorModel()
    @State private var selectedTab = 0
    @State private var showImporter = false
    @State private var showPhotoPicker = false
    @State private var showCoverPicker = false
    @State private var showSaveSheet = false
    @State private var scrubbing = false
    @State private var scrubTime: Double = 0
    // Ingeklapte staat van de secties wordt onthouden.
    @AppStorage("sectieTempoOpen") private var tempoOpen = true
    @AppStorage("sectieEQOpen") private var eqOpen = true
    @AppStorage("sectieVolumeOpen") private var volumeOpen = true
    /// Weergave: automatisch (volgt iOS), dag of nacht.
    @AppStorage("weergaveModus") private var appearanceMode = "automatisch"
    @AppStorage("trillingenAan") private var hapticsOn = true
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @AppStorage("hoesGloedAan") private var coverGlowOn = true
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false
    @AppStorage("standaardFormaat") private var defaultFormat = "mp3"
    @State private var coverGlowColor = Color.purple
    @State private var showResetSettingsConfirm = false

    var body: some View {
        TabView(selection: $selectedTab) {
            editTab
                .tabItem { Label("Bewerken", systemImage: "slider.horizontal.3") }
                .tag(0)
            libraryTab
                .tabItem { Label("Bibliotheek", systemImage: "folder.fill") }
                .tag(1)
            recentTab
                .tabItem { Label("Recent", systemImage: "clock.arrow.circlepath") }
                .tag(2)
            settingsTab
                .tabItem { Label("Instellingen", systemImage: "gearshape.fill") }
                .tag(3)
        }
        .preferredColorScheme(
            appearanceMode == "dag" ? .light
                : appearanceMode == "nacht" ? .dark
                : nil
        )
        .toolbarBackground(liquidGlassOn ? .ultraThinMaterial : .regularMaterial, for: .tabBar)
        .onAppear { updateCoverGlow() }
        .onChange(of: model.coverJPEGData) { _, _ in updateCoverGlow() }
        .sheet(isPresented: $showImporter) {
            // UIKit-picker met asCopy: iOS kopieert het bestand zelf
            // naar de app (ook iCloud/Downloads/andere apps), zodat
            // tikken altijd iets oplevert: laden of een foutmelding.
            DocumentMusicPicker { copiedURL, displayName, errorMessage in
                showImporter = false
                if let copiedURL, let displayName {
                    model.importFile(from: copiedURL, displayName: displayName)
                } else if let errorMessage {
                    model.errorMessage = errorMessage
                }
                // Annuleren: bewust geen melding.
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoVideoPicker { copiedURL, displayName, errorMessage in
                showPhotoPicker = false
                if let copiedURL, let displayName {
                    model.importFromPhotos(copiedURL: copiedURL, displayName: displayName)
                } else if let errorMessage {
                    model.errorMessage = errorMessage
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showCoverPicker) {
            CoverPhotoPicker { jpegData, errorMessage in
                showCoverPicker = false
                if let jpegData {
                    model.coverJPEGData = jpegData
                } else if let errorMessage {
                    model.errorMessage = errorMessage
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showSaveSheet) {
            saveSheet
        }
        .alert("Er ging iets mis", isPresented: errorBinding) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }

    // MARK: - Tabblad Bewerken

    private var editTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if model.isImporting {
                        card {
                            HStack(spacing: 10) {
                                ProgressRing()
                                Text("Muziek laden…")
                                    .font(.subheadline)
                            }
                        }
                    }
                    chooseCard
                    if model.hasFile {
                        playerCard
                        tempoPitchCard
                        equalizerCard
                        volumeEffectsCard
                        saveButton
                    }
                    if let status = model.statusMessage, !model.isImporting {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("Aman Muziek Editor · versie 3.0")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding()
            }
            .background { appBackground }
            .navigationTitle("Muziek Editor")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var libraryTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LibraryCard(model: model, mode: .library)
                }
                .padding()
            }
            .background { appBackground }
            .navigationTitle("Bibliotheek")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var recentTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LibraryCard(model: model, mode: .recent)
                }
                .padding()
            }
            .background { appBackground }
            .navigationTitle("Recent")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Achtergrond met hoes-gloed

    @State private var waveDrift = false

    private var appBackground: some View {
        ZStack {
            Color(.systemBackground)
            if liquidGlassOn {
                // Vloeiende teal/groene golven met warm zon-accent,
                // zoals in de referentievideo, plus de hoes-gloed.
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color.teal.opacity(0.55), Color.green.opacity(0.35)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 560, height: 340)
                    .blur(radius: 60)
                    .offset(x: waveDrift ? -90 : -150, y: -260)
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.0, green: 0.55, blue: 0.45).opacity(0.50),
                                     Color.teal.opacity(0.25)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .frame(width: 620, height: 380)
                    .blur(radius: 70)
                    .offset(x: waveDrift ? 170 : 110, y: 330)
                Circle()
                    .fill(Color.orange.opacity(0.42))
                    .frame(width: 300, height: 300)
                    .blur(radius: 80)
                    .offset(x: waveDrift ? 150 : 190, y: -300)
                if coverGlowOn {
                    RadialGradient(
                        colors: [coverGlowColor.opacity(0.34), Color.clear],
                        center: .top,
                        startRadius: 40,
                        endRadius: 540
                    )
                }
            }
        }
        .ignoresSafeArea()
        .animation(reduceAnimations ? nil : .easeInOut(duration: 0.8), value: coverGlowColor)
        .onAppear {
            guard !reduceAnimations, liquidGlassOn else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                waveDrift = true
            }
        }
    }

    /// Gemiddelde kleur van de hoesfoto als zachte gloed; zonder hoes
    /// een rustig paars.
    private func updateCoverGlow() {
        guard let data = model.coverJPEGData, let image = UIImage(data: data),
              let cgImage = image.cgImage else {
            coverGlowColor = .purple
            return
        }
        let size = CGSize(width: 1, height: 1)
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        defer { UIGraphicsEndImageContext() }
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(origin: .zero, size: size))
        guard let pixels = context.data else { return }
        let pixel = pixels.bindMemory(to: UInt8.self, capacity: 4)
        coverGlowColor = Color(
            red: Double(pixel[0]) / 255,
            green: Double(pixel[1]) / 255,
            blue: Double(pixel[2]) / 255
        )
    }

    // MARK: - Tabblad Instellingen

    private var settingsTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    card {
                        sectionTitle("Weergave", systemImage: "circle.lefthalf.filled")
                        GlassSegmented(
                            options: [("automatisch", "Automatisch"), ("dag", "Dag"), ("nacht", "Nacht")],
                            selection: $appearanceMode
                        )
                        Text(appearanceMode == "automatisch"
                             ? "De app volgt de dag/nacht-stand van je iPhone."
                             : appearanceMode == "dag"
                             ? "Altijd lichte weergave."
                             : "Altijd donkere weergave.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle("Liquid glass", isOn: $liquidGlassOn)
                            .font(.subheadline)
                        Text(liquidGlassOn
                             ? "Panelen en onderbalk zijn van glas: transparant met blur."
                             : "Panelen en onderbalk zijn vaste, ondoorzichtige vlakken.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle("Hoes-gloed in achtergrond", isOn: $coverGlowOn)
                            .font(.subheadline)
                        Toggle("Trillingen bij knoppen", isOn: $hapticsOn)
                            .font(.subheadline)
                        Toggle("Animaties verminderen", isOn: $reduceAnimations)
                            .font(.subheadline)
                    }

                    card {
                        sectionTitle("Bewaren", systemImage: "square.and.arrow.down")
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Standaardformaat")
                                .font(.subheadline)
                            GlassSegmented(
                                options: [("mp3", "MP3"), ("wav", "WAV")],
                                selection: $defaultFormat
                            )
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("MP3-kwaliteit")
                                .font(.subheadline)
                            Picker("MP3-kwaliteit", selection: $model.mp3Bitrate) {
                                Text("128 kbps").tag(128)
                                Text("192 kbps").tag(192)
                                Text("320 kbps").tag(320)
                            }
                            .pickerStyle(.segmented)
                        }
                        Toggle("Normaliseren standaard aan", isOn: $model.normalize)
                            .font(.subheadline)
                        Stepper("Fade-in standaard: \(Self.decimal(model.fadeIn)) s",
                                value: $model.fadeIn, in: 0...10, step: 0.5)
                            .font(.subheadline)
                        Stepper("Fade-out standaard: \(Self.decimal(model.fadeOut)) s",
                                value: $model.fadeOut, in: 0...10, step: 0.5)
                            .font(.subheadline)
                    }

                    card {
                        sectionTitle("Afspelen", systemImage: "play.circle")
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Terug/vooruit stap")
                                .font(.subheadline)
                            Picker("Terug/vooruit stap", selection: $model.skipSeconds) {
                                Text("5 s").tag(5.0)
                                Text("10 s").tag(10.0)
                                Text("15 s").tag(15.0)
                                Text("30 s").tag(30.0)
                            }
                            .pickerStyle(.segmented)
                        }
                        Text("Muziek blijft spelen met het scherm uit en is te bedienen via het Bedieningspaneel, het vergrendelscherm en AirPlay (knop bij Afspelen).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    card {
                        sectionTitle("Opslag", systemImage: "internaldrive")
                        HStack {
                            Text("Map Origineel")
                            Spacer()
                            Text(FileSizeFormat.text(bytes: model.storageBytes(for: .original)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        HStack {
                            Text("Map Bewerkt")
                            Spacer()
                            Text(FileSizeFormat.text(bytes: model.storageBytes(for: .edited)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                        Button {
                            model.clearRecent()
                        } label: {
                            Label("Wis recente muziek", systemImage: "clock.arrow.circlepath")
                        }
                        Button {
                            model.clearTemporaryFiles()
                        } label: {
                            Label("Tijdelijke bestanden opruimen", systemImage: "trash")
                        }
                        Text("Recent wissen verwijdert geen muziek; je mappen blijven staan.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    card {
                        sectionTitle("Instellingen terugzetten", systemImage: "arrow.counterclockwise")
                        Button(role: .destructive) {
                            showResetSettingsConfirm = true
                        } label: {
                            Label("Alle instellingen terugzetten", systemImage: "arrow.counterclockwise")
                        }
                        Text("Tempo, pitch, equalizer, volume, fades en weergave gaan terug naar normaal. Je muziek wordt niet verwijderd.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 2) {
                        Text("Aman Muziek Editor · versie 3.0")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("@Aman 👑")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                .padding()
            }
            .background { appBackground }
            .navigationTitle("Instellingen")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Alle instellingen terugzetten?",
                isPresented: $showResetSettingsConfirm,
                titleVisibility: .visible
            ) {
                Button("Terugzetten", role: .destructive) {
                    model.resetAll()
                    model.mp3Bitrate = 320
                    model.skipSeconds = 10
                    appearanceMode = "automatisch"
                    hapticsOn = true
                    liquidGlassOn = true
                    coverGlowOn = true
                    reduceAnimations = false
                    defaultFormat = "mp3"
                    tempoOpen = true
                    eqOpen = true
                    volumeOpen = true
                }
                Button("Annuleren", role: .cancel) {}
            } message: {
                Text("Je muziek in Origineel en Bewerkt blijft gewoon staan.")
            }
        }
    }

    // MARK: - Kaarten (Bewerken)

    private var chooseCard: some View {
        card {
            HStack(spacing: 12) {
                coverPreview(size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.hasFile ? model.fileName : "Bewerk je eigen muziek")
                        .font(.headline)
                        .lineLimit(1)
                    if model.hasFile {
                        Text("\(timeString(model.duration)) · \(FileSizeFormat.text(bytes: model.currentFileSize))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Kies muziek uit Bestanden, of haal het geluid uit een video in Foto's.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            HStack(spacing: 12) {
                Button {
                    showImporter = true
                } label: {
                    Label("Bestanden", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Foto's", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(model.isImporting || model.isExporting)
            if model.isImporting {
                HStack(spacing: 10) {
                    ProgressRing()
                    Text("Muziek laden…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var playerCard: some View {
        card {
            HStack {
                sectionTitle("Afspelen", systemImage: "play.circle")
                Spacer()
                AirPlayButton()
                    .frame(width: 36, height: 36)
                    .accessibilityLabel("AirPlay: kies waar de muziek speelt")
            }
            coverPreview(size: 190)
                .frame(maxWidth: .infinity)
                .shadow(color: coverGlowColor.opacity(0.55), radius: 26, y: 10)
                .scaleEffect(model.isPlaying ? 1.0 : 0.97)
                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.isPlaying)
            Text(model.metaTitle.isEmpty ? model.fileName : model.metaTitle)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            if !model.metaArtist.isEmpty {
                Text(model.metaArtist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            HStack {
                Text(timeString(scrubbing ? scrubTime : model.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(timeString(model.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if model.waveformPeaks.isEmpty {
                Slider(
                    value: Binding(
                        get: { scrubbing ? scrubTime : model.currentTime },
                        set: { scrubTime = $0 }
                    ),
                    in: 0...max(model.duration, 0.01)
                ) { editing in
                    withAnimation(.easeInOut(duration: 0.15)) {
                        scrubbing = editing
                    }
                    if editing {
                        scrubTime = model.currentTime
                    } else {
                        model.seek(to: scrubTime)
                    }
                }
                .tint(.teal)
            } else {
                WaveformView(
                    peaks: model.waveformPeaks,
                    progress: model.duration > 0
                        ? (scrubbing ? scrubTime : model.currentTime) / model.duration
                        : 0
                ) { fraction, finished in
                    scrubbing = !finished
                    scrubTime = fraction * model.duration
                    if finished {
                        model.seek(to: scrubTime)
                    }
                }
                .frame(height: 64)
            }
            HStack(spacing: 28) {
                Button {
                    model.seek(to: max(0, model.currentTime - model.skipSeconds))
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "gobackward")
                            .font(.title2)
                        Text("\(Int(model.skipSeconds))s")
                            .font(.caption2.monospacedDigit())
                    }
                }
                .accessibilityLabel("\(Int(model.skipSeconds)) seconden terug")
                Button {
                    model.togglePlayPause()
                    if hapticsOn {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 62))
                        .contentTransition(.symbolEffect(.replace))
                        .shadow(color: coverGlowColor.opacity(0.5), radius: 14, y: 5)
                }
                .buttonStyle(GlassPressStyle())
                Button {
                    model.seek(to: min(model.duration, model.currentTime + model.skipSeconds))
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "goforward")
                            .font(.title2)
                        Text("\(Int(model.skipSeconds))s")
                            .font(.caption2.monospacedDigit())
                    }
                }
                .accessibilityLabel("\(Int(model.skipSeconds)) seconden vooruit")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var tempoPitchCard: some View {
        card {
            SectionHeader(
                title: "Tempo & Pitch",
                systemImage: "gauge.with.dots.needle.50percent",
                expanded: $tempoOpen,
                reset: { model.resetTempoPitch() }
            )
            if tempoOpen {
                FineSlider(
                    label: "Tempo",
                    valueText: "\(Int((model.tempo * 100).rounded()))%",
                    value: $model.tempo,
                    range: 0.5...2.0,
                    step: 0.01,
                    inputTitle: "Tempo instellen",
                    inputHint: "Typ een tempo tussen 50 en 200 procent, bijvoorbeeld 96 of 150.",
                    toDisplay: { $0 * 100 },
                    fromDisplay: { $0 / 100 },
                    displayText: { "\(Int($0.rounded()))" },
                    neutralValue: 1.0
                )
                Text("Sneller of langzamer, zonder dat de stem hoger of lager klinkt. Tik op het percentage om het exact te typen; houd − of + ingedrukt om sneller te stappen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FineSlider(
                    label: "Pitch",
                    valueText: "\(signed(model.pitchSemitones)) halve tonen",
                    value: $model.pitchSemitones,
                    range: -12...12,
                    step: 0.5,
                    inputTitle: "Pitch instellen",
                    inputHint: "Typ halve tonen tussen -12 en +12, bijvoorbeeld 4 of -2,5.",
                    toDisplay: { $0 },
                    fromDisplay: { $0 },
                    displayText: { ContentView.decimal($0) },
                    neutralValue: 0
                )
                Text("Hoger of lager, zonder dat het tempo verandert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var equalizerCard: some View {
        card {
            SectionHeader(
                title: "Equalizer",
                systemImage: "slider.horizontal.3",
                expanded: $eqOpen,
                toggle: $model.eqEnabled,
                reset: { model.resetEqualizer() }
            )
            if eqOpen {
                Text(model.eqEnabled
                     ? "Equalizer staat aan. Schuif per band, of tik + en − voor stappen van 0,5 dB."
                     : "Equalizer staat uit: hij doet nu niets, ook niet bij het bewaren. Je instellingen blijven staan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EQPresets.all, id: \.name) { preset in
                            presetButton(preset.name, gains: preset.gains)
                        }
                    }
                }
                .disabled(!model.eqEnabled)
                .opacity(model.eqEnabled ? 1 : 0.45)
                HStack(alignment: .top, spacing: 2) {
                    ForEach(0..<EQBands.count, id: \.self) { index in
                        EQBandColumn(
                            label: EQBands.labels[index],
                            value: Binding(
                                get: { index < model.eqGains.count ? model.eqGains[index] : 0 },
                                set: { model.eqGains[index] = $0 }
                            )
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
                .disabled(!model.eqEnabled)
                .opacity(model.eqEnabled ? 1 : 0.45)
            }
        }
    }

    private var volumeEffectsCard: some View {
        card {
            SectionHeader(
                title: "Volume & Effecten",
                systemImage: "speaker.wave.2",
                expanded: $volumeOpen,
                reset: { model.resetVolumeEffects() }
            )
            if volumeOpen {
                FineSlider(
                    label: "Volume",
                    valueText: "\(Int((model.volume * 100).rounded()))%",
                    value: $model.volume,
                    range: 0...1.5,
                    step: 0.01,
                    inputTitle: "Volume instellen",
                    inputHint: "Typ een volume tussen 0 en 150 procent, bijvoorbeeld 100.",
                    toDisplay: { $0 * 100 },
                    fromDisplay: { $0 / 100 },
                    displayText: { "\(Int($0.rounded()))" },
                    neutralValue: 1.0
                )
                FineSlider(
                    label: "Fade-in",
                    valueText: "\(Self.decimal(model.fadeIn)) s",
                    value: $model.fadeIn,
                    range: 0...10,
                    step: 0.5,
                    inputTitle: "Fade-in instellen",
                    inputHint: "Typ seconden tussen 0 en 10, bijvoorbeeld 2,5.",
                    toDisplay: { $0 },
                    fromDisplay: { $0 },
                    displayText: { ContentView.decimal($0) }
                )
                FineSlider(
                    label: "Fade-out",
                    valueText: "\(Self.decimal(model.fadeOut)) s",
                    value: $model.fadeOut,
                    range: 0...10,
                    step: 0.5,
                    inputTitle: "Fade-out instellen",
                    inputHint: "Typ seconden tussen 0 en 10, bijvoorbeeld 2,5.",
                    toDisplay: { $0 },
                    fromDisplay: { $0 },
                    displayText: { ContentView.decimal($0) }
                )
                Toggle("Normaliseren (luidste piek op 99%)", isOn: $model.normalize)
                    .font(.subheadline)
                    .tint(.teal)
                Toggle("Origineel horen (A/B-vergelijking)", isOn: $model.hearOriginal)
                    .font(.subheadline)
                    .tint(.teal)
                Text(model.hearOriginal
                     ? "Je hoort nu het origineel, zonder bewerking."
                     : "Je hoort nu je bewerking. Zet aan om het origineel te vergelijken.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                Button(role: .destructive) {
                    model.resetAll()
                } label: {
                    Label("Alle bewerkingen resetten", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private var saveButton: some View {
        Button {
            showSaveSheet = true
        } label: {
            Label("Bewaren / Exporteren", systemImage: "square.and.arrow.down")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.isImporting || model.isExporting)
    }

    // MARK: - Bewaarscherm (metadata + formaat + grootte)

    private var saveSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    card {
                        sectionTitle("Titel & hoes", systemImage: "music.note")
                        Text("Pas hier titel, artiest, album en hoesfoto aan. De titel wordt ook de bestandsnaam. Je mag dit overslaan en direct bewaren.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        metadataField(label: "Titel", text: $model.metaTitle)
                        metadataField(label: "Artiest", text: $model.metaArtist)
                        metadataField(label: "Album", text: $model.metaAlbum)
                        HStack(spacing: 12) {
                            coverPreview(size: 72)
                            VStack(alignment: .leading, spacing: 8) {
                                Button {
                                    showCoverPicker = true
                                } label: {
                                    Label(model.coverJPEGData == nil ? "Hoesfoto kiezen" : "Andere hoesfoto",
                                          systemImage: "photo")
                                }
                                .buttonStyle(.bordered)
                                if model.coverJPEGData != nil {
                                    Button(role: .destructive) {
                                        model.coverJPEGData = nil
                                    } label: {
                                        Label("Foto verwijderen", systemImage: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            Spacer()
                        }
                        Text("Titel, artiest, album en hoesfoto worden in de MP3 bewaard, zodat spelers ze tonen. Bij WAV worden titel, artiest en album bewaard; een foto kan niet in een WAV-bestand.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    card {
                        sectionTitle("Formaat & grootte", systemImage: "doc")
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Formaat")
                                .font(.subheadline)
                            GlassSegmented(
                                options: [("mp3", "MP3"), ("wav", "WAV")],
                                selection: $defaultFormat
                            )
                            Text("MP3-kwaliteit")
                                .font(.subheadline)
                            Picker("MP3-kwaliteit", selection: $model.mp3Bitrate) {
                                Text("128 kbps").tag(128)
                                Text("192 kbps").tag(192)
                                Text("320 kbps").tag(320)
                            }
                            .pickerStyle(.segmented)
                        }
                        Text("WAV wordt \(FileSizeFormat.text(bytes: model.expectedWAVSize))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text("MP3 wordt ongeveer \(FileSizeFormat.text(bytes: model.expectedMP3Size))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            model.export(format: defaultFormat == "wav" ? .wav : .mp3)
                        } label: {
                            Label("Bewaar als \(defaultFormat == "wav" ? "WAV" : "MP3")",
                                  systemImage: defaultFormat == "wav" ? "waveform" : "music.note")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isExporting)
                        Button {
                            model.export(format: defaultFormat == "wav" ? .mp3 : .wav)
                        } label: {
                            Label("Liever als \(defaultFormat == "wav" ? "MP3" : "WAV") bewaren",
                                  systemImage: "arrow.left.arrow.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isExporting)
                        if model.isExporting {
                            HStack(spacing: 10) {
                                ProgressRing()
                                Text("Bezig met bewaren…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let exportedURL = model.exportedURL {
                            ShareLink(item: exportedURL) {
                                Label("Deel / bewaar \(exportedURL.lastPathComponent)",
                                      systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            Text("Exacte grootte: \(FileSizeFormat.text(bytes: model.exportedFileSize)). De versie staat in Bibliotheek → Bewerkt en is via delen ook in Bestanden te zetten.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .background { appBackground }
            .navigationTitle("Bewaren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { showSaveSheet = false }
                }
            }
            .alert("Er ging iets mis", isPresented: errorBinding) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    // MARK: - Bouwstenen

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if liquidGlassOn {
                RoundedRectangle(cornerRadius: 22)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55),
                                             Color.white.opacity(0.08),
                                             Color.teal.opacity(0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    }
            } else {
                RoundedRectangle(cornerRadius: 22)
                    .fill(Color(.secondarySystemBackground))
            }
        }
        .shadow(color: .black.opacity(liquidGlassOn ? 0.14 : 0.06), radius: 16, y: 8)
        .animation(reduceAnimations ? nil : .easeInOut(duration: 0.35), value: liquidGlassOn)
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func metadataField(label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder
    private func coverPreview(size: CGFloat) -> some View {
        if let data = model.coverJPEGData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.tertiarySystemBackground))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
        }
    }

    private func presetButton(_ title: String, gains: [Double]) -> some View {
        Button(title) {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                model.applyPreset(gains)
            }
            if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func signed(_ value: Double) -> String {
        let text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return value > 0 ? "+\(text)" : text
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}


// MARK: - Sectiekop met in-/uitklappen, schakelaar en reset

/// Kop van een bewerksectie: titel, chevron om in/uit te klappen,
/// optioneel een aan/uit-schakelaar (equalizer) en een reset-pijl
/// die alleen deze sectie terugzet.
struct SectionHeader: View {
    let title: String
    let systemImage: String
    @Binding var expanded: Bool
    var toggle: Binding<Bool>? = nil
    var reset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemBackground), in: Circle())
            }
            .accessibilityLabel(expanded ? "\(title) inklappen" : "\(title) uitklappen")
            Spacer()
            if let toggle {
                Toggle("", isOn: toggle)
                    .labelsHidden()
                    .tint(.teal)
                    .accessibilityLabel("\(title) aan of uit")
            }
            Button {
                reset()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemBackground), in: Circle())
            }
            .accessibilityLabel("\(title) resetten")
        }
    }
}

// MARK: - Fijne schuif met −/+, exacte waarde en typen

/// Schuif met min- en plusknoppen voor fijne stappen (ingedrukt
/// houden = versneld stappen) en een tikbare exacte waarde om het
/// getal zelf te typen.
struct FineSlider: View {
    let label: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let inputTitle: String
    let inputHint: String
    var toDisplay: (Double) -> Double
    var fromDisplay: (Double) -> Double
    var displayText: (Double) -> String
    var neutralValue: Double? = nil

    @State private var showInput = false
    @State private var inputText = ""

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(.subheadline)
                Spacer()
                Button {
                    inputText = displayText(toDisplay(value))
                    showInput = true
                } label: {
                    Text(valueText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText())
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: valueText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                .accessibilityLabel("\(label) is \(valueText). Tik om exact in te stellen")
            }
            HStack(spacing: 10) {
                StepButton(systemName: "minus", accessibilityLabel: "\(label) verlagen") {
                    stepBy(-step)
                }
                Slider(value: $value, in: range, step: step)
                StepButton(systemName: "plus", accessibilityLabel: "\(label) verhogen") {
                    stepBy(step)
                }
            }
        }
        .alert(inputTitle, isPresented: $showInput) {
            TextField("Waarde", text: $inputText)
                .keyboardType(.numbersAndPunctuation)
            Button("Annuleren", role: .cancel) {}
            Button("Stel in") { applyInput() }
        } message: {
            Text(inputHint)
        }
    }

    private func stepBy(_ delta: Double) {
        let old = value
        let new = snapped(value + delta)
        guard new != old else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            value = new
        }
        // Lichte tik bij elke stap; iets steviger bij neutraal
        // (100% / 0), zodat je voelt dat je weer op normaal staat.
        if let neutralValue, abs(new - neutralValue) < 0.0001, abs(old - neutralValue) > 0.0001 {
            if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        } else {
            if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
    }

    private func snapped(_ raw: Double) -> Double {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        let steps = ((clamped - range.lowerBound) / step).rounded()
        return min(max(range.lowerBound + steps * step, range.lowerBound), range.upperBound)
    }

    private func applyInput() {
        let cleaned = inputText
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let typed = Double(cleaned) else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            value = snapped(fromDisplay(typed))
        }
        if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
}

/// Ronde −/+ -knop: één tik = één stap, ingedrukt houden = versneld
/// doorstappen.
struct StepButton: View {
    let systemName: String
    let accessibilityLabel: String
    var size: CGFloat = 34
    var action: () -> Void

    @State private var pressStart: Date?
    @State private var repeatTimer: Timer?
    @State private var isPressing = false

    var body: some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.bold))
            .frame(width: size, height: size)
            .background(Color(.tertiarySystemBackground), in: Circle())
            .opacity(isPressing ? 0.6 : 1)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard pressStart == nil else { return }
                        pressStart = Date()
                        isPressing = true
                        let timer = Timer(
                            fire: Date().addingTimeInterval(0.45),
                            interval: 0.08,
                            repeats: true
                        ) { _ in action() }
                        RunLoop.main.add(timer, forMode: .common)
                        repeatTimer = timer
                    }
                    .onEnded { _ in
                        let held = pressStart.map { Date().timeIntervalSince($0) } ?? 0
                        repeatTimer?.invalidate()
                        repeatTimer = nil
                        pressStart = nil
                        isPressing = false
                        if held < 0.45 { action() }
                    }
            )
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Eén verticale equalizerband

/// Verticale band zoals in de referentie: waarde bovenaan, + boven de
/// schuif, − eronder en het frequentielabel onderaan.
struct EQBandColumn: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 6) {
            Text(eqValueText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            StepButton(systemName: "plus", accessibilityLabel: "Band \(label) verhogen", size: 30) {
                stepBand(by: 0.5)
            }
            Slider(value: $value, in: -12...12, step: 0.5)
                .rotationEffect(.degrees(-90))
                .frame(width: 150, height: 30)
                .frame(width: 32, height: 150)
                .accessibilityLabel("Equalizerband \(label)")
                .accessibilityValue("\(eqValueText) decibel")
            StepButton(systemName: "minus", accessibilityLabel: "Band \(label) verlagen", size: 30) {
                stepBand(by: -0.5)
            }
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
    }

    private func stepBand(by delta: Double) {
        let old = value
        let new = min(12, max(-12, value + delta))
        guard new != old else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            value = new
        }
        if new == 0, old != 0 {
            if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        } else {
            if UserDefaults.standard.object(forKey: "trillingenAan") == nil || UserDefaults.standard.bool(forKey: "trillingenAan") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
    }

    private var eqValueText: String {
        let text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return value >= 0 ? "+\(text)" : text
    }
}

// MARK: - AirPlay-knop

/// Systeemknop om de uitvoer te kiezen (AirPlay, Bluetooth, …).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .systemBlue
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}


// MARK: - Glijdende glazen selectiepil

/// Segmentkeuze als glazen pil met een vloeistof-indicator die met
/// springfysica tussen de opties glijdt (matchedGeometryEffect).
struct GlassSegmented: View {
    let options: [(value: String, label: String)]
    @Binding var selection: String
    @Namespace private var pillNamespace
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                Button {
                    withAnimation(reduceAnimations ? nil : .spring(response: 0.42, dampingFraction: 0.78)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(selection == option.value ? .semibold : .regular))
                        .foregroundStyle(selection == option.value ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selection == option.value {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.teal, Color(red: 0.0, green: 0.45, blue: 0.40)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                                    }
                                    .shadow(color: Color.teal.opacity(0.45), radius: 8, y: 3)
                                    .matchedGeometryEffect(id: "selectiepil", in: pillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            if liquidGlassOn {
                Capsule().fill(.ultraThinMaterial)
                    .overlay { Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 1) }
            } else {
                Capsule().fill(Color(.tertiarySystemBackground))
            }
        }
    }
}

// MARK: - Golfvorm-speler

/// Golfvorm met teal balken; het gespeelde deel kleurt warm oranje.
/// Sleep of tik om te scrubben.
struct WaveformView: View {
    let peaks: [Float]
    let progress: Double
    var onScrub: (_ fraction: Double, _ finished: Bool) -> Void

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let barWidth = max(2, width / CGFloat(max(peaks.count, 1)) - 1.5)
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(Array(peaks.enumerated()), id: \.offset) { index, peak in
                    let fraction = peaks.isEmpty ? 0 : Double(index) / Double(peaks.count)
                    RoundedRectangle(cornerRadius: barWidth / 2)
                        .fill(fraction <= progress
                              ? Color.orange
                              : Color.teal.opacity(0.45))
                        .frame(
                            width: barWidth,
                            height: max(4, CGFloat(peak) * height)
                        )
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(0, value.location.x / max(width, 1)), 1)
                        onScrub(fraction, false)
                    }
                    .onEnded { value in
                        let fraction = min(max(0, value.location.x / max(width, 1)), 1)
                        onScrub(fraction, true)
                    }
            )
            .accessibilityLabel("Golfvorm, sleep om te scrubben")
            .accessibilityValue("\(Int(progress * 100)) procent")
        }
    }
}

// MARK: - Ronde voortgangsring

/// Draaiende glazen ring tijdens laden/bewaren.
struct ProgressRing: View {
    @State private var spinning = false
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.teal.opacity(0.20), lineWidth: 4)
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(
                    LinearGradient(
                        colors: [Color.teal, Color.orange],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(spinning ? 360 : 0))
        }
        .frame(width: 30, height: 30)
        .onAppear {
            guard !reduceAnimations else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                spinning = true
            }
        }
        .accessibilityLabel("Bezig")
    }
}

// MARK: - Indruk-morph voor glazen knoppen

/// Knop die bij indrukken zacht inkrimpt en terugveert, als een
/// glazen druppel.
struct GlassPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .animation(.spring(response: 0.32, dampingFraction: 0.55), value: configuration.isPressed)
    }
}
