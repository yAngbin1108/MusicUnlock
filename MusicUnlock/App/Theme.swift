import SwiftUI

enum Theme {
    static let bg = Color(hex: 0x07090F)
    static let panel = Color.white.opacity(0.055)
    static let panelStrong = Color(hex: 0x10141F)
    static let line = Color.white.opacity(0.10)
    static let text = Color(hex: 0xEEF2FA)
    static let dim = Color(hex: 0x8A93A6)
    static let accent = Color(hex: 0x7C5CFF)
    static let accent2 = Color(hex: 0x2DD4FF)
    static let ok = Color(hex: 0x34D399)
    static let warn = Color(hex: 0xFBBF24)
    static let err = Color(hex: 0xFB5A5A)
    static let netease = Color(hex: 0xFF6B6B)
    static let qq = Color(hex: 0x31C27C)
    static let kugou = Color(hex: 0x4D9FFF)
    static let kuwo = Color(hex: 0xFFB020)
    static let grad = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: 1.0)
    }
}

func sourceColor(_ source: String) -> Color {
    if source.hasPrefix("ncm") { return Theme.netease }
    if source.hasPrefix("qmc") { return Theme.qq }
    if source.hasPrefix("kgm") { return Theme.kugou }
    if source.hasPrefix("kwm") { return Theme.kuwo }
    return Theme.accent
}

func sourceLabel(_ source: String) -> String {
    if source.hasPrefix("ncm") { return "网易云" }
    if source.hasPrefix("qmc-v1") { return "QQ音乐 v1" }
    if source.hasPrefix("qmc-v2") { return "QQ音乐 v2" }
    if source.hasPrefix("kgm") { return "酷狗" }
    if source.hasPrefix("kwm") { return "酷我" }
    return "未知"
}
