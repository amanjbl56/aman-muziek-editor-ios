import AVKit
import SwiftUI
import UIKit

/// Netjes gesorteerde indeling met vier tabbladen:
/// - Bewerken: rustig beginscherm met keuzeknoppen, speler en
///   gegroepeerde bewerksecties; bewaren via één knop + scherm.
/// - Bibliotheek: de mappen Origineel en Bewerkt.
/// - Player: al je muziek afspelen met volgende/vorige.
/// - Instellingen: thema's, weergave en alle voorkeuren.
/// De volgorde van de onderbalk kan Amaŋ zelf slepen in
/// Instellingen → Onderbalk; standaard is de volgorde hierboven.
struct ContentView: View {
    @StateObject private var model = AudioEditorModel()
    @State private var selectedTab = "bewerken"
    /// Volgorde van de onderbalk, door Amaŋ zelf te slepen in
    /// Instellingen. Standaard: Bewerken · Bibliotheek · Player ·
    /// Instellingen.
    @AppStorage("onderbalkVolgorde") private var tabOrderRaw = "bewerken,bibliotheek,player,instellingen"
    /// Gekozen kleurthema (Instellingen → Weergave).
    @AppStorage("thema") private var themeID = AppThemes.defaultID
    /// Kleursterkte: zacht / normaal / fel.
    @AppStorage("kleurSterkte") private var colorIntensityRaw = "normaal"
    @AppStorage("golfvormTonen") private var showWaveform = true

    static let tabInfo: [(id: String, title: String, icon: String)] = [
        ("bewerken", "Bewerken", "slider.horizontal.3"),
        ("bibliotheek", "Bibliotheek", "folder.fill"),
        ("player", "Player", "play.circle.fill"),
        ("instellingen", "Instellingen", "gearshape.fill")
    ]
    static let defaultTabOrder = "bewerken,bibliotheek,player,instellingen"

    private var tabOrder: [String] {
        let saved = tabOrderRaw.split(separator: ",").map(String.init)
        let valid = saved.filter { id in Self.tabInfo.contains { $0.id == id } }
        let missing = Self.tabInfo.map { $0.id }.filter { !valid.contains($0) }
        return valid + missing
    }

