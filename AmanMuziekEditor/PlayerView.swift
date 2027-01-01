import SwiftUI
import UIKit

/// Player: een mooie plek voor al je muziek. Voeg in één keer al je
/// muziek uit Bestanden toe (of geluid uit video's in Foto's) en
/// speel alles makkelijk af met volgende/vorige, vooruit/terug
/// schuiven, volume, shuffle en herhalen — ook via het
/// Bedieningspaneel en het vergrendelscherm.
struct PlayerView: View {
    @ObservedObject var model: AudioEditorModel
    /// Open een nummer in Bewerken (wisselt ook van tabblad).
    var onEdit: (LibraryItem) -> Void

    @State private var filter = "alles" // alles / origineel / bewerkt
    @State private var searchText = ""
    @State private var sortByName = false
    @State private var showMultiImporter = false
    @State private var showMultiPhotoPicker = false
    @State private var itemToRemove: LibraryItem?
    @State private var itemToDelete: LibraryItem?
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @AppStorage("trillingenAan") private var hapticsOn = true
    @AppStorage("loopMode") private var loopModeRaw = LoopMode.golven.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv

    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    private var visibleItems: [LibraryItem] {
        var items = model.playerItems
        switch filter {
        case "origineel": items = items.filter { $0.kind == .original }
        case "bewerkt": items = items.filter { $0.kind == .edited }
        default: break
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter {
                $0.title.lowercased().contains(query)
                    || $0.artist.lowercased().contains(query)
                    || $0.album.lowercased().contains(query)
            }
        }
        if sortByName {
            items.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        } else {
            items.sort { $0.createdAt > $1.createdAt }
        }
        return items
    }

