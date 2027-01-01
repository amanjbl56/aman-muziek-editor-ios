import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Kiezer voor video's uit Foto's. PHPicker heeft geen toestemming voor
/// de fotobibliotheek nodig: de gebruiker kiest zelf één video en alleen
/// die wordt aan de app gegeven. Het gekozen bestand wordt meteen naar
/// een tijdelijke plek in de sandbox gekopieerd (de URL van PHPicker is
/// alleen tijdens de callback geldig); daarna haalt de importpijplijn
/// het geluid eruit.
struct PhotoVideoPicker: UIViewControllerRepresentable {
    /// Wordt aangeroepen met de gekopieerde video en een nette naam,
    /// of met een Nederlandse foutmelding. nil/nil betekent: geannuleerd.
    var onPick: (_ copiedURL: URL?, _ displayName: String?, _ errorMessage: String?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .videos
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: (URL?, String?, String?) -> Void

        init(onPick: @escaping (URL?, String?, String?) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else {
                onPick(nil, nil, nil) // geannuleerd
                return
            }

            let typeIdentifier = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .movie) == true
            } ?? UTType.movie.identifier
            let suggestedName = provider.suggestedName

            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [onPick] url, error in
                guard let url else {
                    DispatchQueue.main.async {
                        onPick(nil, nil, "De gekozen video kon niet worden geladen.\n\n(\(error?.localizedDescription ?? "onbekende fout"))")
                    }
                    return
                }
                // Kopieer synchroon: na deze callback verdwijnt het bestand.
                let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                let baseName = (suggestedName?.isEmpty == false) ? suggestedName! : "Video uit Foto's"
                let displayName = (baseName as NSString).pathExtension.isEmpty
                    ? "\(baseName).\(ext)"
                    : baseName
                let copiedURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("foto-video-\(UUID().uuidString).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: copiedURL)
                    DispatchQueue.main.async {
                        onPick(copiedURL, displayName, nil)
                    }
                } catch {
                    DispatchQueue.main.async {
                        onPick(nil, nil, "De gekozen video kon niet worden gekopieerd.\n\n(\(error.localizedDescription))")
                    }
                }
            }
        }
    }
}

/// Kiezer voor een hoesfoto uit Foto's. Ook dit is PHPicker, dus geen
/// toestemming voor de fotobibliotheek nodig. De foto wordt verkleind
/// (max. 1000×1000) en als JPEG teruggegeven, klaar voor de MP3-tag.
struct CoverPhotoPicker: UIViewControllerRepresentable {
    /// JPEG-data van de gekozen foto, of nil bij annuleren/fout.
    var onPick: (_ jpegData: Data?, _ errorMessage: String?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: (Data?, String?) -> Void

        init(onPick: @escaping (Data?, String?) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else {
                onPick(nil, nil) // geannuleerd
                return
            }
            let typeIdentifier = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            } ?? UTType.image.identifier

            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { [onPick] data, error in
                guard let data, let image = UIImage(data: data) else {
                    DispatchQueue.main.async {
                        onPick(nil, "De gekozen foto kon niet worden geladen.\n\n(\(error?.localizedDescription ?? "onbekende fout"))")
                    }
                    return
                }
                let jpeg = CoverPhotoPicker.jpegData(from: image)
                DispatchQueue.main.async {
                    if let jpeg {
                        onPick(jpeg, nil)
                    } else {
                        onPick(nil, "De gekozen foto kon niet worden verwerkt.")
                    }
                }
            }
        }
    }

    /// Verklein naar max. 1000 pixels aan de langste zijde en maak er
    /// JPEG van, zodat de MP3 niet onnodig groot wordt.
    static func jpegData(from image: UIImage) -> Data? {
        let maxSide: CGFloat = 1000
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(size.width, size.height))
        if scale >= 1 {
            return image.jpegData(compressionQuality: 0.85)
        }
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}

/// Kiezer voor muziek uit Bestanden. Bewust een UIKit-picker in plaats
/// van SwiftUI's fileImporter: met asCopy: true kopieert iOS het gekozen
/// bestand zelf naar de sandbox van de app. Dat omzeilt problemen met
/// security-scoped toegang en iCloud-bestanden die nog niet gedownload
/// zijn (bijv. muziek in Downloads of in mappen van andere apps), en
/// met UTType.item is vrijwel alles selecteerbaar, ook bestanden
/// zonder extensie. De app controleert daarna zelf of er bruikbaar
/// geluid in zit en meldt dat eerlijk als dat niet zo is.
struct DocumentMusicPicker: UIViewControllerRepresentable {
    /// Gekopieerd bestand + nette naam, of een Nederlandse foutmelding.
    /// nil/nil/nil betekent: geannuleerd (geen foutmelding tonen).
    var onPick: (_ copiedURL: URL?, _ displayName: String?, _ errorMessage: String?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item],
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL?, String?, String?) -> Void

        init(onPick: @escaping (URL?, String?, String?) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                onPick(nil, nil, nil)
                return
            }
            // asCopy: true — dit is al een kopie in onze sandbox.
            onPick(url, url.lastPathComponent, nil)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick(nil, nil, nil)
        }
    }
}

/// Kiezer voor meerdere muziekbestanden tegelijk uit Bestanden
/// (voor de Player: in één keer al je muziek toevoegen). Zelfde
/// asCopy-aanpak als de enkele kiezer: iOS kopieert elk gekozen
/// bestand zelf naar de sandbox.
struct MultiDocumentMusicPicker: UIViewControllerRepresentable {
    /// Gekopieerde bestanden + nette namen; leeg = geannuleerd.
    var onPick: (_ files: [(url: URL, displayName: String)]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item],
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([(url: URL, displayName: String)]) -> Void

        init(onPick: @escaping ([(url: URL, displayName: String)]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            onPick(urls.map { (url: $0, displayName: $0.lastPathComponent) })
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

/// Kiezer voor meerdere video's uit Foto's (geluid gaat naar de
/// Player). PHPicker zonder toestemming; elk bestand wordt meteen
/// naar de sandbox gekopieerd.
struct MultiPhotoVideoPicker: UIViewControllerRepresentable {
    var onPick: (_ files: [(url: URL, displayName: String)]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .videos
        configuration.selectionLimit = 0 // onbeperkt
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: ([(url: URL, displayName: String)]) -> Void

        init(onPick: @escaping ([(url: URL, displayName: String)]) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                onPick([])
                return
            }
            let group = DispatchGroup()
            let lock = NSLock()
            var files: [(url: URL, displayName: String)] = []
            for result in results {
                let provider = result.itemProvider
                let typeIdentifier = provider.registeredTypeIdentifiers.first {
                    UTType($0)?.conforms(to: .movie) == true
                } ?? UTType.movie.identifier
                let suggestedName = provider.suggestedName
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                    defer { group.leave() }
                    guard let url else { return }
                    let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                    let baseName = (suggestedName?.isEmpty == false) ? suggestedName! : "Video uit Foto's"
                    let displayName = (baseName as NSString).pathExtension.isEmpty
                        ? "\(baseName).\(ext)"
                        : baseName
                    let copiedURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("foto-video-\(UUID().uuidString).\(ext)")
                    if (try? FileManager.default.copyItem(at: url, to: copiedURL)) != nil {
                        lock.lock()
                        files.append((url: copiedURL, displayName: displayName))
                        lock.unlock()
                    }
                }
            }
            group.notify(queue: .main) { [onPick] in
                onPick(files)
            }
        }
    }
}
