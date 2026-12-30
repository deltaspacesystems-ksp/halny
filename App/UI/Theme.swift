import SwiftTerm
import SwiftUI
import UIKit

struct TerminalTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let background: UInt32
    let foreground: UInt32
    let accent: UInt32
    let ansi: [UInt32]

    static let all: [TerminalTheme] = [
        TerminalTheme(id: "halny", name: "Halny", background: 0x0B1020, foreground: 0xDCE6F5, accent: 0x5AD7E6, ansi: [
            0x1B2338, 0xFF6B7F, 0x7EE2A8, 0xF5C97A, 0x7AA8FF, 0xC79BFF, 0x5AD7E6, 0xC9D4E8,
            0x55617D, 0xFF8FA0, 0xA0F0C2, 0xFFDDA0, 0xA3C3FF, 0xDDBEFF, 0x8CEAF5, 0xFFFFFF]),
        TerminalTheme(id: "granit", name: "Granit", background: 0x000000, foreground: 0xE6E6E6, accent: 0xFFB454, ansi: [
            0x1C1C1C, 0xF07178, 0xAAD94C, 0xFFB454, 0x59C2FF, 0xD2A6FF, 0x95E6CB, 0xC7C7C7,
            0x686868, 0xFF8F95, 0xC2E97A, 0xFFCB85, 0x8AD4FF, 0xE0C2FF, 0xB8F2DF, 0xFFFFFF]),
        TerminalTheme(id: "zorza", name: "Zorza", background: 0x1A1026, foreground: 0xEEE4FA, accent: 0xFF7AC6, ansi: [
            0x2C1D3F, 0xFF5C8A, 0x6FE3B4, 0xFFD479, 0x8E9BFF, 0xFF7AC6, 0x7ADFFF, 0xD9CCE8,
            0x6E5A87, 0xFF86A8, 0x9BF0CD, 0xFFE3A8, 0xB3BCFF, 0xFFA5D8, 0xA8EAFF, 0xFFFFFF]),
        TerminalTheme(id: "snieg", name: "Śnieg", background: 0xF7F9FC, foreground: 0x1F2A3D, accent: 0x0A6FB8, ansi: [
            0x1F2A3D, 0xC62F45, 0x1E7F4F, 0x946200, 0x1F5FD0, 0x8A3FC0, 0x007C8A, 0x6A7485,
            0x4A5568, 0xD6455A, 0x23935B, 0xA87000, 0x3873E0, 0x9C55D0, 0x00909F, 0x2B3648]),
    ]

    var isLight: Bool { id == "snieg" }
    var backgroundColor: SwiftUI.Color { SwiftUI.Color(uiColor: Self.ui(background)) }
    var accentColor: SwiftUI.Color { SwiftUI.Color(uiColor: Self.ui(accent)) }

    static func ui(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    @MainActor
    func apply(to view: TerminalView, fontSize: Double) {
        view.installColors(ansi.map {
            SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257)
        })
        view.nativeBackgroundColor = Self.ui(background)
        view.nativeForegroundColor = Self.ui(foreground)
        view.layer.backgroundColor = Self.ui(background).cgColor
        view.caretColor = Self.ui(accent)
        view.keyboardAppearance = isLight ? .light : .dark
        if view.font.pointSize != fontSize {
            view.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        }
    }
}