    private var themeEnv: ThemeEnvironment {
        ThemeEnvironment(
            theme: AppThemes.theme(id: themeID),
            intensity: colorIntensityRaw == "zacht" ? 0.6
                : colorIntensityRaw == "fel" ? 1.4 : 1.0
        )
    }
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }
    @State private var showImporter = false
    @State private var showPhotoPicker = false
    @State private var showCoverPicker = false
    @State private var showSaveSheet = false
    @Environment(\.colorScheme) private var colorScheme
    /// Gecachte hoesafbeelding: één keer decoderen in plaats van bij
    /// elke schermverversing opnieuw (dat kostte frames).
    @State private var cachedCoverImage: UIImage?
    @State private var storageOriginal: Int64 = 0
    @State private var storageEdited: Int64 = 0
    // Ingeklapte staat van de secties wordt onthouden.
    @AppStorage("sectieTempoOpen") private var tempoOpen = true
    @AppStorage("sectieEQOpen") private var eqOpen = true
    @AppStorage("sectieVolumeOpen") private var volumeOpen = true
    /// Knippen staat standaard ingeklapt: hij gebruikt het niet vaak.
    @AppStorage("sectieKnippenOpen") private var trimOpen = false
    @AppStorage("sectieSlowedOpen") private var slowedOpen = true
    @AppStorage("sectiePresetsOpen") private var presetsOpen = false
    @State private var showSavePreset = false
    @State private var presetNameText = ""
    @State private var presetToRename: AudioEditorModel.UserPreset?
    @State private var presetRenameText = ""
    @State private var presetToDelete: AudioEditorModel.UserPreset?
    /// Muziek-loop alleen in de Player (in plaats van de
    /// hoesfoto), zelf aan/uit te zetten in Instellingen.
    /// In Bewerken staat altijd gewoon de hoesfoto.
    @AppStorage("muziekLoopAan") private var muziekLoopAan = true
    /// Gekozen muziek-loop mode voor de Player.
    @AppStorage("loopMode") private var loopModeRaw = LoopMode.golven.rawValue
    private var loopMode: LoopMode { LoopMode(rawValue: loopModeRaw) ?? .golven }
    /// Weergave: automatisch (volgt iOS), dag of nacht.
    @AppStorage("weergaveModus") private var appearanceMode = "automatisch"
    @AppStorage("trillingenAan") private var hapticsOn = true
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @AppStorage("hoesGloedAan") private var coverGlowOn = true
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false
    @AppStorage("standaardFormaat") private var defaultFormat = "mp3"
    @State private var showResetSettingsConfirm = false

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(tabOrder, id: \.self) { tabID in
                tabContent(tabID)
                    .tabItem {
                        let info = Self.tabInfo.first { $0.id == tabID }
                        Label(info?.title ?? tabID, systemImage: info?.icon ?? "circle")
                    }
                    .tag(tabID)
            }
        }
        .buttonStyle(SoftPressStyle())
        .preferredColorScheme(
            appearanceMode == "dag" ? .light
                : appearanceMode == "nacht" ? .dark
                : nil
        )
        .environment(\.appTheme, themeEnv)
        .tint(accent)
        .toolbarBackground(
            colorScheme == .dark
                ? themeEnv.theme.backgroundBottomDark.opacity(0.92)
                : themeEnv.theme.backgroundTopLight.opacity(0.92),
            for: .tabBar
        )
        .onAppear { refreshCoverCache() }
        .onChange(of: model.coverJPEGData) { _, _ in refreshCoverCache() }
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
                LazyVStack(spacing: 14) {
                    if model.isImporting {
                        card {
                            HStack(spacing: 10) {
                                ProgressRing()
                                Text("Muziek laden…")
                                    .font(.subheadline)
                            }
                        }
                    }
                    if let copied = model.copiedSettings {
                        pasteBar(copied)
                    }
                    chooseCard
                    if !model.hasFile && !model.isImporting {
                        emptyEditStateCard
                    }
                    if model.hasFile {
                        playerCard
                        tempoPitchCard
                        slowedReverbCard
                        equalizerCard
                        volumeEffectsCard
                        trimCard
                        presetsCard
                        saveButton
                    }
                    if let status = model.statusMessage, !model.isImporting {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(accent)
                            Text(status)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            accent.opacity(colorScheme == .dark ? 0.16 : 0.10),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    Text("Aman Muziek Editor · versie \(appVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
            .background { appBackground }
            .navigationTitle("Aman Muziek Editor")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func tabContent(_ tabID: String) -> some View {
        switch tabID {
        case "bibliotheek": libraryTab
        case "player": playerTab
        case "instellingen": settingsTab
        default: editTab
        }
    }

    private var libraryTab: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    LibraryCard(model: model, mode: .library) { item in
                        model.playInPlayer(item, queue: model.playerItems)
                        selectedTab = "player"
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
            .background { appBackground }
            .navigationTitle("Bibliotheek")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var playerTab: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    PlayerView(model: model) { item in
                        model.editLibraryItem(item)
                        selectedTab = "bewerken"
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
            .background { appBackground }
            .navigationTitle("Player")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Achtergrond (vast, themakleuren, geen animatie)

    /// Statische achtergrond in de kleuren van het gekozen thema,
    /// zonder bewegende of geblurde vormen. Niets beweegt hier, dus
    /// het scherm blijft vast op zijn plek en kost geen frames.
    private var appBackground: some View {
        ZStack {
            if liquidGlassOn {
                LinearGradient(
                    colors: themeEnv.theme.backgroundColors(dark: colorScheme == .dark),
                    startPoint: .top, endPoint: .bottom
                )
                if coverGlowOn {
                    // Zachte, vaste gloed in de accentkleur bovenaan.
                    RadialGradient(
                        colors: [
                            accent.opacity(
                                (colorScheme == .dark ? 0.22 : 0.16) * themeEnv.intensity
                            ),
                            Color.clear
                        ],
                        center: .top, startRadius: 30, endRadius: 420
                    )
                }
            } else {
                Color(.secondarySystemBackground)
            }
        }
        .ignoresSafeArea()
    }

    private func refreshCoverCache() {
        cachedCoverImage = model.coverJPEGData.flatMap { UIImage(data: $0) }
    }

    private func refreshStorage() {
        // Tellen gebeurt op de achtergrond; de UI blijft direct
        // reageren bij het openen/wisselen van Instellingen.
        let items = model.libraryItems
        Task.detached(priority: .utility) {
            let original = items.filter { $0.kind == .original }
                .reduce(Int64(0)) { $0 + LibraryStore.fileSize(for: $1) }
            let edited = items.filter { $0.kind == .edited }
                .reduce(Int64(0)) { $0 + LibraryStore.fileSize(for: $1) }
            await MainActor.run {
                storageOriginal = original
                storageEdited = edited
            }
        }
    }

    // MARK: - Tabblad Instellingen
    //
    // Rustige iOS-stijl: gegroepeerde lijst met kleine
    // hoofdletter-sectiekoppen, kaarten met grote afgeronde
    // hoeken, gekleurde icoon-tegels en grijze waarden met
    // chevron. Alles wat vroeger uitgeklapt in één kader stond,
    // zit nu in subpagina's (push via NavigationStack, dus met
    // soepele animatie en swipe-terug); alleen liquid glass
    // staat ook direct als schakelaar in de hoofdlijst.
    // Waarden in de hoofdlijst lezen dezelfde @AppStorage- en
    // model-properties als de subpagina's, dus ze werken meteen
    // bij na een wijziging.

    private enum SettingsPage: Hashable {
        case weergave
        case muziekLoop
        case onderbalk
        case bewaren
        case afspelen
        case opslag
        case info
    }

    private var appearanceLabel: String {
        appearanceMode == "dag" ? "Dag"
            : appearanceMode == "nacht" ? "Nacht"
            : "Automatisch"
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        if let version, !version.isEmpty, !version.contains("$(") {
            return version
        }
        return "6.0"
    }

    private var tabOrderValue: String {
        tabOrder
            .map { id in Self.tabInfo.first { $0.id == id }?.title ?? id }
            .joined(separator: " · ")
    }

    private var settingsTab: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    settingsGroup("WEERGAVE") {
                        settingsNavRow(
                            page: .weergave,
                            icon: "circle.lefthalf.filled",
                            color: .purple,
                            title: "Weergave",
                            value: "\(AppThemes.theme(id: themeID).name) · \(appearanceLabel)"
                        )
                        settingsDivider
                        settingsToggleRow(
                            icon: "drop.fill",
                            color: .cyan,
                            title: "Liquid glass",
                            isOn: $liquidGlassOn
                        )
                    }

                    settingsGroup("AFSPELEN") {
                        settingsNavRow(
                            page: .muziekLoop,
                            icon: "waveform.path",
                            color: .pink,
                            title: "Muziek-loop",
                            value: muziekLoopAan ? loopMode.name : "Uit"
                        )
                        settingsDivider
                        settingsNavRow(
                            page: .afspelen,
                            icon: "play.fill",
                            color: .green,
                            title: "Afspelen",
                            value: "\(Int(model.skipSeconds)) s stap"
                        )
                    }

                    settingsGroup("BEWAREN") {
                        settingsNavRow(
                            page: .bewaren,
                            icon: "square.and.arrow.down.fill",
                            color: .blue,
                            title: "Bewaren",
                            value: defaultFormat == "wav"
                                ? "WAV"
                                : "MP3 · \(model.mp3Bitrate) kbps"
                        )
                    }

                    settingsGroup("ALGEMEEN") {
                        settingsNavRow(
                            page: .onderbalk,
                            icon: "rectangle.bottomthird.inset.filled",
                            color: .teal,
                            title: "Volgorde onderbalk",
                            value: tabOrderValue
                        )
                    }

                    settingsGroup("OPSLAG") {
                        settingsNavRow(
                            page: .opslag,
                            icon: "internaldrive.fill",
                            color: .orange,
                            title: "Opslag",
                            value: FileSizeFormat.text(
                                bytes: storageOriginal + storageEdited
                            )
                        )
                    }

                    settingsGroup("INFO") {
                        settingsNavRow(
                            page: .info,
                            icon: "info.circle.fill",
                            color: .indigo,
                            title: "Info",
                            value: appVersion
                        )
                        settingsDivider
                        settingsActionRow(
                            icon: "arrow.counterclockwise",
                            color: .red,
                            title: "Alle instellingen terugzetten",
                            destructive: true
                        ) {
                            showResetSettingsConfirm = true
                        }
                    }

                    Text("@Aman 👑")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
            .background { appBackground }
            .navigationTitle("Instellingen")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsPage.self) { page in
                settingsDestination(page)
            }
            .onAppear { refreshStorage() }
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
                    themeID = AppThemes.defaultID
                    colorIntensityRaw = "normaal"
                    tabOrderRaw = Self.defaultTabOrder
                    showWaveform = true
                    hapticsOn = true
                    liquidGlassOn = true
                    coverGlowOn = true
                    reduceAnimations = false
                    defaultFormat = "mp3"
                    tempoOpen = true
                    eqOpen = true
                    volumeOpen = true
                    trimOpen = false
                    slowedOpen = true
                    presetsOpen = false
                    muziekLoopAan = true
                    loopModeRaw = LoopMode.golven.rawValue
                }
                Button("Annuleren", role: .cancel) {}
            } message: {
                Text("Je muziek in Origineel en Bewerkt blijft gewoon staan.")
            }
        }
    }

    @ViewBuilder
    private func settingsDestination(_ page: SettingsPage) -> some View {
        switch page {
        case .weergave: weergaveSettingsPage
        case .muziekLoop: muziekLoopSettingsPage
        case .onderbalk: onderbalkSettingsPage
        case .bewaren: bewarenSettingsPage
        case .afspelen: afspelenSettingsPage
        case .opslag: opslagSettingsPage
        case .info: infoSettingsPage
        }
    }

    // MARK: Instellingen-subpagina's

    private var weergaveSettingsPage: some View {
        SettingsSubpage(title: "Weergave") {
            settingsScroll {
                settingsGroup("MODUS", padded: true) {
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
                }

                settingsGroup("THEMA", padded: true) {
                    LazyVGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())],
                        spacing: 10
                    ) {
                        ForEach(AppThemes.all) { theme in
                            themeCard(theme)
                        }
                    }
                    Text("Kies een thema met eigen kleuren. Elk thema heeft een dag- en nachtversie en werkt met liquid glass aan of uit.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                settingsGroup("KLEURSTERKTE", padded: true) {
                    GlassSegmented(
                        options: [("zacht", "Zacht"), ("normaal", "Normaal"), ("fel", "Fel")],
                        selection: $colorIntensityRaw
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    settingsGroup("OPTIES") {
                        settingsToggleRow(
                            icon: "drop.fill", color: .cyan,
                            title: "Liquid glass", isOn: $liquidGlassOn
                        )
                        settingsDivider
                        settingsToggleRow(
                            icon: "sun.max.fill", color: .orange,
                            title: "Zachte gloed in achtergrond", isOn: $coverGlowOn
                        )
                        settingsDivider
                        settingsToggleRow(
                            icon: "waveform", color: .blue,
                            title: "Golfvorm tonen bij afspelen", isOn: $showWaveform
                        )
                        settingsDivider
                        settingsToggleRow(
                            icon: "iphone.radiowaves.left.and.right", color: .purple,
                            title: "Trillingen bij knoppen", isOn: $hapticsOn
                        )
                        settingsDivider
                        settingsToggleRow(
                            icon: "figure.mind.and.body", color: .green,
                            title: "Animaties verminderen", isOn: $reduceAnimations
                        )
                    }
                    settingsFootnote(liquidGlassOn
                        ? "Liquid glass aan: panelen en onderbalk zijn van gekleurd glas in je thema, met een duidelijke rand."
                        : "Liquid glass uit: panelen en onderbalk zijn vaste, ondoorzichtige vlakken.")
                }
            }
        }
    }

    private var muziekLoopSettingsPage: some View {
        SettingsSubpage(title: "Muziek-loop") {
            settingsScroll {
                VStack(alignment: .leading, spacing: 8) {
                    settingsGroup("PLAYER") {
                        settingsToggleRow(
                            icon: "waveform.path", color: .pink,
                            title: "Muziek-loop in Player",
                            isOn: $muziekLoopAan
                        )
                    }
                    settingsFootnote("Aan: in de Player beweegt de loop in plaats van de hoesfoto. Uit: in de Player zie je gewoon de hoesfoto. In Bewerken zie je altijd de hoesfoto.")
                }

                settingsGroup("MODE", padded: true) {
                    Text("Een prachtige visualisatie die meebeweegt op de muziek, alleen in de Player. Kies de mode die jij het mooist vindt; hij wordt meteen toegepast en onthouden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(LoopMode.allCases) { mode in
                        Button {
                            loopModeRaw = mode.rawValue
                            if hapticsOn {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                if mode == .uit {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color(.tertiarySystemBackground))
                                        .frame(width: 76, height: 42)
                                        .overlay {
                                            Image(systemName: "eye.slash")
                                                .foregroundStyle(.secondary)
                                        }
                                } else {
                                    LoopVisualizerView(mode: mode, isPlaying: false, preview: true)
                                        .frame(width: 76, height: 42)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.name)
                                        .font(.subheadline.weight(loopMode == mode ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    if loopMode == mode {
                                        Text("Gekozen")
                                            .font(.caption2)
                                            .foregroundStyle(accent)
                                    }
                                }
                                Spacer()
                                if loopMode == mode {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                        .font(.title3)
                                }
                            }
                            .padding(8)
                            .background {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(loopMode == mode
                                          ? accent.opacity(0.12)
                                          : Color.clear)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
                                            loopMode == mode ? accent : Color.primary.opacity(0.10),
                                            lineWidth: loopMode == mode ? 2 : 1
                                        )
                                    }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(SoftPressStyle())
                        .accessibilityLabel("Muziek-loop \(mode.name)\(loopMode == mode ? ", gekozen" : "")")
                        .accessibilityAddTraits(loopMode == mode ? .isSelected : [])
                    }
                    Text(muziekLoopAan
                         ? "De loop reageert op het echte geluidsniveau van je muziek en pauzeert rustig mee. Met “Animaties verminderen” aan blijft hij stilstaand."
                         : "De loop staat uit. Je mode-keuze blijft bewaard voor als je hem weer aanzet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(muziekLoopAan ? 1 : 0.45)
                .animation(.easeInOut(duration: 0.2), value: muziekLoopAan)
            }
        }
    }

    private var onderbalkSettingsPage: some View {
        SettingsSubpage(title: "Volgorde onderbalk") {
            settingsScroll {
                settingsGroup("VOLGORDE", padded: true) {
                    Text("Sleep de opties met het handvat rechts in de volgorde die jij mooi vindt, bijvoorbeeld Bewerken op de plaats van Bibliotheek. De onderbalk verandert meteen mee.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    List {
                        ForEach(tabOrder, id: \.self) { tabID in
                            let info = Self.tabInfo.first { $0.id == tabID }
                            HStack(spacing: 12) {
                                Image(systemName: info?.icon ?? "circle")
                                    .foregroundStyle(accent)
                                    .frame(width: 28)
                                Text(info?.title ?? tabID)
                                    .font(.subheadline)
                                Spacer()
                                if selectedTab == tabID {
                                    Text("Nu open")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accent.opacity(0.16), in: Capsule())
                                        .foregroundStyle(accent)
                                }
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
                        }
                        .onMove { source, destination in
                            var order = tabOrder
                            order.move(fromOffsets: source, toOffset: destination)
                            tabOrderRaw = order.joined(separator: ",")
                            if hapticsOn {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .frame(height: CGFloat(tabOrder.count) * 52)
                    .environment(\.editMode, .constant(.active))
                    Button {
                        tabOrderRaw = Self.defaultTabOrder
                    } label: {
                        Label("Standaardvolgorde herstellen", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(tabOrderRaw == Self.defaultTabOrder)
                    Text("Standaard: Bewerken · Bibliotheek · Player · Instellingen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var bewarenSettingsPage: some View {
        SettingsSubpage(title: "Bewaren") {
            settingsScroll {
                settingsGroup("FORMAAT", padded: true) {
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
                }

                settingsGroup("STANDAARDEN") {
                    settingsToggleRow(
                        icon: "speaker.wave.2.fill", color: .purple,
                        title: "Normaliseren standaard aan", isOn: $model.normalize
                    )
                    settingsDivider
                    settingsStepperRow(
                        icon: "arrow.up.right", color: .green,
                        title: "Fade-in standaard",
                        valueText: "\(Self.decimal(model.fadeIn)) s",
                        value: $model.fadeIn
                    )
                    settingsDivider
                    settingsStepperRow(
                        icon: "arrow.down.right", color: .orange,
                        title: "Fade-out standaard",
                        valueText: "\(Self.decimal(model.fadeOut)) s",
                        value: $model.fadeOut
                    )
                }
            }
        }
    }

    private var afspelenSettingsPage: some View {
        SettingsSubpage(title: "Afspelen") {
            settingsScroll {
                VStack(alignment: .leading, spacing: 8) {
                    settingsGroup("TERUG/VOORUIT STAP", padded: true) {
                        Picker("Terug/vooruit stap", selection: $model.skipSeconds) {
                            Text("5 s").tag(5.0)
                            Text("10 s").tag(10.0)
                            Text("15 s").tag(15.0)
                            Text("30 s").tag(30.0)
                        }
                        .pickerStyle(.segmented)
                    }
                    settingsFootnote("Muziek blijft spelen met het scherm uit en is te bedienen via het Bedieningspaneel, het vergrendelscherm en AirPlay (knop bij Afspelen).")
                }
            }
        }
    }

    private var opslagSettingsPage: some View {
        SettingsSubpage(title: "Opslag") {
            settingsScroll {
                settingsGroup("OVERZICHT") {
                    settingsValueRow(
                        icon: "folder.fill", color: .blue,
                        title: "Map Origineel",
                        value: FileSizeFormat.text(bytes: storageOriginal)
                    )
                    settingsDivider
                    settingsValueRow(
                        icon: "play.circle.fill", color: .purple,
                        title: "Player (\(model.playerItemCount) nummers)",
                        value: FileSizeFormat.text(bytes: model.playerStorageBytes)
                    )
                    settingsDivider
                    settingsValueRow(
                        icon: "wand.and.stars", color: .green,
                        title: "Map Bewerkt",
                        value: FileSizeFormat.text(bytes: storageEdited)
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    settingsGroup("OPRUIMEN") {
                        settingsActionRow(
                            icon: "clock.arrow.circlepath", color: .orange,
                            title: "Wis recente muziek"
                        ) {
                            model.clearRecent()
                        }
                        settingsDivider
                        settingsActionRow(
                            icon: "trash.fill", color: .red,
                            title: "Tijdelijke bestanden opruimen"
                        ) {
                            model.clearTemporaryFiles()
                            refreshStorage()
                        }
                    }
                    settingsFootnote("Recent wissen verwijdert geen muziek; je mappen blijven staan.")
                }
            }
            .onAppear { refreshStorage() }
        }
    }

    private var infoSettingsPage: some View {
        SettingsSubpage(title: "Info") {
            settingsScroll {
                settingsGroup("APP") {
                    settingsValueRow(
                        icon: "music.note", color: .pink,
                        title: "Aman Muziek Editor",
                        value: ""
                    )
                    settingsDivider
                    settingsValueRow(
                        icon: "info.circle.fill", color: .indigo,
                        title: "Versie",
                        value: appVersion
                    )
                    settingsDivider
                    settingsValueRow(
                        icon: "crown.fill", color: .yellow,
                        title: "@Aman 👑",
                        value: ""
                    )
                }
            }
        }
    }

    // MARK: Instellingen-bouwstenen (gegroepeerde lijst)

    /// Scrollcontainer voor een subpagina: vaste breedte, geen
    /// horizontale drift, themakleur-achtergrond.
    private func settingsScroll<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
        .background { appBackground }
    }

    /// Sectiekop in kleine hoofdletters boven een kaart met
    /// grote afgeronde hoeken. `padded` = vrije inhoud met
    /// binnenmarge (segmentkeuzes, themakaartjes, sleep-lijst);
    /// anders rijen die zelf hun marge en scheidingslijnen hebben.
    private func settingsGroup<Content: View>(
        _ header: String,
        padded: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header)
                .font(.caption.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            VStack(alignment: .leading, spacing: padded ? 12 : 0) {
                content()
            }
            .padding(padded ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { settingsCardBackground }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.50 : 0.10),
                radius: 10, y: 5
            )
        }
    }

    /// Kaartvulling: wit/donker glas in het thema, of een vast
    /// vlak als liquid glass uit staat. Geen blur-materiaal,
    /// dus geen frames kosten tijdens scrollen of wisselen.
    @ViewBuilder
    private var settingsCardBackground: some View {
        if liquidGlassOn {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(colorScheme == .dark
                      ? Color.white.opacity(0.07)
                      : Color.white.opacity(0.82))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.45 * themeEnv.intensity),
                                    accent.opacity(0.12 * themeEnv.intensity)
                                ],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                }
        } else {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(.systemBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(accent.opacity(0.30), lineWidth: 1)
                }
        }
    }

    /// Dunne scheidingslijn, ingesprongen vanaf het label
    /// (marge 14 + tegel 32 + ruimte 12).
    private var settingsDivider: some View {
        Divider()
            .padding(.leading, 58)
    }

    private func settingsFootnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Gekleurde vierkante icoon-tegel links in elke rij.
    private func settingsIcon(_ systemImage: String, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(
                colors: [color, color.opacity(0.72)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: 32, height: 32)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: color.opacity(0.30), radius: 3, y: 1)
    }

    private func settingsRowLabel(_ title: String) -> some View {
        Text(title)
            .font(.body)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .layoutPriority(1)
    }

    private func settingsNavRow(
        page: SettingsPage, icon: String, color: Color,
        title: String, value: String
    ) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                settingsIcon(icon, color: color)
                settingsRowLabel(title)
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
        .accessibilityLabel(value.isEmpty ? title : "\(title), \(value)")
    }

    private func settingsToggleRow(
        icon: String, color: Color, title: String, isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            settingsIcon(icon, color: color)
            settingsRowLabel(title)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(accent)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func settingsValueRow(
        icon: String, color: Color, title: String, value: String
    ) -> some View {
        HStack(spacing: 12) {
            settingsIcon(icon, color: color)
            settingsRowLabel(title)
            Spacer(minLength: 8)
            if !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func settingsActionRow(
        icon: String, color: Color, title: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                settingsIcon(icon, color: color)
                Text(title)
                    .font(.body)
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
    }

    private func settingsStepperRow(
        icon: String, color: Color, title: String,
        valueText: String, value: Binding<Double>
    ) -> some View {
        HStack(spacing: 12) {
            settingsIcon(icon, color: color)
            settingsRowLabel(title)
            Spacer(minLength: 8)
            Text(valueText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Stepper("", value: value, in: 0...10, step: 0.5)
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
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
                        .truncationMode(.tail)
                    if model.hasFile {
                        Text("\(timeString(model.duration)) · \(FileSizeFormat.text(bytes: model.currentFileSize))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Kies muziek uit Bestanden, of haal het geluid uit een video in Foto's.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
                .buttonStyle(SoftProminentStyle())
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Foto's", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
            }
            .disabled(model.isImporting || model.isExporting)
        }
    }

    /// Rustige lege staat zolang er nog geen muziek gekozen is:
    /// in drie stappen wat je hier kunt doen, zonder rommel.
    private var emptyEditStateCard: some View {
        card {
            sectionTitle("Zo werkt het", systemImage: "sparkles")
            emptyStateRow(
                icon: "folder.fill", color: .blue,
                title: "1. Kies je muziek",
                text: "Uit Bestanden, of haal het geluid uit een video in Foto's."
            )
            emptyStateRow(
                icon: "slider.horizontal.3", color: .purple,
                title: "2. Bewerk naar smaak",
                text: "Tempo, pitch, slowed & reverb, equalizer, volume en knippen."
            )
            emptyStateRow(
                icon: "square.and.arrow.down.fill", color: .green,
                title: "3. Bewaar je versie",
                text: "Als MP3 of WAV, met titel en hoesfoto. Het origineel blijft heel."
            )
        }
    }

    private func emptyStateRow(icon: String, color: Color,
                               title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            settingsIcon(icon, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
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
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.18), radius: 14, y: 6)
                .scaleEffect(model.isPlaying ? 1.0 : 0.97)
                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.isPlaying)
            Text(model.metaTitle.isEmpty ? model.fileName : model.metaTitle)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            if !model.metaArtist.isEmpty {
                Text(model.metaArtist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
            PlayerProgressView(model: model, clock: model.clock)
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
                    model.editorTogglePlayPause()
                    if hapticsOn {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 62))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.20), radius: 8, y: 4)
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

    /// Eigen kader direct onder Tempo & Pitch.
    private var slowedReverbCard: some View {
        card {
            SectionHeader(
                title: "Slowed & Reverb",
                systemImage: "waveform.path.ecg.rectangle",
                expanded: $slowedOpen,
                toggle: $model.slowedEnabled,
                reset: { model.resetSlowedReverb() }
            )
            if slowedOpen {
                Text(model.slowedEnabled
                     ? "Slowed werkt bovenop Tempo & Pitch hierboven: langzamer én lager van toon, zoals het hoort. “Origineel horen” zet het ook uit."
                     : "Zet de schakelaar aan voor het slowed & reverb-effect. Het werkt bovenop Tempo & Pitch hierboven.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 76), spacing: 8)],
                    spacing: 8
                ) {
                    slowedPresetButton("Licht", factor: 0.90, reverb: 0.25, space: "klein")
                    slowedPresetButton("Klassiek", factor: 0.80, reverb: 0.45, space: "groot")
                    slowedPresetButton("Diep", factor: 0.70, reverb: 0.65, space: "kathedraal")
                    slowedPresetButton("Droom", factor: 0.75, reverb: 0.80, space: "kathedraal")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Glooiend-presets")
                        .font(.subheadline)
                    LazyVGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())],
                        spacing: 8
                    ) {
                        ForEach(AudioEditorModel.glooiendPresets) { preset in
                            glooiendPresetButton(preset)
                        }
                    }
                    Text("Eén tik zet slowed, pitch, reverb, equalizer en fades mooi klaar. Daarna kun je alles zelf bijstellen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                FineSlider(
                    label: "Slowed",
                    valueText: "\(Int((model.slowedFactor * 100).rounded()))%",
                    value: $model.slowedFactor,
                    range: 0.5...1.0,
                    step: 0.01,
                    inputTitle: "Slowed instellen",
                    inputHint: "Typ een percentage tussen 50 en 100, bijvoorbeeld 80. Lager is langzamer en lager van toon.",
                    toDisplay: { $0 * 100 },
                    fromDisplay: { $0 / 100 },
                    displayText: { "\(Int($0.rounded()))" },
                    neutralValue: 1.0
                )
                FineSlider(
                    label: "Reverb",
                    valueText: "\(Int((model.reverbAmount * 100).rounded()))%",
                    value: $model.reverbAmount,
                    range: 0...1,
                    step: 0.01,
                    inputTitle: "Reverb instellen",
                    inputHint: "Typ een percentage tussen 0 en 100, bijvoorbeeld 45.",
                    toDisplay: { $0 * 100 },
                    fromDisplay: { $0 / 100 },
                    displayText: { "\(Int($0.rounded()))" },
                    neutralValue: 0
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ruimte")
                        .font(.subheadline)
                    GlassSegmented(
                        options: [("klein", "Klein"), ("groot", "Groot"), ("kathedraal", "Kathedraal")],
                        selection: $model.reverbSpace
                    )
                }
                if !model.slowedEnabled {
                    Text("De schuiven staan klaar; zet de schakelaar rechtsboven aan om het te horen en mee te bewaren.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func slowedPresetButton(_ title: String, factor: Double,
                                    reverb: Double, space: String) -> some View {
        Button(title) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                model.applySlowedPreset(factor: factor, reverb: reverb, space: space)
            }
            if hapticsOn {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .buttonStyle(SoftBorderedStyle())
        .frame(maxWidth: .infinity)
    }

    private func glooiendPresetButton(_ preset: AudioEditorModel.GlooiendPreset) -> some View {
        let active = model.isGlooiendPresetActive(preset)
        return Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                model.applyGlooiendPreset(preset)
            }
            if hapticsOn {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        } label: {
            HStack(spacing: 6) {
                if active {
                    Image(systemName: "checkmark.circle.fill")
                }
                Text(preset.name)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .font(.subheadline.weight(active ? .semibold : .medium))
            .foregroundStyle(active ? themeEnv.onAccent(dark: colorScheme == .dark) : accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(active ? accent : accent.opacity(0.12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(accent.opacity(active ? 1 : 0.35), lineWidth: 1)
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(SoftPressStyle())
        .accessibilityLabel("Preset \(preset.name), slowed \(Int((preset.slowed * 100).rounded())) procent, reverb \(Int((preset.reverb * 100).rounded())) procent\(active ? ", actief" : "")")
        .accessibilityAddTraits(active ? .isSelected : [])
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
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 62), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(EQPresets.all, id: \.name) { preset in
                        presetButton(preset.name, gains: preset.gains)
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
                    .tint(accent)
                Toggle("Origineel horen (A/B-vergelijking)", isOn: $model.hearOriginal)
                    .font(.subheadline)
                    .tint(accent)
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

    /// Knippen: rustige sectie onderaan, standaard ingeklapt.
    private var trimCard: some View {
        card {
            SectionHeader(
                title: "Knippen",
                systemImage: "scissors",
                expanded: $trimOpen,
                reset: { model.resetTrim() }
            )
            if trimOpen {
                Text(model.isTrimmed
                     ? "Alleen het gekleurde deel blijft over: \(trimTime(model.trimStart)) tot \(trimTime(model.effectiveTrimEnd)), nieuwe duur \(trimTime(model.trimmedDuration)). Sleep de handvatten of gebruik − en +."
                     : "Sleep de handvatten op de golfvorm om een stuk te kiezen. Alleen dat deel wordt bewaard; het origineel blijft heel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TrimWaveformView(
                    peaks: model.waveformPeaks,
                    startFraction: model.duration > 0 ? model.trimStart / model.duration : 0,
                    endFraction: model.duration > 0 ? model.effectiveTrimEnd / model.duration : 1
                ) { start, end in
                    model.setTrimStart(start * model.duration)
                    model.setTrimEnd(end * model.duration)
                }
                .frame(height: 72)
                trimRow(label: "Begin", value: model.trimStart,
                        step: { model.setTrimStart(model.trimStart + $0) },
                        setExact: { model.setTrimStart($0) })
                trimRow(label: "Einde", value: model.effectiveTrimEnd,
                        step: { model.setTrimEnd(model.effectiveTrimEnd + $0) },
                        setExact: { model.setTrimEnd($0) })
                HStack(spacing: 10) {
                    Button {
                        model.setTrimStart(model.currentTime)
                    } label: {
                        Label("Begin = nu", systemImage: "arrow.right.to.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftBorderedStyle())
                    Button {
                        model.setTrimEnd(model.currentTime)
                    } label: {
                        Label("Einde = nu", systemImage: "arrow.left.to.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftBorderedStyle())
                }
                Button {
                    model.previewTrim()
                } label: {
                    Label("Voorbeeld van geknipt deel", systemImage: "play.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
                Text("Knippen werkt samen met tempo, pitch, equalizer, volume en fades bij het bewaren. Reset (pijl hierboven) maakt het hele nummer weer heel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func trimRow(label: String, value: Double,
                         step: @escaping (Double) -> Void,
                         setExact: @escaping (Double) -> Void) -> some View {
        TrimTimeRow(label: label, value: value, step: step, setExact: setExact)
    }

    private func trimTime(_ seconds: Double) -> String {
        TrimTimeRow.timeText(seconds)
    }

    /// Glazen balk bovenaan zodra er bewerkingen gekopieerd zijn.
    private func pasteBar(_ copied: AudioEditorModel.EditSettingsSnapshot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Bewerkingen van “\(copied.sourceTitle)”")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("Open een nummer en plak ze erop. Knippen zit er niet in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    model.pasteCopiedSettings()
                }
                if hapticsOn {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: {
                Label("Plakken", systemImage: "doc.on.clipboard.fill")
            }
            .buttonStyle(SoftProminentStyle())
            .disabled(!model.hasFile)
            Button {
                model.clearCopiedSettings()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Gekopieerde bewerkingen wissen")
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(accent.opacity(colorScheme == .dark ? 0.20 : 0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(accent.opacity(0.55), lineWidth: 1.2)
                }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.12), radius: 9, y: 4)
    }

    /// Kopiëren/plakken en Mijn presets: rustig ingeklapt kader
    /// onderaan in Bewerken.
    private var presetsCard: some View {
        card {
            SectionHeader(
                title: "Kopiëren & Mijn presets",
                systemImage: "doc.on.doc",
                expanded: $presetsOpen,
                reset: { model.clearCopiedSettings() }
            )
            if presetsOpen {
                Text("Kopieer alle bewerkingen (tempo, pitch, slowed & reverb, equalizer, volume, fades) naar een ander nummer, of bewaar ze als je eigen preset. Knippen en titel/hoes worden niet meegekopieerd.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button {
                        model.copyCurrentSettings()
                        if hapticsOn {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    } label: {
                        Label("Bewerkingen kopiëren", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftBorderedStyle())
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            model.pasteCopiedSettings()
                        }
                        if hapticsOn {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    } label: {
                        Label("Plakken", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftBorderedStyle())
                    .disabled(model.copiedSettings == nil)
                }
                if let copied = model.copiedSettings {
                    Text("Gekopieerd: bewerkingen van “\(copied.sourceTitle)”. Blijft bewaard, ook na het sluiten van de app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    presetNameText = ""
                    showSavePreset = true
                } label: {
                    Label("Bewaar als preset", systemImage: "bookmark.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftProminentStyle())
                if model.userPresets.isEmpty {
                    Text("Nog geen eigen presets. Stel een mooie combinatie in en bewaar hem hier; daarna pas je hem met één tik op elk nummer toe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Mijn presets")
                        .font(.subheadline)
                    ForEach(model.userPresets) { preset in
                        userPresetRow(preset)
                    }
                }
            }
        }
        .alert("Bewaar als preset", isPresented: $showSavePreset) {
            TextField("Naam, bijv. Mijn slowed", text: $presetNameText)
            Button("Annuleren", role: .cancel) {}
            Button("Bewaar") {
                model.saveUserPreset(name: presetNameText)
            }
        } message: {
            Text("Alle huidige bewerkingen worden onder deze naam bewaard. Knippen en titel/hoes niet.")
        }
        .alert("Preset hernoemen", isPresented: Binding(
            get: { presetToRename != nil },
            set: { if !$0 { presetToRename = nil } }
        )) {
            TextField("Nieuwe naam", text: $presetRenameText)
            Button("Annuleren", role: .cancel) { presetToRename = nil }
            Button("Bewaar") {
                if let presetToRename {
                    model.renameUserPreset(presetToRename, newName: presetRenameText)
                }
                presetToRename = nil
            }
        }
        .confirmationDialog(
            "Preset “\(presetToDelete?.name ?? "")” verwijderen?",
            isPresented: Binding(
                get: { presetToDelete != nil },
                set: { if !$0 { presetToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Verwijder preset", role: .destructive) {
                if let presetToDelete { model.deleteUserPreset(presetToDelete) }
                presetToDelete = nil
            }
            Button("Annuleer", role: .cancel) { presetToDelete = nil }
        }
    }

    private func userPresetRow(_ preset: AudioEditorModel.UserPreset) -> some View {
        let active = model.isUserPresetActive(preset)
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    model.applyUserPreset(preset)
                }
                if hapticsOn {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: active ? "checkmark.circle.fill" : "bookmark")
                        .foregroundStyle(active ? themeEnv.onAccent(dark: colorScheme == .dark) : accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preset.name)
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? themeEnv.onAccent(dark: colorScheme == .dark) : Color.primary)
                            .lineLimit(1)
                        Text(presetSummary(preset.settings))
                            .font(.caption2)
                            .foregroundStyle(active
                                             ? themeEnv.onAccent(dark: colorScheme == .dark).opacity(0.85)
                                             : Color.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if active {
                        Text("Actief")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(themeEnv.onAccent(dark: colorScheme == .dark))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(active ? accent : accent.opacity(0.10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(accent.opacity(active ? 1 : 0.35), lineWidth: 1)
                        }
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(SoftPressStyle())
            .accessibilityLabel("Preset \(preset.name) toepassen\(active ? ", actief" : "")")
            .accessibilityAddTraits(active ? .isSelected : [])
            Menu {
                Button {
                    presetRenameText = preset.name
                    presetToRename = preset
                } label: {
                    Label("Hernoemen", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    presetToDelete = preset
                } label: {
                    Label("Verwijderen", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func presetSummary(_ settings: AudioEditorModel.EditSettingsSnapshot) -> String {
        var parts: [String] = []
        if abs(settings.tempo - 1) > 0.001 {
            parts.append("Tempo \(Int((settings.tempo * 100).rounded()))%")
        }
        if settings.slowedEnabled {
            parts.append("Slowed \(Int((settings.slowedFactor * 100).rounded()))%")
            if settings.reverbAmount > 0.001 {
                parts.append("Reverb \(Int((settings.reverbAmount * 100).rounded()))%")
            }
        }
        if abs(settings.pitchSemitones) > 0.05 {
            parts.append("Pitch \(signed(settings.pitchSemitones))")
        }
        if settings.eqEnabled, settings.eqGains.contains(where: { abs($0) > 0.001 }) {
            parts.append("EQ")
        }
        return parts.isEmpty ? "Normaal" : parts.joined(separator: " · ")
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
        .buttonStyle(SoftProminentStyle())
        .disabled(model.isImporting || model.isExporting)
    }

    // MARK: - Bewaarscherm (metadata + formaat + grootte)

    private var saveSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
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
                                .buttonStyle(SoftBorderedStyle())
                                if model.coverJPEGData != nil {
                                    Button(role: .destructive) {
                                        model.coverJPEGData = nil
                                    } label: {
                                        Label("Foto verwijderen", systemImage: "trash")
                                    }
                                    .buttonStyle(SoftBorderedStyle())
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
                        HStack {
                            Text("WAV-grootte")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(FileSizeFormat.text(bytes: model.expectedWAVSize))
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        HStack {
                            Text("MP3-grootte (ongeveer)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(FileSizeFormat.text(bytes: model.expectedMP3Size))
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        Button {
                            model.export(format: defaultFormat == "wav" ? .wav : .mp3)
                        } label: {
                            Label("Bewaar als \(defaultFormat == "wav" ? "WAV" : "MP3")",
                                  systemImage: defaultFormat == "wav" ? "waveform" : "music.note")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(SoftProminentStyle())
                        .disabled(model.isExporting)
                        Button {
                            model.export(format: defaultFormat == "wav" ? .mp3 : .wav)
                        } label: {
                            Label("Liever als \(defaultFormat == "wav" ? "MP3" : "WAV") bewaren",
                                  systemImage: "arrow.left.arrow.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SoftBorderedStyle())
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
                            .buttonStyle(SoftBorderedStyle())
                            Text("Exacte grootte: \(FileSizeFormat.text(bytes: model.exportedFileSize)). De versie staat in Bibliotheek → Bewerkt en is via delen ook in Bestanden te zetten.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal])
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

    /// Kader met duidelijke rand en licht contrast, zodat elk kader
    /// apart te zien is: dag = wit glas op wit/grijs, nacht = zwart
    /// glas op zwart. Goedkoop getekend (geen blur-materiaal), dus
    /// snel tijdens scrollen.
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if liquidGlassOn {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(colorScheme == .dark
                          ? Color.white.opacity(0.07)
                          : Color.white.opacity(0.78))
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
                            LinearGradient(
                                colors: [
                                    accent.opacity(0.55 * themeEnv.intensity),
                                    accent.opacity(0.15 * themeEnv.intensity)
                                ],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                    }
            } else {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(.systemBackground))
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
                            accent.opacity(0.35),
                            lineWidth: 1
                        )
                    }
            }
        }
        // Eén zachte, diepe schaduw per kader (elevation), zodat
        // de kaart mooi zweeft zonder fps te kosten.
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.50 : 0.10),
            radius: 10, y: 5
        )
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(accent)
                .frame(width: 24)
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Themakaart met kleurstaaltjes om uit te kiezen.
    private func themeCard(_ theme: AppTheme) -> some View {
        let selected = themeID == theme.id
        return Button {
            // Direct wisselen zonder animatie: alleen kleuren
            // veranderen, geen dure overgang over alle kaders.
            themeID = theme.id
            if hapticsOn {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: -8) {
                    ForEach(Array(theme.swatches.enumerated()), id: \.offset) { _, color in
                        Circle()
                            .fill(color)
                            .frame(width: 30, height: 30)
                            .overlay {
                                Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                            }
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(theme.accentColor(dark: colorScheme == .dark))
                            .font(.title3)
                    }
                }
                Text(theme.name)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 16)
                    .fill(
                        LinearGradient(
                            colors: theme.backgroundColors(dark: colorScheme == .dark),
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).strokeBorder(
                            selected
                                ? theme.accentColor(dark: colorScheme == .dark)
                                : Color.primary.opacity(0.12),
                            lineWidth: selected ? 2.5 : 1
                        )
                    }
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.12), radius: 8, y: 4)
        }
        .buttonStyle(SoftPressStyle())
        .accessibilityLabel("Thema \(theme.name)\(selected ? ", gekozen" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func metadataField(label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.medium))
            TextField(label, text: text)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    Color(.tertiarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
        }
    }

    @ViewBuilder
    private func coverPreview(size: CGFloat) -> some View {
        let cornerRadius = min(20, max(10, size * 0.12))
        if let image = cachedCoverImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LinearGradient(
                    colors: [
                        accent.opacity(colorScheme == .dark ? 0.30 : 0.18),
                        accent.opacity(colorScheme == .dark ? 0.12 : 0.07)
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: min(52, max(18, size * 0.30)), weight: .medium))
                        .foregroundStyle(accent.opacity(0.75))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(accent.opacity(0.25), lineWidth: 1)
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
        .buttonStyle(SoftBorderedStyle())
        .controlSize(.small)
        .frame(maxWidth: .infinity)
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .foregroundStyle(accent)
                    .frame(width: 24)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemBackground), in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(expanded ? "\(title) inklappen" : "\(title) uitklappen")
            Spacer()
            if let toggle {
                Toggle("", isOn: toggle)
                    .labelsHidden()
                    .tint(accent)
                    .accessibilityLabel("\(title) aan of uit")
            }
            Button {
                reset()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemBackground), in: Circle())
                    .contentShape(Circle())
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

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
                        .foregroundStyle(accent)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                .accessibilityLabel("\(label) is \(valueText). Tik om exact in te stellen")
            }
            HStack(spacing: 10) {
                StepButton(systemName: "minus", accessibilityLabel: "\(label) verlagen") {
                    stepBy(-step)
                }
                Slider(value: $value, in: range, step: step)
                    .tint(accent)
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
            .opacity(isPressing ? 0.75 : 1)
            .scaleEffect(isPressing ? 0.93 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isPressing)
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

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
                .tint(accent)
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
        picker.tintColor = .label
        picker.activeTintColor = .label
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}


// MARK: - Instellingen-subpagina met ronde glazen terugknop

/// Omhulsel voor elke Instellingen-subpagina: eigen titel en
/// een ronde glazen terugknop linksboven (zoals in Amaŋs
/// voorbeelden) in plaats van de standaard-chevron. De push
/// zelf is de gewone NavigationStack-animatie, dus soepel en
/// met swipe-terug; de knop is alleen translucide vulling +
/// rand, geen blur, dus hij kost geen frames.
struct SettingsSubpage<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true

    var body: some View {
        content()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                            .background {
                                Circle()
                                    .fill(liquidGlassOn
                                          ? (colorScheme == .dark
                                             ? Color.white.opacity(0.14)
                                             : Color.white.opacity(0.75))
                                          : Color(.secondarySystemBackground))
                                    .overlay {
                                        Circle().strokeBorder(
                                            themeEnv.accent(dark: colorScheme == .dark)
                                                .opacity(0.35),
                                            lineWidth: 1
                                        )
                                    }
                            }
                            .shadow(
                                color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14),
                                radius: 6, y: 2
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(SoftPressStyle())
                    .accessibilityLabel("Terug")
                }
            }
    }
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                Button {
                    withAnimation(reduceAnimations ? nil : .spring(response: 0.28, dampingFraction: 0.92)) {
                        selection = option.value
                    }
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(selection == option.value ? .semibold : .regular))
                        .foregroundStyle(selection == option.value
                                         ? themeEnv.onAccent(dark: colorScheme == .dark)
                                         : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selection == option.value {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                accent,
                                                themeEnv.secondary(dark: colorScheme == .dark)
                                            ],
                                            startPoint: .leading, endPoint: .trailing
                                        )
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(
                                            Color.white.opacity(0.35),
                                            lineWidth: 1
                                        )
                                    }
                                    .shadow(color: accent.opacity(0.4), radius: 6, y: 2)
                                    .matchedGeometryEffect(id: "selectiepil", in: pillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(SoftPressStyle())
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(liquidGlassOn
                      ? (colorScheme == .dark
                         ? Color.white.opacity(0.08)
                         : Color.white.opacity(0.65))
                      : Color(.tertiarySystemBackground))
                .overlay {
                    Capsule().strokeBorder(
                        accent.opacity(0.30),
                        lineWidth: 1
                    )
                }
        }
    }
}

// MARK: - Golfvorm-speler

/// Golfvorm in de themakleuren; het gespeelde deel is de
/// accentkleur. Eén Canvas-tekening die exact
/// binnen de beschikbare breedte blijft en goedkoop hertekent.
struct WaveformView: View {
    let peaks: [Float]
    let progress: Double
    var onScrub: (_ fraction: Double, _ finished: Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            Canvas { context, size in
                guard !peaks.isEmpty else { return }
                let spacing: CGFloat = 1.5
                let barWidth = max(
                    1,
                    (size.width - spacing * CGFloat(peaks.count - 1))
                        / CGFloat(peaks.count)
                )
                let played = themeEnv.accent(dark: colorScheme == .dark)
                let rest = themeEnv.secondary(dark: colorScheme == .dark).opacity(0.35)
                for (index, peak) in peaks.enumerated() {
                    let fraction = Double(index) / Double(peaks.count)
                    let barHeight = max(4, CGFloat(peak) * size.height)
                    let rect = CGRect(
                        x: CGFloat(index) * (barWidth + spacing),
                        y: (size.height - barHeight) / 2,
                        width: barWidth,
                        height: barHeight
                    )
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .color(fraction <= progress ? played : rest)
                    )
                }
            }
            .frame(width: width, height: height)
            .clipped()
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

// MARK: - Voortgang (alleen dit deel ververst tijdens afspelen)

/// Tijd + golfvorm/schuif in een eigen view die alleen de
/// afspeelklok observeert: tijdens het spelen ververst alleen
/// dit kleine deel, niet de hele app. Dat houdt alles op
/// 60 fps of meer.
struct PlayerProgressView: View {
    @ObservedObject var model: AudioEditorModel
    @ObservedObject var clock: PlaybackClock
    @State private var scrubbing = false
    @State private var scrubTime: Double = 0
    @AppStorage("golfvormTonen") private var showWaveform = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(timeString(scrubbing ? scrubTime : clock.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(timeString(model.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if model.waveformPeaks.isEmpty || !showWaveform {
                Slider(
                    value: Binding(
                        get: { scrubbing ? scrubTime : clock.currentTime },
                        set: { scrubTime = $0 }
                    ),
                    in: 0...max(model.duration, 0.01)
                ) { editing in
                    scrubbing = editing
                    if editing {
                        scrubTime = clock.currentTime
                    } else {
                        model.seek(to: scrubTime)
                    }
                }
                .tint(accent)
            } else {
                WaveformView(
                    peaks: model.waveformPeaks,
                    progress: model.duration > 0
                        ? (scrubbing ? scrubTime : clock.currentTime) / model.duration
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
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

// MARK: - Ronde voortgangsring

/// Draaiende glazen ring tijdens laden/bewaren.
struct ProgressRing: View {
    @State private var spinning = false
    @AppStorage("animatiesVerminderen") private var reduceAnimations = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv

    var body: some View {
        ZStack {
            Circle()
                .stroke(themeEnv.accent(dark: colorScheme == .dark).opacity(0.18), lineWidth: 4)
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(
                    LinearGradient(
                        colors: [
                            themeEnv.secondary(dark: colorScheme == .dark),
                            themeEnv.accent(dark: colorScheme == .dark)
                        ],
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

// MARK: - Zachte indruk-animatie voor alle knoppen

/// Eén gedeelde, zachte indruk-animatie (liquid-glass gevoel):
/// lichte schaal + zachte glans bij indrukken, vloeiende spring
/// terug bij loslaten. Alleen transform/opacity, dus geen lag;
/// reageert direct op aanraking. "Animaties verminderen" aan =
/// alleen een zachte opacity, geen schaal.
enum SoftPress {
    static var reduceAnimations: Bool {
        UserDefaults.standard.bool(forKey: "animatiesVerminderen")
    }
    static func scale(pressed: Bool) -> CGFloat {
        pressed && !reduceAnimations ? 0.965 : 1
    }
    static var animation: Animation {
        reduceAnimations
            ? .easeOut(duration: 0.12)
            : .spring(response: 0.32, dampingFraction: 0.72)
    }
}

/// Basisstijl voor gewone knoppen (ook de standaard voor de hele app).
struct SoftPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(SoftPress.scale(pressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(SoftPress.animation, value: configuration.isPressed)
    }
}

/// Grote afspeelknop: iets dieper indrukken, als een glazen druppel.
struct GlassPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !SoftPress.reduceAnimations ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(SoftPress.animation, value: configuration.isPressed)
    }
}

/// Opvallende knop (Bestanden/Foto's, bewaren) in themakleur met
/// zachte glans bij indrukken.
struct SoftProminentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SoftProminentLabel(configuration: configuration)
    }

    private struct SoftProminentLabel: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appTheme) private var themeEnv
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let accent = themeEnv.accent(dark: colorScheme == .dark)
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(themeEnv.onAccent(dark: colorScheme == .dark))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [accent, themeEnv.secondary(dark: colorScheme == .dark)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.06))
                        }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(SoftPress.scale(pressed: configuration.isPressed))
                .animation(SoftPress.animation, value: configuration.isPressed)
        }
    }
}

/// Rustige knop met rand (annuleren, delen, presets) met dezelfde
/// zachte indruk-animatie.
struct SoftBorderedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SoftBorderedLabel(configuration: configuration)
    }

    private struct SoftBorderedLabel: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appTheme) private var themeEnv
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let accent = configuration.role == .destructive
                ? Color.red
                : themeEnv.accent(dark: colorScheme == .dark)
            configuration.label
                .font(.subheadline.weight(.medium))
                .foregroundStyle(accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accent.opacity(configuration.isPressed ? 0.22 : 0.12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
                        }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(SoftPress.scale(pressed: configuration.isPressed))
                .animation(SoftPress.animation, value: configuration.isPressed)
        }
    }
}

// MARK: - Knippen: golfvorm met twee handvatten

/// Golfvorm met begin- en eindhandvat. Buiten de selectie is het
/// donker/grijs, erbinnen de themakleur, zodat duidelijk is welk
/// deel overblijft. Sleep het handvat dat het dichtst bij je vinger is.
struct TrimWaveformView: View {
    let peaks: [Float]
    let startFraction: Double
    let endFraction: Double
    var onChange: (_ start: Double, _ end: Double) -> Void

    @State private var activeHandle: Int? // 0 = begin, 1 = einde
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            Canvas { context, size in
                let accent = themeEnv.accent(dark: colorScheme == .dark)
                let secondary = themeEnv.secondary(dark: colorScheme == .dark)
                // Achtergrond van de selectie.
                let selection = CGRect(
                    x: CGFloat(startFraction) * size.width, y: 0,
                    width: CGFloat(max(0, endFraction - startFraction)) * size.width,
                    height: size.height
                )
                context.fill(Path(roundedRect: selection, cornerRadius: 8),
                             with: .color(accent.opacity(0.13)))
                if peaks.isEmpty {
                    context.fill(Path(roundedRect: CGRect(x: 0, y: size.height / 2 - 2,
                                                          width: size.width, height: 4),
                                      cornerRadius: 2),
                                 with: .color(secondary.opacity(0.4)))
                } else {
                    let spacing: CGFloat = 1.5
                    let barWidth = max(1, (size.width - spacing * CGFloat(peaks.count - 1))
                                       / CGFloat(peaks.count))
                    for (index, peak) in peaks.enumerated() {
                        let fraction = Double(index) / Double(peaks.count)
                        let inside = fraction >= startFraction && fraction <= endFraction
                        let barHeight = max(4, CGFloat(peak) * size.height)
                        let rect = CGRect(
                            x: CGFloat(index) * (barWidth + spacing),
                            y: (size.height - barHeight) / 2,
                            width: barWidth, height: barHeight
                        )
                        context.fill(
                            Path(roundedRect: rect, cornerRadius: barWidth / 2),
                            with: .color(inside ? accent : Color.gray.opacity(0.35))
                        )
                    }
                }
                // Handvatten: lijn + knop met pijltjes.
                for (fraction, _) in [(startFraction, 0), (endFraction, 1)] {
                    let x = min(max(CGFloat(fraction) * size.width, 7), size.width - 7)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 2))
                    line.addLine(to: CGPoint(x: x, y: size.height - 2))
                    context.stroke(line, with: .color(accent), lineWidth: 2.5)
                    let knob = CGRect(x: x - 9, y: size.height / 2 - 14, width: 18, height: 28)
                    context.fill(Path(roundedRect: knob, cornerRadius: 6),
                                 with: .color(accent))
                    context.fill(Path(roundedRect: CGRect(x: x - 1, y: size.height / 2 - 7,
                                                          width: 2, height: 14),
                                      cornerRadius: 1),
                                 with: .color(themeEnv.onAccent(dark: colorScheme == .dark)))
                }
            }
            .frame(width: width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(0, value.location.x / width), 1)
                        if activeHandle == nil {
                            activeHandle = abs(fraction - startFraction)
                                <= abs(fraction - endFraction) ? 0 : 1
                        }
                        if activeHandle == 0 {
                            onChange(min(fraction, endFraction), endFraction)
                        } else {
                            onChange(startFraction, max(fraction, startFraction))
                        }
                    }
                    .onEnded { _ in activeHandle = nil }
            )
            .accessibilityLabel("Knip-golfvorm, sleep de handvatten om begin en einde te kiezen")
        }
    }
}

/// Eén rij voor begin/einde: − en + in tienden, exacte tijd tikbaar
/// om te typen (bijv. 1:30 of 90 of 1:30,5).
struct TrimTimeRow: View {
    let label: String
    let value: Double
    var step: (Double) -> Void
    var setExact: (Double) -> Void

    @State private var showInput = false
    @State private var inputText = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
                .frame(width: 52, alignment: .leading)
            StepButton(systemName: "minus", accessibilityLabel: "\(label) 0,1 seconde terug") {
                step(-0.1)
            }
            Button {
                inputText = Self.timeText(value)
                showInput = true
            } label: {
                Text(Self.timeText(value))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .foregroundStyle(accent)
                    .background(accent.opacity(0.14), in: Capsule())
            }
            .accessibilityLabel("\(label) is \(Self.timeText(value)). Tik om exact in te stellen")
            StepButton(systemName: "plus", accessibilityLabel: "\(label) 0,1 seconde vooruit") {
                step(0.1)
            }
            Spacer()
        }
        .alert("\(label) instellen", isPresented: $showInput) {
            TextField("bijv. 1:30,5", text: $inputText)
                .keyboardType(.numbersAndPunctuation)
            Button("Annuleren", role: .cancel) {}
            Button("Stel in") {
                if let seconds = Self.parseTime(inputText) {
                    setExact(seconds)
                }
            }
        } message: {
            Text("Typ de tijd als minuten:seconden, bijvoorbeeld 0:30 of 2:45,5. Alleen seconden mag ook.")
        }
    }

    static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00,0" }
        let tenths = Int((seconds * 10).rounded())
        let minutes = tenths / 600
        let rest = tenths % 600
        return "\(minutes):\(String(format: "%02d", rest / 10)),\(rest % 10)"
    }

    static func parseTime(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.contains(":") {
            let parts = cleaned.split(separator: ":")
            guard parts.count == 2,
                  let minutes = Double(parts[0]),
                  let seconds = Double(parts[1]) else { return nil }
            return minutes * 60 + seconds
        }
        return Double(cleaned)
    }
}
