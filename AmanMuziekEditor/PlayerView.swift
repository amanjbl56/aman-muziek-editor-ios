import SwiftUI
import UIKit

/// Player: alleen je eigen muziek, helemaal los van de rest.
/// Importeer met het plus-icoon rechtsboven muziek uit Bestanden
/// of geluid uit video's in Foto's, tik op een nummer om te
/// spelen, en gebruik volgende/vorige, vooruit/terug schuiven en
/// volume — ook via het Bedieningspaneel en het
/// vergrendelscherm. Muziek uit de Bibliotheek of Bewerken komt
/// hier nooit vanzelf bij; alleen via het menu van een nummer kun
/// je het bewerken of naar de Bibliotheek verplaatsen.
/// De muziek-loop hoort alleen bij de Player: staat hij aan in
/// Instellingen, dan beweegt hij op de plek van de grote
/// hoesfoto van het spelende nummer; uit = gewoon de hoes.
struct PlayerView: View {
    @ObservedObject var model: AudioEditorModel
    /// Open een nummer in Bewerken (wisselt ook van tabblad).
    var onEdit: (LibraryItem) -> Void

    @State private var searchText = ""
    @State private var showImporter = false
    @State private var showPhotoPicker = false
    @State private var itemToRemove: LibraryItem?
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @AppStorage("trillingenAan") private var hapticsOn = true
    @AppStorage("loopMode") private var loopModeRaw = LoopMode.golven.rawValue
    /// Loop in plaats van de hoesfoto: aan/uit kies je in
    /// Instellingen (de schakelaar zelf staat daar).
    @AppStorage("muziekLoopAan") private var muziekLoopAan = true
    /// Alleen animeren als dit scherm echt in beeld is.
    @State private var isOnScreen = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTheme) private var themeEnv

    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    /// Alleen de eigen Player-lijst, nieuwste eerst, eventueel
    /// gefilterd door de zoekbalk. Geen segmenten of sortering.
    private var visibleItems: [LibraryItem] {
        var items = model.playerItems
            .sorted { $0.createdAt > $1.createdAt }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter {
                $0.title.lowercased().contains(query)
                    || $0.artist.lowercased().contains(query)
                    || $0.album.lowercased().contains(query)
            }
        }
        return items
    }

    private var currentItem: LibraryItem? {
        guard let id = model.currentPlayerItemID else { return nil }
        return model.libraryItems.first { $0.id == id }
    }

    private var loopMode: LoopMode {
        LoopMode(rawValue: loopModeRaw) ?? .golven
    }

    /// Loop op de hoesplek alleen als hij in Instellingen aan
    /// staat én er een echte mode gekozen is; anders de hoes.
    private var showLoopArtwork: Bool {
        muziekLoopAan && loopMode != .uit
    }

    /// De loop beweegt alleen bij echt afspelen in de Player,
    /// met dit scherm zichtbaar en de app actief. Pauze, een
    /// ander tabblad of de achtergrond = rustig stilstaand.
    private var loopIsMoving: Bool {
        model.isPlaying
            && model.playbackMode == .player
            && currentItem != nil
            && isOnScreen
            && scenePhase == .active
    }

    var body: some View {
        VStack(spacing: 14) {
            if currentItem != nil || model.playbackMode == .player {
                nowPlayingCard
            }
            listCard
            if let status = model.statusMessage, !model.isAddingToPlayer {
                Label(status, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Importeren uit Bestanden", systemImage: "folder")
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Importeren uit Foto's", systemImage: "photo.on.rectangle")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Muziek importeren")
                .disabled(model.isAddingToPlayer)
            }
        }
        .sheet(isPresented: $showImporter) {
            MultiDocumentMusicPicker { files in
                showImporter = false
                if !files.isEmpty {
                    model.addFilesToPlayer(files)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPhotoPicker) {
            MultiPhotoVideoPicker { files in
                showPhotoPicker = false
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
            if let itemToRemove, model.isPlayerOnly(itemToRemove) {
                Text("Dit nummer staat alleen in de Player. Het wordt ook uit de app verwijderd. Dit kan niet ongedaan worden gemaakt.")
            } else {
                Text("Alleen uit de Player-lijst. Het nummer blijft in de Bibliotheek staan.")
            }
        }
    }

    // MARK: - Nu speelt

    private var nowPlayingCard: some View {
        card {
            HStack(spacing: 10) {
                Label("Nu speelt", systemImage: "play.circle.fill")
                    .font(.headline)
                    .foregroundStyle(accent)
                if currentItem != nil {
                    Text(model.isPlaying ? "Speelt" : "Gepauzeerd")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(model.isPlaying ? accent : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            Capsule().fill(
                                (model.isPlaying ? accent : Color.secondary)
                                    .opacity(colorScheme == .dark ? 0.20 : 0.12)
                            )
                        }
                }
                Spacer()
                AirPlayButton()
                    .frame(width: 36, height: 36)
                    .background {
                        Circle().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                    }
                    .accessibilityLabel("AirPlay: kies waar de muziek speelt")
            }
            artworkView
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
            VStack(spacing: 3) {
                Text(displayTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let subtitle = displaySubtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            PlayerProgressView(model: model, clock: model.clock)
                .opacity(currentItem == nil ? 0.45 : 1)
            transportControls
            volumeRow
        }
    }

    private var displayTitle: String {
        if let title = currentItem?.title, !title.isEmpty { return title }
        return model.metaTitle.isEmpty ? "Geen nummer gekozen" : model.metaTitle
    }

    /// "Artiest • Album", alleen de delen die er echt zijn.
    private var displaySubtitle: String? {
        guard let item = currentItem else {
            return "Kies hieronder een nummer om te spelen"
        }
        let parts = [item.artist, item.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    /// De grote visual van het spelende nummer, altijd even
    /// groot zodat er niets verspringt: de muziek-loop als die
    /// in Instellingen aanstaat, anders de hoesfoto. Zonder
    /// nummer een rustige stilstaande loop of hoes-placeholder.
    /// Pauze = zacht bevroren en iets teruggezakt, net als de
    /// hoes vroeger deed.
    @ViewBuilder
    private var artworkView: some View {
        let size: CGFloat = 190
        Group {
            if showLoopArtwork {
                LoopVisualizerView(mode: loopMode, isPlaying: loopIsMoving)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .opacity(loopIsMoving ? 1 : 0.82)
                    .saturation(loopIsMoving ? 1 : 0.72)
                    .accessibilityLabel("Muziek-loop \(loopMode.name)")
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                coverImage(for: currentItem, size: size)
                    .accessibilityLabel(
                        currentItem == nil ? "Geen hoes" : "Hoes van \(displayTitle)"
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.28 : 0.55),
                            accent.opacity(0.35)
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .frame(width: size, height: size)
                .allowsHitTesting(false)
        }
        .shadow(color: accent.opacity(0.35), radius: 16, y: 8)
        .scaleEffect(loopIsMoving || (model.isPlaying && !showLoopArtwork) ? 1.0 : 0.97)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: loopIsMoving)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.isPlaying)
        .animation(.easeInOut(duration: 0.35), value: showLoopArtwork)
        .animation(.easeInOut(duration: 0.35), value: loopModeRaw)
    }

    private var transportControls: some View {
        HStack(spacing: 8) {
            toggleButton(
                systemName: "shuffle",
                isOn: model.shuffleOn,
                label: model.shuffleOn ? "Shuffle uitzetten" : "Shuffle aanzetten"
            ) {
                model.shuffleOn.toggle()
            }
            Spacer(minLength: 0)
            Button {
                model.playerPrevious()
                haptic()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SoftPressStyle())
            .accessibilityLabel("Vorige nummer")
            Button {
                model.playerTogglePlayPause()
                haptic()
            } label: {
                Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 68))
                    .foregroundStyle(accent)
                    .contentTransition(.symbolEffect(.replace))
                    .shadow(color: accent.opacity(0.4), radius: 10, y: 5)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel(model.isPlaying ? "Pauzeren" : "Afspelen")
            Button {
                model.playerNext()
                haptic()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SoftPressStyle())
            .accessibilityLabel("Volgende nummer")
            Spacer(minLength: 0)
            toggleButton(
                systemName: model.repeatMode == .one ? "repeat.1" : "repeat",
                isOn: model.repeatMode != .off,
                label: model.repeatMode == .off ? "Herhalen aanzetten"
                    : model.repeatMode == .all ? "Eén nummer herhalen"
                    : "Herhalen uitzetten"
            ) {
                switch model.repeatMode {
                case .off: model.repeatMode = .all
                case .all: model.repeatMode = .one
                case .one: model.repeatMode = .off
                }
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(currentItem == nil)
        .opacity(currentItem == nil ? 0.45 : 1)
    }

    /// Shuffle/herhalen: vaste maat, actief = accentkleur met
    /// zachte pil erachter en een stipje eronder, zodat de
    /// stand in één oogopslag klopt en niets verspringt.
    private func toggleButton(
        systemName: String,
        isOn: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            haptic()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: systemName)
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 30)
                    .background {
                        Capsule().fill(isOn
                            ? accent.opacity(colorScheme == .dark ? 0.24 : 0.14)
                            : Color.clear)
                    }
                Circle()
                    .fill(isOn ? accent : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .foregroundStyle(isOn ? accent : Color.secondary)
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "Aan" : "Uit")
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Slider(value: $model.playerVolume, in: 0...1)
                .tint(accent)
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int(model.playerVolume * 100)) procent")
            Image(systemName: "speaker.wave.3.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text("\(Int(model.playerVolume * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }

    // MARK: - Mijn muziek

    private var listCard: some View {
        card {
            HStack(spacing: 10) {
                Label("Mijn muziek", systemImage: "music.note.list")
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                if !model.playerItems.isEmpty {
                    Text(model.playerItemCount == 1
                         ? "1 nummer"
                         : "\(model.playerItemCount) nummers")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        }
                }
            }
            if model.isAddingToPlayer {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(
                        value: Double(model.playerAddDone),
                        total: Double(max(model.playerAddTotal, 1))
                    )
                    .tint(accent)
                    Text("Importeren… \(model.playerAddDone) van \(model.playerAddTotal)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if model.playerItems.isEmpty {
                if !model.isAddingToPlayer {
                    emptyState
                }
            } else {
                searchField
                if visibleItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("Niets gevonden voor “\(searchText)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Zoekopdracht wissen") {
                            searchText = ""
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .buttonStyle(SoftPressStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleItems) { item in
                            row(for: item)
                        }
                    }
                }
            }
        }
    }

    /// Nette lege staat met dezelfde importkeuze als het
    /// plus-icoon rechtsboven (geen extra optie, alleen een
    /// duidelijke eerste stap).
    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.title)
                .foregroundStyle(accent)
                .frame(width: 64, height: 64)
                .background {
                    Circle().fill(accent.opacity(colorScheme == .dark ? 0.20 : 0.12))
                }
            Text("Nog geen muziek in de Player")
                .font(.subheadline.weight(.semibold))
            Text("Importeer muziek uit Bestanden of geluid uit video's in Foto's en speel het hier af.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Menu {
                Button {
                    showImporter = true
                } label: {
                    Label("Importeren uit Bestanden", systemImage: "folder")
                }
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Importeren uit Foto's", systemImage: "photo.on.rectangle")
                }
            } label: {
                Label("Muziek importeren", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(themeEnv.onAccent(dark: colorScheme == .dark))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background {
                        Capsule().fill(
                            LinearGradient(
                                colors: [accent, themeEnv.secondary(dark: colorScheme == .dark)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                    }
                    .shadow(color: accent.opacity(0.35), radius: 8, y: 4)
            }
            .accessibilityLabel("Muziek importeren")
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
    }

    /// Zoekbalk in dezelfde rustige stijl als de rijen:
    /// capsule, zoekicoon en een wis-knop zodra er tekst staat.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("Zoek op titel, artiest of album", text: $searchText)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(SoftPressStyle())
                .accessibilityLabel("Zoekopdracht wissen")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                .overlay {
                    Capsule().strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08),
                        lineWidth: 1
                    )
                }
        }
    }

    private func row(for item: LibraryItem) -> some View {
        let isCurrent = item.id == model.currentPlayerItemID
        // "Artiest • 3:24" op één rustige regel.
        let subtitle = item.artist.isEmpty
            ? timeString(item.duration)
            : "\(item.artist) • \(timeString(item.duration))"
        return HStack(spacing: 12) {
            coverImage(for: item, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCurrent ? accent : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            // Vaste breedte: de rij verspringt niet als het
            // speelt-icoontje verschijnt of verdwijnt.
            Group {
                if isCurrent {
                    PlayingBarsView(isPlaying: model.isPlaying && isOnScreen && scenePhase == .active, color: accent)
                } else {
                    Color.clear
                }
            }
            .frame(width: 22, height: 18)
            Menu {
                Button {
                    onEdit(item)
                } label: {
                    Label("Bewerken", systemImage: "slider.horizontal.3")
                }
                Button {
                    model.movePlayerItemToLibrary(item)
                } label: {
                    Label("Verplaatsen naar Bibliotheek", systemImage: "folder")
                }
                Button(role: .destructive) {
                    itemToRemove = item
                } label: {
                    Label("Verwijderen uit Player", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Meer opties voor \(item.title)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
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
                .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 16 : 10))
        } else {
            RoundedRectangle(cornerRadius: size > 100 ? 16 : 10)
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
