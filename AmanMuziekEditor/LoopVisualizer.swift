import Foundation
import SwiftUI

/// Echt audioniveau voor de muziek-loop: een tap op de main mixer
/// meet alleen het RMS-niveau (geen FFT), gladgestreken en met een
/// lock bewaard. De visualisatie leest dit per frame; er gaat niets
/// via @Published, dus de rest van de app ververst niet mee.
final class AudioLevelMeter {
    static let shared = AudioLevelMeter()
    private let lock = NSLock()
    private var level: Double = 0

    func update(rms: Double) {
        let normalized = min(1, max(0, rms * 3.5))
        lock.lock()
        // Snel omhoog, rustig omlaag: vloeiend zonder schokken.
        level = normalized > level ? normalized : level * 0.88 + normalized * 0.12
        lock.unlock()
    }

    var current: Double {
        lock.lock()
        defer { lock.unlock() }
        return level
    }
}

/// De verschillende muziek-loop modes. Eén keuze geldt voor
/// Bewerken én Player (Instellingen → Muziek-loop).
enum LoopMode: String, CaseIterable, Identifiable {
    case golven
    case balken
    case cirkel
    case spectrum
    case deeltjes
    case puls
    case spiegel
    case sterren
    case uit

    var id: String { rawValue }

    var name: String {
        switch self {
        case .golven: return "Golven"
        case .balken: return "Balken"
        case .cirkel: return "Cirkel"
        case .spectrum: return "Spectrum"
        case .deeltjes: return "Deeltjes"
        case .puls: return "Puls"
        case .spiegel: return "Spiegel"
        case .sterren: return "Sterrenregen"
        case .uit: return "Uit"
        }
    }

    var icon: String {
        switch self {
        case .golven: return "waveform.path"
        case .balken: return "chart.bar.fill"
        case .cirkel: return "circle.dotted"
        case .spectrum: return "waveform"
        case .deeltjes: return "sparkles"
        case .puls: return "waveform.path.ecg"
        case .spiegel: return "arrow.up.and.down"
        case .sterren: return "star.fill"
        case .uit: return "eye.slash"
        }
    }
}

/// Prachtige geanimeerde muziek-visualisatie in de themakleuren.
/// Eén Canvas per frame, alleen animeren tijdens het spelen (en
/// niet bij "Animaties verminderen"); pauze = rustig stilstaand
/// beeld. Reageert op het echte audioniveau via AudioLevelMeter.
struct LoopVisualizerView: View {
    let mode: LoopMode
    let isPlaying: Bool
    /// Voorbeeld in Instellingen: vast mooi moment, geen animatie.
    var preview: Bool = false

    @AppStorage("animatiesVerminderen") private var reduceAnimations = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var themeEnv

