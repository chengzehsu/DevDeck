import DevDeckCore
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// 安靜的深灰玻璃：中性底、扁平圓角、少量藍紫資料色。反派個性只留在吉祥物和台詞。
enum Theme {
    static let abyss      = Color(hex: 0x2C2C2E)
    static let glassTint  = Color(hex: 0x28282A, opacity: 0.84)
    static let inset      = Color(hex: 0x1C1C1E, opacity: 0.88)
    static let card       = Color(hex: 0xFFFFFF, opacity: 0.045)
    static let rowHover   = Color(hex: 0xFFFFFF, opacity: 0.085)
    static let hairline   = Color(hex: 0xFFFFFF, opacity: 0.09)
    static let text       = Color(hex: 0xF5F5F7)
    static let textSub    = Color(hex: 0xF5F5F7, opacity: 0.72)
    static let textMuted  = Color(hex: 0xF5F5F7, opacity: 0.54)
    static let track      = Color(hex: 0xFFFFFF, opacity: 0.09)

    // 只給吉祥物和 App 圖示
    static let brand      = Color(hex: 0xE07A52)

    // 資料色：藍是主要的量，紫是第二組
    static let live       = Color(hex: 0x3D8BFF)
    static let second     = Color(hex: 0x9A6BFF)

    // 狀態色一定配圖示或文字
    static let ok         = Color(hex: 0x45C98A)
    static let warning    = Color(hex: 0xFFC043)
    static let critical   = Color(hex: 0xFF5A65)

    // 圖表分類色，順序固定
    static let ember  = Color(hex: 0xE8612D)
    static let violet = Color(hex: 0x7D6BF2)
    static let teal   = Color(hex: 0x00A58A)
    static let gold   = Color(hex: 0xC99200)

    /// 正常時用資料色，只有要注意時才換成狀態色
    static func color(_ level: QuotaLevel, normal: Color = live) -> Color {
        switch level {
        case .ok: normal
        case .warning: warning
        case .critical: critical
        }
    }

    static func severity(_ percent: Double) -> Color {
        percent >= 90 ? critical : percent >= 70 ? warning : ok
    }

    static func family(_ f: ModelFamily) -> Color {
        switch f {
        case .opus: ember
        case .sonnet: violet
        case .haiku: teal
        case .fable: gold
        case .other: textMuted
        }
    }

    /// 數字用系統字、等寬數字
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight == .heavy ? .semibold : weight).monospacedDigit()
    }

    // 同心圓角：面板 22 = 卡片 14 + 外距 8
    static let width: CGFloat = 380
    static let outer: CGFloat = 8
    static let panelRadius: CGFloat = 22
    static let cardRadius: CGFloat = 14
    static let rowRadius: CGFloat = 10
}
