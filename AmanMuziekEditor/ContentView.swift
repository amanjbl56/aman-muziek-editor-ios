import SwiftUI
import UIKit
import UniformTypeIdentifiers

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

    /// Vrijwel alles selecteerbaar maken in Bestanden, zodat muziek
    /// nooit meer uitgrijsd is. De app controleert daarna zelf of het
    /// bestand bruikbaar geluid bevat en meldt dat eerlijk als dat
    /// niet zo is.
    private var importTypes: [UTType] {
        var types: [UTType] = [.item, .data, .audio, .movie, .audiovisualContent]
        let extensions = [
            "mp3", "wav", "wave", "m4a", "m4b", "aac", "flac", "aiff", "aif",
            "caf", "amr", "awb", "alac", "mp2", "mp1", "aifc", "au", "snd",
            "w64", "rf64", "oga", "ogg", "opus", "wma", "mka", "ape", "wv",
            "tta", "dsf", "dff", "mid", "midi",
            "mp4", "mov", "m4v", "3gp", "3gpp", "3g2", "avi", "mkv", "webm",
            "ts", "mts", "m2ts", "mpg", "mpeg", "wmv", "flv"
        ]
        for ext in extensions {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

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
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: importTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    model.importFile(from: url)
                }
            case .failure(let error):
                model.errorMessage = "Bestand kiezen is mislukt.\n\n(\(error.localizedDescription))"
            }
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
                    Text("Aman Muziek Editor · versie 2.0")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding()
            }
            .background(Color(.systemBackground))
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
            .background(Color(.systemBackground))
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
            .background(Color(.systemBackground))
            .navigationTitle("Recent")
            .navigationBarTitleDisplayMode(.inline)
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
                    ProgressView()
                    Text("Muziek laden…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var playerCard: some View {
        card {
            sectionTitle("Afspelen", systemImage: "play.circle")
            HStack {
                Text(timeString(scrubbing ? scrubTime : model.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(timeString(model.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubTime : model.currentTime },
                    set: { scrubTime = $0 }
                ),
                in: 0...max(model.duration, 0.01)
            ) { editing in
                scrubbing = editing
                if editing {
                    scrubTime = model.currentTime
                } else {
                    model.seek(to: scrubTime)
                }
            }
            HStack(spacing: 28) {
                Button {
                    model.seek(to: max(0, model.currentTime - 10))
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title2)
                }
                Button {
                    model.togglePlayPause()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                }
                Button {
                    model.seek(to: min(model.duration, model.currentTime + 10))
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.title2)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var tempoPitchCard: some View {
        card {
            sectionTitle("Tempo & Pitch", systemImage: "gauge.with.dots.needle.50percent")
            sliderRow(
                label: "Tempo",
                valueText: "\(Int((model.tempo * 100).rounded()))%",
                value: $model.tempo,
                range: 0.5...2.0,
                step: 0.01
            )
            Text("Sneller of langzamer, zonder dat de stem hoger of lager klinkt.")
                .font(.caption)
                .foregroundStyle(.secondary)
            sliderRow(
                label: "Pitch",
                valueText: "\(signed(model.pitchSemitones)) halve tonen",
                value: $model.pitchSemitones,
                range: -12...12,
                step: 0.5
            )
            Text("Hoger of lager, zonder dat het tempo verandert.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var equalizerCard: some View {
        card {
            sectionTitle("Equalizer", systemImage: "slider.horizontal.3")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(EQPresets.all, id: \.name) { preset in
                        presetButton(preset.name, gains: preset.gains)
                    }
                }
            }
            ForEach(0..<5, id: \.self) { index in
                sliderRow(
                    label: EQBands.labels[index],
                    valueText: "\(signed(model.eqGains[index])) dB",
                    value: Binding(
                        get: { model.eqGains[index] },
                        set: { model.eqGains[index] = $0 }
                    ),
                    range: -12...12,
                    step: 0.5
                )
            }
        }
    }

    private var volumeEffectsCard: some View {
        card {
            sectionTitle("Volume & Effecten", systemImage: "speaker.wave.2")
            sliderRow(
                label: "Volume",
                valueText: "\(Int((model.volume * 100).rounded()))%",
                value: $model.volume,
                range: 0...1.5,
                step: 0.01
            )
            sliderRow(
                label: "Fade-in",
                valueText: "\(decimal(model.fadeIn)) s",
                value: $model.fadeIn,
                range: 0...10,
                step: 0.5
            )
            sliderRow(
                label: "Fade-out",
                valueText: "\(decimal(model.fadeOut)) s",
                value: $model.fadeOut,
                range: 0...10,
                step: 0.5
            )
            Toggle("Normaliseren (luidste piek op 99%)", isOn: $model.normalize)
                .font(.subheadline)
            Toggle("Origineel horen (A/B-vergelijking)", isOn: $model.hearOriginal)
                .font(.subheadline)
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
                        HStack(spacing: 12) {
                            Button {
                                model.export(format: .wav)
                            } label: {
                                Label("Bewaar WAV", systemImage: "waveform")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isExporting)

                            Button {
                                model.export(format: .mp3)
                            } label: {
                                Label("Bewaar MP3", systemImage: "music.note")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isExporting)
                        }
                        if model.isExporting {
                            HStack(spacing: 10) {
                                ProgressView()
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
            .background(Color(.systemBackground))
            .navigationTitle("Bewaren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { showSaveSheet = false }
                }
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
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(.subheadline)
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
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
            model.applyPreset(gains)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func signed(_ value: Double) -> String {
        let text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return value > 0 ? "+\(text)" : text
    }

    private func decimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}
