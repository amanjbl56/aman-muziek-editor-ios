import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = AudioEditorModel()
    @State private var showImporter = false
    @State private var scrubbing = false
    @State private var scrubTime: Double = 0

    private var audioTypes: [UTType] {
        var types: [UTType] = [.audio]
        for ext in ["mp3", "wav", "m4a", "aac", "flac", "aiff"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    if model.hasFile {
                        playerCard
                        tempoPitchCard
                        equalizerCard
                        volumeCard
                        exportCard
                    } else {
                        emptyCard
                    }
                    Text("Aman Muziek Editor · versie 1.0")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding()
            }
            .background(Color(.systemBackground))
            .navigationTitle("Muziek Editor")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: audioTypes,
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
            .alert("Er ging iets mis", isPresented: errorBinding) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }

    // MARK: - Kaarten

    private var headerCard: some View {
        card {
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        LinearGradient(
                            colors: [.purple, .blue],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aman Muziek Editor")
                        .font(.headline)
                    Text(model.hasFile ? model.fileName : "Bewerk je eigen muziek")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            Button {
                showImporter = true
            } label: {
                Label(model.hasFile ? "Ander nummer kiezen" : "Muziek kiezen uit Bestanden",
                      systemImage: "folder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if let status = model.statusMessage {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyCard: some View {
        card {
            VStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Kies een MP3-, WAV-, M4A- of FLAC-bestand uit Bestanden om te beginnen. Daarna kun je tempo, pitch en equalizer aanpassen en het resultaat als WAV of MP3 bewaren.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private var playerCard: some View {
        card {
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
            sectionTitle("Tempo & pitch", systemImage: "gauge.with.dots.needle.50percent")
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
                    presetButton("Normaal", gains: [0, 0, 0, 0, 0])
                    presetButton("Bas+", gains: [7, 5, 1, 0, 0])
                    presetButton("Helder", gains: [0, 0, 1, 4, 6])
                    presetButton("Stem", gains: [-2, 0, 5, 4, 1])
                    presetButton("Dans", gains: [6, 3, 0, 3, 5])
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

    private var volumeCard: some View {
        card {
            sectionTitle("Volume", systemImage: "speaker.wave.2")
            sliderRow(
                label: "Volume",
                valueText: "\(Int((model.volume * 100).rounded()))%",
                value: $model.volume,
                range: 0...1.5,
                step: 0.01
            )
            Button(role: .destructive) {
                model.resetAll()
            } label: {
                Label("Alles resetten", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private var exportCard: some View {
        card {
            sectionTitle("Exporteren", systemImage: "square.and.arrow.down")
            Toggle("Normaliseren (luidste piek op 99%)", isOn: $model.normalize)
                .font(.subheadline)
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
            HStack(spacing: 12) {
                Button {
                    model.export(format: .wav)
                } label: {
                    Label("Exporteer WAV", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isExporting)

                Button {
                    model.export(format: .mp3)
                } label: {
                    Label("Exporteer MP3", systemImage: "music.note")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isExporting)
            }
            if model.isExporting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Bezig met exporteren…")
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
                Text("Het bestand staat ook in Bestanden → Op mijn iPhone → Aman Muziek Editor → Export.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}
