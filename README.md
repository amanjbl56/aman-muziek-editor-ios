# Aman Muziek Editor (iOS)

Amaŋs persoonlijke native muziekeditor voor iPhone (versie 1.0).
Volledig Nederlandstalige SwiftUI-app, donker thema.

## Functies (v1)

- Eigen muziek importeren uit Bestanden (MP3, WAV, M4A/AAC, FLAC voor
  zover iOS dat ondersteunt). Het bestand wordt naar de app gekopieerd.
- Afspelen/pauzeren, voortgangsbalk met scrubben, ±10 seconden,
  tijdweergave, live meeluisteren terwijl je schuifjes beweegt.
- **Tempo** 50%–200% zonder toonhoogteverandering.
- **Pitch** −12 tot +12 halve tonen (stappen van 0,5) zonder
  tempoverandering.
- **Equalizer** met 5 banden (60 Hz, 230 Hz, 910 Hz, 3,6 kHz, 14 kHz),
  elk −12 tot +12 dB, plus presets Normaal, Bas+, Helder, Stem en Dans.
- **Volume** 0%–150% en een reset-knop voor alle instellingen.
- **Export** met exact dezelfde audioketen (offline rendering):
  - WAV, 16-bit PCM stereo
  - MP3 via de meegeleverde LAME-encoder (LGPL), keuze 128/192/320 kbps
  - Normaliseren (luidste piek op 99%, max. +12 dB) aan/uit
  - Bestandsnaam: `<origineel>-bewerkt.wav` / `.mp3`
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
  Info.plist                  App-instellingen
  Assets.xcassets/            App-icoon (1024×1024)
project.yml                   XcodeGen-projectdefinitie
.github/workflows/
  build-ipa.yml               GitHub Actions: bouwt de ongetekende IPA
```

@Aman 👑