    var body: some View {
        if mode == .uit {
            EmptyView()
        } else if isPlaying && !reduceAnimations && !preview {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                canvas(time: timeline.date.timeIntervalSinceReferenceDate,
                       level: AudioLevelMeter.shared.current)
            }
        } else {
            canvas(time: preview ? 2.4 : 0.8,
                   level: preview ? 0.65 : 0.18)
        }
    }

    private func canvas(time: Double, level: Double) -> some View {
        let dark = colorScheme == .dark
        let accent = themeEnv.accent(dark: dark)
        let secondary = themeEnv.secondary(dark: dark)
        return Canvas { context, size in
            // Donkere, zachte achtergrond zodat de lijnen gloeien.
            let background = Path(roundedRect: CGRect(origin: .zero, size: size),
                                  cornerRadius: preview ? 10 : 16)
            context.fill(background, with: .linearGradient(
                Gradient(colors: [
                    themeEnv.theme.backgroundTopDark.opacity(dark ? 1 : 0.92),
                    themeEnv.theme.backgroundBottomDark.opacity(dark ? 1 : 0.92)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            ))
            context.clip(to: background)
            LoopDrawing.draw(context: &context, size: size, mode: mode,
                             time: time, level: level,
                             accent: accent, secondary: secondary)
        }
        .accessibilityHidden(true)
    }
}

/// Alle tekenwerk: pure wiskunde op tijd + niveau, geen blur of
/// schaduw per lijn (alleen doorzichtigheid), dus goedkoop.
enum LoopDrawing {
    static func draw(context: inout GraphicsContext, size: CGSize,
                     mode: LoopMode, time t: Double, level: Double,
                     accent: Color, secondary: Color) {
        let amp = 0.22 + 0.78 * min(1, max(0, level))
        switch mode {
        case .golven: waves(&context, size, t, amp, accent, secondary)
        case .balken: bars(&context, size, t, amp, accent, secondary)
        case .cirkel: circle(&context, size, t, amp, accent, secondary)
        case .spectrum: spectrum(&context, size, t, amp, accent, secondary)
        case .deeltjes: particles(&context, size, t, amp, accent, secondary)
        case .puls: pulse(&context, size, t, amp, accent, secondary)
        case .spiegel: mirror(&context, size, t, amp, accent, secondary)
        case .sterren: stars(&context, size, t, amp, accent, secondary)
        case .uit: break
        }
    }

    /// Vaste pseudo-willekeur per index (stabiel tussen frames).
    private static func pseudo(_ index: Int, _ salt: Double) -> Double {
        let value = sin(Double(index) * 12.9898 + salt * 78.233) * 43758.5453
        return value - floor(value)
    }

    private static func color(_ index: Int, _ accent: Color, _ secondary: Color) -> Color {
        index % 3 == 2 ? secondary : accent
    }

    /// Veel dunne gloeiende golflijnen die door elkaar lopen,
    /// zoals het referentiebeeld.
    private static func waves(_ context: inout GraphicsContext, _ size: CGSize,
                              _ t: Double, _ amp: Double,
                              _ accent: Color, _ secondary: Color) {
        let lines = 16
        for line in 0..<lines {
            let phase = Double(line) * 0.55
            let heightFactor: Double = (0.10 + 0.30 * amp) * (0.55 + 0.45 * sin(phase))
            let height: CGFloat = size.height * CGFloat(heightFactor)
            var path = Path()
            let steps = 48
            for step in 0...steps {
                let x = size.width * CGFloat(step) / CGFloat(steps)
                let fraction = Double(step) / Double(steps)
                let envelope = sin(fraction * Double.pi)
                let waveValue: Double = sin(fraction * 6.5 + t * 1.6 + phase)
                    + 0.5 * sin(fraction * 11 - t * 1.1 + phase * 2)
                let y: CGFloat = size.height / 2
                    + CGFloat(waveValue) * height * CGFloat(envelope)
                if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            let alpha = 0.16 + 0.55 * (Double(line) / Double(lines))
            context.stroke(path, with: .color(color(line, accent, secondary).opacity(alpha)),
                           lineWidth: 1.3)
        }
    }

    /// Equalizer-balken onderaan.
    private static func bars(_ context: inout GraphicsContext, _ size: CGSize,
                             _ t: Double, _ amp: Double,
                             _ accent: Color, _ secondary: Color) {
        let count = 28
        let spacing: CGFloat = 3
        let barWidth = max(2, (size.width - spacing * CGFloat(count + 1)) / CGFloat(count))
        for index in 0..<count {
            let wave = 0.5 + 0.5 * sin(t * 3.2 + Double(index) * 0.65)
            let wave2 = 0.5 + 0.5 * sin(t * 5.1 - Double(index) * 1.15)
            let heightFactor: Double = 0.08 + 0.82 * amp * (0.35 + 0.65 * wave * wave2)
            let height: CGFloat = size.height * CGFloat(heightFactor)
            let x = spacing + CGFloat(index) * (barWidth + spacing)
            let rect = CGRect(x: x, y: size.height - height - 6,
                              width: barWidth, height: height)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                         with: .linearGradient(
                            Gradient(colors: [secondary, accent]),
                            startPoint: CGPoint(x: x, y: size.height),
                            endPoint: CGPoint(x: x, y: size.height - height)))
        }
    }

    /// Pulserende ringen met lichtpuntjes eromheen.
    private static func circle(_ context: inout GraphicsContext, _ size: CGSize,
                               _ t: Double, _ amp: Double,
                               _ accent: Color, _ secondary: Color) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let maxRadius = min(size.width, size.height) / 2 - 6
        for ring in 0..<5 {
            let fraction = Double(ring) / 5
            let pulse = 0.82 + 0.18 * sin(t * 2.4 - fraction * 4) * amp
            let radiusFactor: Double = (0.25 + 0.75 * fraction) * pulse
            let radius: CGFloat = maxRadius * CGFloat(radiusFactor)
            let rect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: rect),
                           with: .color(color(ring, accent, secondary)
                               .opacity(0.25 + 0.6 * (1 - fraction))),
                           lineWidth: 2)
        }
        for index in 0..<36 {
            let angle = Double(index) / 36 * 2 * Double.pi + t * 0.5
            let dotFactor: Double = 0.72 + 0.28 * amp
                * (0.5 + 0.5 * sin(t * 4 + Double(index) * 1.3))
            let radius: CGFloat = maxRadius * CGFloat(dotFactor)
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius,
                                y: center.y + CGFloat(sin(angle)) * radius)
            let dot: CGFloat = 2.2 + 2.4 * CGFloat(amp) * CGFloat(pseudo(index, 3))
            context.fill(Path(ellipseIn: CGRect(x: point.x - dot / 2, y: point.y - dot / 2,
                                                width: dot, height: dot)),
                         with: .color(color(index, accent, secondary).opacity(0.85)))
        }
        let core = maxRadius * CGFloat(0.16 + 0.14 * amp)
        context.fill(Path(ellipseIn: CGRect(x: center.x - core, y: center.y - core,
                                            width: core * 2, height: core * 2)),
                     with: .color(accent.opacity(0.9)))
    }

    /// Vloeiende frequentieberg met vulling.
    private static func spectrum(_ context: inout GraphicsContext, _ size: CGSize,
                                 _ t: Double, _ amp: Double,
                                 _ accent: Color, _ secondary: Color) {
        for layer in 0..<3 {
            var path = Path()
            let steps = 56
            let base = size.height - 4
            path.move(to: CGPoint(x: 0, y: base))
            for step in 0...steps {
                let fraction = Double(step) / Double(steps)
                let x = size.width * CGFloat(fraction)
                let shape = pow(sin(fraction * Double.pi), 0.7)
                let ripple = 0.55 + 0.45 * sin(fraction * 14 + t * (2.2 + Double(layer))
                                               + Double(layer) * 2)
                let heightFactor: Double = 0.75 * amp * shape * ripple
                    * (1 - Double(layer) * 0.22)
                let height: CGFloat = size.height * CGFloat(heightFactor)
                path.addLine(to: CGPoint(x: x, y: base - height))
            }
            path.addLine(to: CGPoint(x: size.width, y: base))
            path.closeSubpath()
            context.fill(path, with: .color(color(layer, accent, secondary)
                .opacity(0.20 + 0.18 * Double(2 - layer))))
            context.stroke(path, with: .color(color(layer, accent, secondary).opacity(0.8)),
                           lineWidth: 1.4)
        }
    }

    /// Zwevende lichtpuntjes die op het niveau dansen.
    private static func particles(_ context: inout GraphicsContext, _ size: CGSize,
                                  _ t: Double, _ amp: Double,
                                  _ accent: Color, _ secondary: Color) {
        for index in 0..<70 {
            let seedX = pseudo(index, 1)
            let seedY = pseudo(index, 2)
            let speed = 0.03 + 0.07 * pseudo(index, 4)
            var yFraction = seedY - (t * speed).truncatingRemainder(dividingBy: 1)
            if yFraction < 0 { yFraction += 1 }
            let sway = sin(t * (0.8 + pseudo(index, 5)) + Double(index)) * 10 * amp
            let x = CGFloat(seedX) * size.width + CGFloat(sway)
            let y = CGFloat(yFraction) * size.height
            let radius = CGFloat(1.2 + 3.2 * amp * pseudo(index, 6))
            let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 3 + Double(index) * 2.1))
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                                width: radius * 2, height: radius * 2)),
                         with: .color(color(index, accent, secondary).opacity(twinkle)))
        }
    }

    /// Hartslag-lijn die over het scherm loopt.
    private static func pulse(_ context: inout GraphicsContext, _ size: CGSize,
                              _ t: Double, _ amp: Double,
                              _ accent: Color, _ secondary: Color) {
        for layer in 0..<2 {
            var path = Path()
            let steps = 90
            for step in 0...steps {
                let fraction = Double(step) / Double(steps)
                let x = size.width * CGFloat(fraction)
                let phase = (fraction * 3 - t * 0.55 + Double(layer) * 0.5)
                    .truncatingRemainder(dividingBy: 1)
                let p = phase < 0 ? phase + 1 : phase
                var value = 0.06 * sin(fraction * 40 + t * 6)
                if p > 0.42 && p < 0.50 {
                    value += sin((p - 0.42) / 0.08 * Double.pi) * 0.85
                } else if p >= 0.50 && p < 0.56 {
                    value -= sin((p - 0.50) / 0.06 * Double.pi) * 0.35
                }
                let y = size.height / 2 - CGFloat(value * amp) * size.height * 0.42
                if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path,
                           with: .color((layer == 0 ? accent : secondary)
                               .opacity(layer == 0 ? 0.95 : 0.4)),
                           style: StrokeStyle(lineWidth: layer == 0 ? 2.4 : 1.4,
                                              lineCap: .round, lineJoin: .round))
        }
    }

    /// Golf gespiegeld boven en onder het midden.
    private static func mirror(_ context: inout GraphicsContext, _ size: CGSize,
                               _ t: Double, _ amp: Double,
                               _ accent: Color, _ secondary: Color) {
        let count = 36
        let spacing: CGFloat = 2.5
        let barWidth = max(2, (size.width - spacing * CGFloat(count + 1)) / CGFloat(count))
        let middle = size.height / 2
        for index in 0..<count {
            let wave = 0.5 + 0.5 * sin(t * 3.6 + Double(index) * 0.55)
            let wave2 = 0.5 + 0.5 * sin(t * 6.0 - Double(index) * 1.4)
            let halfFactor: Double = 0.10 + 0.90 * amp * (0.3 + 0.7 * wave * wave2)
            let half: CGFloat = (size.height / 2 - 6) * CGFloat(halfFactor)
            let x = spacing + CGFloat(index) * (barWidth + spacing)
            let rect = CGRect(x: x, y: middle - half, width: barWidth, height: half * 2)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                         with: .linearGradient(
                            Gradient(colors: [secondary, accent, secondary]),
                            startPoint: CGPoint(x: x, y: middle - half),
                            endPoint: CGPoint(x: x, y: middle + half)))
        }
    }

    /// Sterrenregen: vallende lichtstreepjes.
    private static func stars(_ context: inout GraphicsContext, _ size: CGSize,
                              _ t: Double, _ amp: Double,
                              _ accent: Color, _ secondary: Color) {
        for index in 0..<55 {
            let seedX = pseudo(index, 7)
            let seedY = pseudo(index, 8)
            let speed = 0.10 + 0.22 * pseudo(index, 9) * (0.5 + amp)
            var yFraction = seedY + (t * speed).truncatingRemainder(dividingBy: 1)
            if yFraction > 1 { yFraction -= 1 }
            let x = CGFloat(seedX) * size.width
                + CGFloat(sin(t + Double(index)) * 4)
            let y = CGFloat(yFraction) * size.height
            let length = CGFloat(6 + 22 * amp * pseudo(index, 10))
            var path = Path()
            path.move(to: CGPoint(x: x, y: y - length))
            path.addLine(to: CGPoint(x: x, y: y))
            context.stroke(path,
                           with: .color(color(index, accent, secondary)
                               .opacity(0.25 + 0.65 * pseudo(index, 11))),
                           style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            let dot: CGFloat = 2.4
            context.fill(Path(ellipseIn: CGRect(x: x - dot / 2, y: y - dot / 2,
                                                width: dot, height: dot)),
                         with: .color(.white.opacity(0.9)))
        }
    }
}
