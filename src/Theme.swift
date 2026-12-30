import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(airliftHex: hex))
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(airliftHex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(airliftHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Palette {
    static let ground = Color.adaptive(light: 0xFFFFFF, dark: 0x1B1917)
    static let surface = Color.adaptive(light: 0xF5F4F1, dark: 0x282522)
    static let ink = Color.adaptive(light: 0x161514, dark: 0xF5F2EE)
    static let inkMuted = Color.adaptive(light: 0x6A665F, dark: 0xA8A29A)
    static let icon = Color.adaptive(light: 0x6A665F, dark: 0xB3ACA3)
    static let line = Color.adaptive(light: 0xE4E1DB, dark: 0x37322E)
    static let accent = Color(hex: 0xB83D7A)
    static let accentBright = Color(hex: 0xBF4A85)
    static let accentSoft = Color.adaptive(light: 0xFAEBF4, dark: 0x3A1D2C)
    static let accentText = Color.adaptive(light: 0xB83D7A, dark: 0xE58BB0)
    static let onAccent = Color.white
    static let controlLine = Color.adaptive(light: 0x807B73, dark: 0x8D867D)
    static let secondaryGround = Color(hex: 0xFFFFFF)
    static let secondaryHover = Color(hex: 0xF5F4F1)
    static let secondaryInk = Color(hex: 0x161514)
    static let secondaryLine = Color(hex: 0xE4E1DB)
}

func speakerKindIconColor(kindSelected: Bool, rowSelected: Bool) -> Color {
    kindSelected && rowSelected ? Palette.accent : Palette.icon
}

enum FontRamp {
    static let title = Font.system(size: 22, weight: .heavy)

    static func body(_ weight: Font.Weight = .regular) -> Font {
        .system(size: 13, weight: weight)
    }

    static func caption(_ weight: Font.Weight = .regular) -> Font {
        .system(size: 12, weight: weight)
    }
}
