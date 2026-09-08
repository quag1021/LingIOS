import SwiftUI

enum LingTheme {
    static let paper = Color(red: 245 / 255, green: 243 / 255, blue: 240 / 255)
    static let ink = Color(red: 35 / 255, green: 32 / 255, blue: 30 / 255)
    static let bodyInk = Color(red: 61 / 255, green: 57 / 255, blue: 54 / 255)
    static let muted = Color(red: 116 / 255, green: 110 / 255, blue: 105 / 255)
    static let hairline = Color(red: 215 / 255, green: 210 / 255, blue: 204 / 255)
    static let accent = Color(red: 7 / 255, green: 128 / 255, blue: 166 / 255)
    /// Light blue used only for the breathing recording indicator.
    static let breath = Color(red: 122 / 255, green: 190 / 255, blue: 226 / 255)
}

extension View {
    func lingPage() -> some View {
        self
            .foregroundStyle(LingTheme.ink)
            .background(LingTheme.paper.ignoresSafeArea())
            .tint(LingTheme.accent)
    }
}
