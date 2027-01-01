import SwiftUI
import UIKit

/// Bibliotheek met twee mappen (Origineel en Bewerkt) en een
/// Recent-lijst. Bewerkte versies tonen badges zoals "Tempo 150%",
/// zodat elke versie apart herkenbaar is en het origineel apart
/// blijft zoals het was.
struct LibraryCard: View {
    @ObservedObject var model: AudioEditorModel
    /// .library = mappen Origineel/Bewerkt, .recent = recente lijst.
    var mode: Mode = .library
    /// Speel dit nummer in de Player (wisselt ook van tabblad).
    var onPlayInPlayer: ((LibraryItem) -> Void)? = nil

    enum Mode {
        case library
        case recent
    }

    enum Tab: String, CaseIterable {
        case original = "Origineel"
        case edited = "Bewerkt"
        case recent = "Recent"
    }

    @State private var tab: Tab = .edited
    @State private var searchText = ""
    @State private var itemToDelete: LibraryItem?
    @State private var itemToRename: LibraryItem?
    @State private var renameText = ""
    @State private var confirmClearFolder = false
    @State private var confirmClearRecent = false
    @AppStorage("liquidGlassAan") private var liquidGlassOn = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv
    private var accent: Color { themeEnv.accent(dark: colorScheme == .dark) }

    private var visibleItems: [LibraryItem] {
        let items: [LibraryItem]
        if mode == .recent {
            items = model.recentItems
        } else {
            switch tab {
            case .original: items = model.originalItems
            case .edited: items = model.editedItems
            case .recent: items = model.recentItems
            }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(query)
                || $0.artist.lowercased().contains(query)
                || $0.album.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: mode == .recent ? "clock.arrow.circlepath" : "folder.fill")
                    .foregroundStyle(accent)
                Text(mode == .recent ? "Recent" : "Bibliotheek")
                    .font(.headline)
            }

            if mode == .library {
                GlassSegmented(
                    options: [("Origineel", "Origineel"), ("Bewerkt", "Bewerkt")],
                    selection: Binding(
                        get: { tab.rawValue },
                        set: { tab = Tab(rawValue: $0) ?? .edited }
                    )
                )
            }

            TextField("Zoek op titel, artiest of album", text: $searchText)
                .textFieldStyle(.roundedBorder)

            if visibleItems.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                LazyVStack(spacing: 10) {
                ForEach(visibleItems) { item in
                    row(for: item)
                        .padding(10)
                        .background {
                            let isCurrent = item.id == model.currentPlayerItemID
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
                }
                }
            }