    private var currentItem: LibraryItem? {
        guard let id = model.currentPlayerItemID else { return nil }
        return model.libraryItems.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 14) {
            addCard
            if currentItem != nil || model.playbackMode == .player {
                nowPlayingCard
            }
            listCard
            if let status = model.statusMessage, !model.isAddingToPlayer {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $showMultiImporter) {
            MultiDocumentMusicPicker { files in
                showMultiImporter = false
                if !files.isEmpty {
                    model.addFilesToPlayer(files)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showMultiPhotoPicker) {
            MultiPhotoVideoPicker { files in
                showMultiPhotoPicker = false
                if !files.isEmpty {
                    model.addFilesToPlayer(files)
                }
            }
            .ignoresSafeArea()
        }
        .confirmationDialog(
            "“\(itemToRemove?.title ?? "")” uit de Player verwijderen?",
            isPresented: Binding(
                get: { itemToRemove != nil },
                set: { if !$0 { itemToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Uit Player verwijderen", role: .destructive) {
                if let itemToRemove { model.removeFromPlayer(itemToRemove) }
                itemToRemove = nil
            }
            Button("Annuleer", role: .cancel) { itemToRemove = nil }
        } message: {
            Text("Alleen uit de Player-lijst. Het nummer blijft in de Bibliotheek staan.")
        }
        .confirmationDialog(
            "“\(itemToDelete?.title ?? "")” helemaal verwijderen?",
            isPresented: Binding(
                get: { itemToDelete != nil },
                set: { if !$0 { itemToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Verwijder helemaal", role: .destructive) {
                if let itemToDelete { model.deleteLibraryItem(itemToDelete) }
                itemToDelete = nil
            }
            Button("Annuleer", role: .cancel) { itemToDelete = nil }
        } message: {
            Text("Het bestand en de hoesfoto worden uit de app verwijderd, ook uit de Bibliotheek. Dit kan niet ongedaan worden gemaakt.")
        }
    }

    // MARK: - Muziek toevoegen

    private var addCard: some View {
        card {
            HStack {
                Label("Mijn muziek", systemImage: "music.note.list")
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                Text("\(model.playerItemCount) nummers · \(FileSizeFormat.text(bytes: model.playerStorageBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("Voeg in één keer al je muziek uit Bestanden toe. Tik daarna op een nummer om te spelen en gebruik volgende/vorige om door je muziek te gaan.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    showMultiImporter = true
                } label: {
                    Label("Bestanden", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
                Button {
                    showMultiPhotoPicker = true
                } label: {
                    Label("Foto's", systemImage: "photo.on.rectangle.angled")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
            }
            .disabled(model.isAddingToPlayer)
            if model.isAddingToPlayer {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(
                        value: Double(model.playerAddDone),
                        total: Double(max(model.playerAddTotal, 1))
                    )
                    .tint(accent)
                    Text("Toevoegen… \(model.playerAddDone) van \(model.playerAddTotal)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Nu speelt

    private var nowPlayingCard: some View {
        card {
            HStack {
                Label("Nu speelt", systemImage: "play.circle.fill")
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                AirPlayButton()
                    .frame(width: 36, height: 36)
                    .accessibilityLabel("AirPlay: kies waar de muziek speelt")
            }
            coverImage(for: currentItem, size: 190)
                .frame(maxWidth: .infinity)
                .shadow(color: accent.opacity(0.35), radius: 16, y: 8)
                .scaleEffect(model.isPlaying ? 1.0 : 0.97)
                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.isPlaying)
            Text(currentItem?.title ?? model.metaTitle)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            if let artist = currentItem?.artist, !artist.isEmpty {
                Text(artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            if let mode = LoopMode(rawValue: loopModeRaw), mode != .uit {
                LoopVisualizerView(
                    mode: mode,
                    isPlaying: model.isPlaying && model.playbackMode == .player
                )
                .frame(height: 104)
            }
            PlayerProgressView(model: model, clock: model.clock)
            HStack(spacing: 18) {
                Button {
                    model.shuffleOn.toggle()
                    haptic()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.title3)
                        .foregroundStyle(model.shuffleOn ? accent : Color.secondary)
                }
                .accessibilityLabel(model.shuffleOn ? "Shuffle uitzetten" : "Shuffle aanzetten")
                Button {
                    model.playerPrevious()
                    haptic()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title)
                }
                .accessibilityLabel("Vorige nummer")
                Button {
                    model.seek(to: max(0, model.currentTime - model.skipSeconds))
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "gobackward")
                            .font(.title3)
                        Text("\(Int(model.skipSeconds))s")
                            .font(.caption2.monospacedDigit())
                    }
                }
                .accessibilityLabel("\(Int(model.skipSeconds)) seconden terug")
                Button {
                    model.playerTogglePlayPause()
                    haptic()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                        .shadow(color: accent.opacity(0.4), radius: 10, y: 5)
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel(model.isPlaying ? "Pauzeren" : "Afspelen")
                Button {
                    model.seek(to: min(model.duration, model.currentTime + model.skipSeconds))
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "goforward")
                            .font(.title3)
                        Text("\(Int(model.skipSeconds))s")
                            .font(.caption2.monospacedDigit())
                    }
                }
                .accessibilityLabel("\(Int(model.skipSeconds)) seconden vooruit")
                Button {
                    model.playerNext()
                    haptic()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title)
                }
                .accessibilityLabel("Volgende nummer")
                Button {
                    switch model.repeatMode {
                    case .off: model.repeatMode = .all
                    case .all: model.repeatMode = .one
                    case .one: model.repeatMode = .off
                    }
                    haptic()
                } label: {
                    Image(systemName: model.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.title3)
                        .foregroundStyle(model.repeatMode == .off ? Color.secondary : accent)
                }
                .accessibilityLabel(
                    model.repeatMode == .off ? "Herhalen aanzetten"
                        : model.repeatMode == .all ? "Eén nummer herhalen"
                        : "Herhalen uitzetten"
                )
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                Slider(value: $model.playerVolume, in: 0...1)
                    .tint(accent)
                    .accessibilityLabel("Volume")
                    .accessibilityValue("\(Int(model.playerVolume * 100)) procent")
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(.secondary)
                Text("\(Int(model.playerVolume * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
        }
    }

    // MARK: - Afspeellijst

    private var listCard: some View {
        card {
            HStack {
                Label("Afspeellijst", systemImage: "list.bullet")
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                Menu {
                    Button {
                        sortByName = false
                    } label: {
                        Label("Nieuwste eerst", systemImage: sortByName ? "" : "checkmark")
                    }
                    Button {
                        sortByName = true
                    } label: {
                        Label("Op naam (A–Z)", systemImage: sortByName ? "checkmark" : "")
                    }
                } label: {
                    Label(sortByName ? "Naam" : "Datum", systemImage: "arrow.up.arrow.down")
                        .font(.subheadline)
                }
            }
            GlassSegmented(
                options: [("alles", "Alles"), ("origineel", "Origineel"), ("bewerkt", "Bewerkt")],
                selection: $filter
            )
            TextField("Zoek op titel, artiest of album", text: $searchText)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 12) {
                Button {
                    model.playAllInPlayer(visibleItems)
                    haptic()
                } label: {
                    Label("Alles spelen", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
                .disabled(visibleItems.isEmpty)
                Button {
                    model.shuffleOn = true
                    model.playAllInPlayer(visibleItems)
                    haptic()
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftBorderedStyle())
                .disabled(visibleItems.isEmpty)
            }
            if visibleItems.isEmpty {
                Text(searchText.isEmpty
                     ? "Nog geen muziek in de Player. Tik hierboven op Bestanden en kies in één keer al je muziek."
                     : "Niets gevonden voor “\(searchText)”.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(visibleItems) { item in
                        row(for: item)
                    }
                }
            }
        }
    }

    private func row(for item: LibraryItem) -> some View {
        let isCurrent = item.id == model.currentPlayerItemID
        return HStack(spacing: 12) {
            coverImage(for: item, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCurrent ? accent : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !item.artist.isEmpty {
                    Text(item.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    if item.kind == .edited {
                        Text("Bewerkt")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(accent)
                    }
                    Text("\(timeString(item.duration)) · \(FileSizeFormat.text(bytes: LibraryStore.fileSize(for: item)))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isCurrent {
                PlayingBarsView(isPlaying: model.isPlaying, color: accent)
            }
            Menu {
                Button {
                    model.playInPlayer(item, queue: visibleItems)
                } label: {
                    Label("Afspelen", systemImage: "play.fill")
                }
                Button {
                    onEdit(item)
                } label: {
                    Label("Bewerken", systemImage: "slider.horizontal.3")
                }
                if let url = LibraryStore.fileURL(for: item) {
                    ShareLink(item: url) {
                        Label("Deel / bewaar", systemImage: "square.and.arrow.up")
                    }
                }
                Button(role: .destructive) {
                    itemToRemove = item
                } label: {
                    Label("Uit Player verwijderen", systemImage: "minus.circle")
                }
                Button(role: .destructive) {
                    itemToDelete = item
                } label: {
                    Label("Helemaal verwijderen", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isCurrent
                      ? accent.opacity(colorScheme == .dark ? 0.18 : 0.12)
                      : Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                .overlay {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(
                        isCurrent
                            ? accent.opacity(0.65)
                            : Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.10),
                        lineWidth: isCurrent ? 1.5 : 1
                    )
                }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.playInPlayer(item, queue: visibleItems)
            haptic()
        }
    }

    // MARK: - Bouwstenen

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if liquidGlassOn {
                RoundedRectangle(cornerRadius: 20)
                    .fill(colorScheme == .dark
                          ? Color.white.opacity(0.07)
                          : Color.white.opacity(0.78))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20).strokeBorder(
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.55),
                                    accent.opacity(0.15)
                                ],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                    }
            } else {
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color(.systemBackground))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20).strokeBorder(
                            accent.opacity(0.35),
                            lineWidth: 1
                        )
                    }
            }
        }
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.55 : 0.14),
            radius: 11, y: 6
        )
    }

    /// Hoesminiaturen worden één keer gedecodeerd en onthouden.
    private static let thumbCache = NSCache<NSString, UIImage>()

    private func cachedThumb(for item: LibraryItem) -> UIImage? {
        let key = item.id.uuidString as NSString
        if let cached = Self.thumbCache.object(forKey: key) { return cached }
        guard let coverURL = LibraryStore.coverURL(for: item),
              let data = try? Data(contentsOf: coverURL),
              let full = UIImage(data: data),
              let image = full.preparingThumbnail(of: CGSize(width: 240, height: 240))
        else { return nil }
        Self.thumbCache.setObject(image, forKey: key)
        return image
    }

    @ViewBuilder
    private func coverImage(for item: LibraryItem?, size: CGFloat) -> some View {
        if let item, let image = cachedThumb(for: item) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 16 : 8))
        } else {
            RoundedRectangle(cornerRadius: size > 100 ? 16 : 8)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.85),
                            themeEnv.secondary(dark: colorScheme == .dark).opacity(0.85)
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "music.note")
                        .font(size > 100 ? .largeTitle : .title3)
                        .foregroundStyle(.white)
                }
        }
    }

    private func haptic() {
        if hapticsOn {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

/// Kleine dansende balkjes bij het nummer dat nu speelt. Goedkoop:
/// alleen dit icoontje animeert, en alleen tijdens het spelen.
struct PlayingBarsView: View {
    let isPlaying: Bool
    let color: Color
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false

    var body: some View {
        if isPlaying, !reduceAnimations {
            TimelineView(.animation(minimumInterval: 0.12)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(alignment: .bottom, spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(color)
                            .frame(
                                width: 3.5,
                                height: 6 + 9 * abs(sin(t * 5 + Double(index) * 1.1))
                            )
                    }
                }
                .frame(height: 16)
            }
            .accessibilityLabel("Speelt nu")
        } else {
            Image(systemName: "speaker.wave.2.fill")
                .foregroundStyle(color)
                .accessibilityLabel("Huidige nummer")
        }
    }
}
