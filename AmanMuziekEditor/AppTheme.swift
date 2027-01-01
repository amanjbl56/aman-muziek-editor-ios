import SwiftUI

/// Kleurthema voor de hele app. Elk thema heeft een accentkleur,
/// een tweede kleur voor verlopen en zachte achtergrondkleuren
/// voor dag en nacht. Alle kleuren zijn vast (statische gradiënt),
/// dus thema's kosten geen frames.
struct AppTheme: Identifiable {
    let id: String
    let name: String
    let accent: Color
    let accentDark: Color
    let secondary: Color
    let secondaryDark: Color
    let backgroundTopLight: Color
    let backgroundBottomLight: Color
    let backgroundTopDark: Color
    let backgroundBottomDark: Color
    /// Tekstkleur op een gevulde accentknop/pil.
    let onAccent: Color

    func accentColor(dark: Bool) -> Color { dark ? accentDark : accent }
    func secondaryColor(dark: Bool) -> Color { dark ? secondaryDark : secondary }
    func backgroundColors(dark: Bool) -> [Color] {
        dark
            ? [backgroundTopDark, backgroundBottomDark]
            : [backgroundTopLight, backgroundBottomLight]
    }
    /// Staaltjes voor de themakaart in Instellingen.
    var swatches: [Color] { [accent, secondary, backgroundBottomLight] }
}

enum AppThemes {
    static let all: [AppTheme] = [
        AppTheme(
            id: "oceaan", name: "Oceaan",
            accent: Color(red: 0.00, green: 0.55, blue: 0.65),
            accentDark: Color(red: 0.20, green: 0.80, blue: 0.88),
            secondary: Color(red: 0.05, green: 0.35, blue: 0.85),
            secondaryDark: Color(red: 0.35, green: 0.60, blue: 1.00),
            backgroundTopLight: Color(red: 0.92, green: 0.98, blue: 1.00),
            backgroundBottomLight: Color(red: 0.78, green: 0.92, blue: 0.97),
            backgroundTopDark: Color(red: 0.01, green: 0.10, blue: 0.16),
            backgroundBottomDark: Color(red: 0.00, green: 0.04, blue: 0.08),
            onAccent: .white
        ),
        AppTheme(
            id: "zonsondergang", name: "Zonsondergang",
            accent: Color(red: 0.95, green: 0.42, blue: 0.10),
            accentDark: Color(red: 1.00, green: 0.60, blue: 0.25),
            secondary: Color(red: 0.90, green: 0.20, blue: 0.45),
            secondaryDark: Color(red: 1.00, green: 0.45, blue: 0.65),
            backgroundTopLight: Color(red: 1.00, green: 0.96, blue: 0.90),
            backgroundBottomLight: Color(red: 1.00, green: 0.86, blue: 0.78),
            backgroundTopDark: Color(red: 0.16, green: 0.05, blue: 0.08),
            backgroundBottomDark: Color(red: 0.07, green: 0.02, blue: 0.04),
            onAccent: .white
        ),
        AppTheme(
            id: "paars", name: "Paars",
            accent: Color(red: 0.48, green: 0.22, blue: 0.85),
            accentDark: Color(red: 0.70, green: 0.50, blue: 1.00),
            secondary: Color(red: 0.85, green: 0.25, blue: 0.75),
            secondaryDark: Color(red: 1.00, green: 0.50, blue: 0.90),
            backgroundTopLight: Color(red: 0.97, green: 0.94, blue: 1.00),
            backgroundBottomLight: Color(red: 0.88, green: 0.82, blue: 0.98),
            backgroundTopDark: Color(red: 0.10, green: 0.04, blue: 0.20),
            backgroundBottomDark: Color(red: 0.04, green: 0.01, blue: 0.09),
            onAccent: .white
        ),
        AppTheme(
            id: "smaragd", name: "Smaragd",
            accent: Color(red: 0.00, green: 0.62, blue: 0.38),
            accentDark: Color(red: 0.25, green: 0.90, blue: 0.60),
            secondary: Color(red: 0.00, green: 0.55, blue: 0.60),
            secondaryDark: Color(red: 0.25, green: 0.85, blue: 0.85),
            backgroundTopLight: Color(red: 0.92, green: 1.00, blue: 0.95),
            backgroundBottomLight: Color(red: 0.80, green: 0.95, blue: 0.86),
            backgroundTopDark: Color(red: 0.01, green: 0.13, blue: 0.08),
            backgroundBottomDark: Color(red: 0.00, green: 0.05, blue: 0.03),
            onAccent: .white
        ),
        AppTheme(
            id: "goud", name: "Goud",
            accent: Color(red: 0.78, green: 0.55, blue: 0.05),
            accentDark: Color(red: 1.00, green: 0.78, blue: 0.30),
            secondary: Color(red: 0.60, green: 0.35, blue: 0.12),
            secondaryDark: Color(red: 0.90, green: 0.60, blue: 0.35),
            backgroundTopLight: Color(red: 1.00, green: 0.98, blue: 0.90),
            backgroundBottomLight: Color(red: 0.98, green: 0.90, blue: 0.74),
            backgroundTopDark: Color(red: 0.15, green: 0.10, blue: 0.02),
            backgroundBottomDark: Color(red: 0.06, green: 0.04, blue: 0.01),
            onAccent: .white
        ),
        AppTheme(
            id: "roze", name: "Roze",
            accent: Color(red: 0.92, green: 0.25, blue: 0.55),
            accentDark: Color(red: 1.00, green: 0.55, blue: 0.75),
            secondary: Color(red: 0.65, green: 0.30, blue: 0.90),
            secondaryDark: Color(red: 0.85, green: 0.55, blue: 1.00),
            backgroundTopLight: Color(red: 1.00, green: 0.94, blue: 0.97),
            backgroundBottomLight: Color(red: 1.00, green: 0.84, blue: 0.90),
            backgroundTopDark: Color(red: 0.17, green: 0.04, blue: 0.11),
            backgroundBottomDark: Color(red: 0.07, green: 0.01, blue: 0.05),
            onAccent: .white
        ),
        AppTheme(
            id: "witZwart", name: "Wit & Zwart",
            accent: Color.black,
            accentDark: Color.white,
            secondary: Color(white: 0.45),
            secondaryDark: Color(white: 0.65),
            backgroundTopLight: Color.white,
            backgroundBottomLight: Color(white: 0.93),
            backgroundTopDark: Color.black,
            backgroundBottomDark: Color(white: 0.10),
            onAccent: Color(red: 0.5, green: 0.5, blue: 0.5)
        )
    ]

    static let defaultID = "oceaan"

    static func theme(id: String) -> AppTheme {
        all.first { $0.id == id } ?? all[0]
    }
}

/// Het actieve thema + kleursterkte (0,6 zacht … 1,4 fel), via de
/// SwiftUI-environment door de hele app gedeeld.
struct ThemeEnvironment {
    var theme: AppTheme
    var intensity: Double

    func accent(dark: Bool) -> Color { theme.accentColor(dark: dark) }
    func secondary(dark: Bool) -> Color { theme.secondaryColor(dark: dark) }
    /// Tekst op accent: wit, behalve bij Wit & Zwart in nacht (wit
    /// accent) waar zwart leesbaar is.
    func onAccent(dark: Bool) -> Color {
        theme.id == "witZwart" ? (dark ? .black : .white) : theme.onAccent
    }
}

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue = ThemeEnvironment(
        theme: AppThemes.theme(id: AppThemes.defaultID), intensity: 1.0
    )
}

extension EnvironmentValues {
    var appTheme: ThemeEnvironment {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