            if mode == .recent {
                Button(role: .destructive) {
                    confirmClearRecent = true
                } label: {
                    Label("Wis recente muziek", systemImage: "trash")
                }
                .buttonStyle(SoftBorderedStyle())
                .disabled(model.recentItems.isEmpty)
            } else {
                Button(role: .destructive) {
                    confirmClearFolder = true
                } label: {
                    Label("Map \(tab.rawValue) leegmaken", systemImage: "trash")
                }
                .buttonStyle(SoftBorderedStyle())
                .disabled(visibleItems.isEmpty && searchText.isEmpty)
            }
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
                                    accent.opacity(0.55 * themeEnv.intensity),
                                    accent.opacity(0.15 * themeEnv.intensity)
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
        // Eén zachte, diepe schaduw per kader (elevation), zodat
        // de kaart mooi zweeft zonder fps te kosten.
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.55 : 0.14),
            radius: 11, y: 6
        )
        .confirmationDialog(
            "“\(itemToDelete?.title ?? "")” verwijderen?",
            isPresented: Binding(
                get: { itemToDelete != nil },
                set: { if !$0 { itemToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Verwijder", role: .destructive) {
                if let itemToDelete { model.deleteLibraryItem(itemToDelete) }
                itemToDelete = nil
            }
            Button("Annuleer", role: .cancel) { itemToDelete = nil }
        } message: {
            Text("Het bestand en de hoesfoto worden uit de app verwijderd. Dit kan niet ongedaan worden gemaakt.")
        }
        .confirmationDialog(
            "Map \(tab.rawValue) leegmaken?",
            isPresented: $confirmClearFolder,
            titleVisibility: .visible
        ) {
            Button("Maak leeg", role: .destructive) {
                model.clearFolder(tab == .original ? .original : .edited)
            }
            Button("Annuleer", role: .cancel) {}
        } message: {
            Text(tab == .original
                 ? "Alle originele nummers in deze map worden verwijderd, inclusief hun bestanden. Bewerkte versies blijven staan."
                 : "Alle bewaarde bewerkte versies in deze map worden verwijderd, inclusief hun bestanden. De originelen blijven staan.")
        }
        .confirmationDialog(
            "Recente muziek wissen?",
            isPresented: $confirmClearRecent,
            titleVisibility: .visible
        ) {
            Button("Wis recente lijst", role: .destructive) {
                model.clearRecent()
            }
            Button("Annuleer", role: .cancel) {}
        } message: {
            Text("Alleen de recente lijst wordt gewist. Je muziek in de mappen Origineel en Bewerkt blijft gewoon staan.")
        }
        .alert("Titel aanpassen", isPresented: Binding(
            get: { itemToRename != nil },
            set: { if !$0 { itemToRename = nil } }
        )) {
            TextField("Titel", text: $renameText)
            Button("Bewaar") {
                if let itemToRename {
                    model.renameLibraryItem(itemToRename, newTitle: renameText)
                }
                itemToRename = nil
            }
            Button("Annuleer", role: .cancel) { itemToRename = nil }
        }
    }

    private var emptyText: String {
        if !searchText.isEmpty {
            return "Niets gevonden voor “\(searchText)”."
        }
        if mode == .recent {
            return "Nog geen recente muziek. Nummers die je opent of bewerkt, verschijnen hier."
        }
        switch tab {
        case .original:
            return "Nog geen originelen. Kies muziek uit Bestanden of een video uit Foto's; het origineel komt hier te staan zoals het was."
        case .edited:
            return "Nog geen bewerkte versies. Bewerk een nummer en exporteer het als WAV of MP3; elke versie komt hier apart te staan, met labels zoals Tempo 150%."
        case .recent:
            return "Nog geen recente muziek. Nummers die je opent of bewerkt, verschijnen hier."
        }
    }

    private func row(for item: LibraryItem) -> some View {
        HStack(spacing: 12) {
            coverThumb(for: item)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !item.artist.isEmpty {
                    Text(item.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    ForEach(item.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.14), in: Capsule())
                            .overlay { Capsule().strokeBorder(accent.opacity(0.4), lineWidth: 1) }
                    }
                    Text("\(timeString(item.duration)) · \(dateString(item.createdAt))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(FileSizeFormat.text(bytes: LibraryStore.fileSize(for: item)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                Button {
                    if let onPlayInPlayer {
                        onPlayInPlayer(item)
                    } else {
                        model.playLibraryItem(item)
                    }
                } label: {
                    Label("In Player spelen", systemImage: "play.circle.fill")
                }
                Button {
                    model.editLibraryItem(item)
                } label: {
                    Label("Opnieuw bewerken", systemImage: "slider.horizontal.3")
                }
                if item.kind == .edited {
                    Button {
                        model.copySettings(from: item)
                    } label: {
                        Label("Bewerkingen kopiëren", systemImage: "doc.on.doc")
                    }
                }
                if let url = LibraryStore.fileURL(for: item) {
                    ShareLink(item: url) {
                        Label("Deel / bewaar", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    renameText = item.title
                    itemToRename = item
                } label: {
                    Label("Titel aanpassen", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    itemToDelete = item
                } label: {
                    Label("Verwijderen", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.editLibraryItem(item)
        }
        .contextMenu {
            if item.kind == .edited {
                Button {
                    model.copySettings(from: item)
                } label: {
                    Label("Bewerkingen kopiëren", systemImage: "doc.on.doc")
                }
            }
            Button {
                model.editLibraryItem(item)
            } label: {
                Label("Opnieuw bewerken", systemImage: "slider.horizontal.3")
            }
            if let onPlayInPlayer {
                Button {
                    onPlayInPlayer(item)
                } label: {
                    Label("In Player spelen", systemImage: "play.circle.fill")
                }
            }
        }
    }

    /// Miniaturen worden één keer gedecodeerd en onthouden, in
    /// plaats van bij elke schermverversing opnieuw van schijf.
    private static let thumbCache = NSCache<NSString, UIImage>()

    private func cachedThumb(for item: LibraryItem) -> UIImage? {
        let key = item.id.uuidString as NSString
        if let cached = Self.thumbCache.object(forKey: key) { return cached }
        guard let coverURL = LibraryStore.coverURL(for: item),
              let data = try? Data(contentsOf: coverURL),
              let full = UIImage(data: data),
              let image = full.preparingThumbnail(of: CGSize(width: 120, height: 120))
        else { return nil }
        Self.thumbCache.setObject(image, forKey: key)
        return image
    }

    @ViewBuilder
    private func coverThumb(for item: LibraryItem) -> some View {
        if let image = cachedThumb(for: item) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.tertiarySystemBackground))
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: item.kind == .edited ? "wand.and.stars" : "music.note")
                        .foregroundStyle(.secondary)
                }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nl_NL")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private func dateString(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }
}
