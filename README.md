# Aman Muziek Editor (iOS)

Amaŋs persoonlijke native muziekeditor voor iPhone (versie 4.0).
Volledig Nederlandstalige SwiftUI-app, donker thema, netjes gesorteerd
in drie tabbladen: Bewerken, Bibliotheek (Origineel/Bewerkt) en Recent.
Bewaren gebeurt via één knop met een apart metadata-scherm.

## Functies (v2)

- Eigen muziek importeren uit Bestanden: vrijwel alles is selecteerbaar
  (MP3, WAV, M4A/AAC, FLAC, AIFF, CAF, AMR en meer) en wordt in de app
  gedecodeerd naar een genormaliseerde WAV. Ook video's (MP4, MOV, M4V)
  werken: daar wordt alleen het geluid uit gehaald. OGG/Opus, WMA en MKV
  kan iOS niet decoderen; de app meldt dat eerlijk.
- Geluid halen uit een video in Foto's (PHPicker, geen toestemming voor
  de fotobibliotheek nodig).
- Afspelen/pauzeren, voortgangsbalk met scrubben, ±10 seconden,
  tijdweergave, live meeluisteren terwijl je schuifjes beweegt.
- **Tempo** 50%–200% zonder toonhoogteverandering.
- **Pitch** −12 tot +12 halve tonen (stappen van 0,5) zonder
  tempoverandering.
- **Equalizer** met 5 banden (60 Hz, 230 Hz, 910 Hz, 3,6 kHz, 14 kHz),
  elk −12 tot +12 dB, plus presets Normaal, Bas+, Helder, Stem en Dans.
- **Volume** 0%–150% en een reset-knop voor alle instellingen.
- **Bibliotheek met twee mappen**: Origineel (nummers zoals ze waren) en
  Bewerkt (elke bewaarde versie apart, met labels zoals "Tempo 150%",
  "Pitch +4", "EQ Bas+", formaat, duur en datum). Per item: afspelen,
  opnieuw bewerken met de bewaarde instellingen, delen, titel aanpassen
  en verwijderen. Zoeken op titel/artiest/album.
- **Recent**: recent geopende muziek, met "Wis recente muziek" (wist
  alleen de lijst, geen bewaarde versies). Mappen kunnen ook in hun
  geheel worden leeggemaakt, altijd met bevestiging.
- **Exacte bestandsgrootte** zichtbaar bij het geopende nummer, per item
  in de bibliotheek en Recent, en vóór het bewaren als verwachte grootte
  (WAV exact berekend, MP3 als schatting met "ongeveer").
- **A/B-vergelijking** (origineel vs. bewerkt tijdens het luisteren),
  **fade-in/fade-out** bij export en de app onthoudt je laatste
  instellingen.
- **Export** met exact dezelfde audioketen (offline rendering):
  - WAV, 16-bit PCM stereo
  - MP3 via de meegeleverde LAME-encoder (LGPL), keuze 128/192/320 kbps
  - Normaliseren (luidste piek op 99%, max. +12 dB) aan/uit
  - Bij het bewaren: titel, artiest en album aanpassen (vooraf ingevuld
    uit het bestand) en een hoesfoto uit Foto's kiezen. De titel wordt
    de bestandsnaam. MP3 krijgt ID3v2-tags (titel/artiest/album/hoes),
    WAV krijgt titel/artiest/album in een LIST/INFO-chunk (een foto kan
    niet in WAV).
  - Na export: deelmenu, of terugvinden in Bestanden → Op mijn iPhone
    → Aman Muziek Editor → Export

Beveiligde muziek (Apple Music/Spotify) kan iOS niet als bestand laten
bewerken; eigen audiobestanden werken wel.

- Bundle ID: `com.aman.muziekeditor`
- Minimale iOS-versie: 17.0
- MP3-encoder: [BB9z/LAME-xcframework](https://github.com/BB9z/LAME-xcframework)
  (LAME 3.100, LGPL) als Swift Package

## De IPA bouwen via GitHub Actions

De workflow `.github/workflows/build-ipa.yml` bouwt op een macOS-runner
een **ongetekende** IPA en publiceert die als release `ipa-<nummer>`
en als artifact. Onderteken de IPA met je eigen betaalde Apple
Developer-account en installeer hem op je iPhone.

## Structuur

```
AmanMuziekEditor/
  AmanMuziekEditorApp.swift   App-opstart (SwiftUI)
  ContentView.swift           Nederlandstalige interface
  AudioEditorModel.swift      Afspelen, tempo/pitch/EQ/volume
  AudioExporter.swift         Offline export naar WAV en MP3 (LAME)
  AudioImporter.swift         Import/conversie van audio en video
  PhotoVideoPicker.swift      Video/hoesfoto kiezen uit Foto's
  MetadataWriter.swift        ID3-tags (MP3) en INFO-chunk (WAV)
  Library.swift               Bibliotheek: Origineel/Bewerkt/Recent
  LibraryView.swift           Bibliotheek-interface
  Info.plist                  App-instellingen
  Assets.xcassets/            App-icoon (1024×1024)
project.yml                   XcodeGen-projectdefinitie
.github/workflows/
  build-ipa.yml               GitHub Actions: bouwt de ongetekende IPA
```

@Aman 👑

<!-- diagnose -->
