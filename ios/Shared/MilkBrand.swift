import SwiftUI
import UIKit

// The app, widgets and Live Activities use the same day and night colours.
// Keep the bright cheek colour decorative. Berry is its higher-contrast text equivalent.
extension Color {
    static let milkBackground = milkColor(0xFFFAEF, 0x191325)
    static let milkSurface = milkColor(0xFFFEFA, 0x251D35)
    static let milkInk = milkColor(0x300958, 0xFFF6E4)
    static let milkSecondary = milkColor(0x625470, 0xCEC2DC)
    static let milkPurple = milkColor(0x562499, 0xD1B1FF)
    static let milkBerry = milkColor(0xA3284A, 0xFFABA8)
    static let milkCoral = milkColor(0xFE7174, 0xFF9690)
    static let milkBlush = milkColor(0xFFE5DF, 0x462438)
    static let milkTint = milkColor(0xF1E9FF, 0x36284D)
    static let milkButter = milkColor(0xFFF49A, 0x392955)

    private static func milkColor(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}

struct MilkDrop: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(decorative: "MilkMascot")
            .renderingMode(.original)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(Circle())
            .brightness(scheme == .dark ? -0.22 : 0)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
