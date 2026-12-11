import AppKit
import DevDeckCore
import SwiftUI

struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textMuted)
    }
}

struct Note: View {
    let icon: String
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            Text(text).font(.system(size: 11)).foregroundStyle(Theme.textSub).lineLimit(1)
        }
    }
}

/// 額度進度條。細白刻度是這個視窗的時間走到哪裡：填色超過刻度＝用得比時間快。
struct QuotaMeter: View {
    let used: Double
    let elapsed: Double?
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if used > 0 {
                    Capsule().fill(color).frame(width: max(8, w * min(100, used) / 100))
                }
            }
            .frame(height: 8)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if let elapsed {
                    Capsule().fill(Theme.textSub)
                        .frame(width: 2, height: 14)
                        .offset(x: min(w - 2, max(0, w * elapsed - 1)))
                }
            }
        }
        .frame(height: 14)
    }
}

/// 一個整體切成幾段，段與段之間留 2px
struct SegmentedBar: View {
    struct Part { var value: Double; var color: Color; var name: String }
    let parts: [Part]
    let total: Double

    var body: some View {
        GeometryReader { geo in
            let usable = geo.size.width - CGFloat(parts.count) * 2
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle().fill(part.color)
                        .frame(width: max(0, usable * part.value / max(total, 1)))
                        .help("\(part.name) \(Format.bytes(UInt64(max(0, part.value))))")
                }
                Rectangle().fill(Theme.track)
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
    }
}

/// 沒有座標軸的走勢線；最後一點是現在
struct Sparkline: View {
    let values: [Double]
    var ceiling: Double? = nil
    var color: Color = Theme.textSub

    var body: some View {
        GeometryReader { geo in
            let top = ceiling ?? max(values.max() ?? 1, 1)
            let step = (geo.size.width - 4) / CGFloat(max(values.count - 1, 1))
            let height = { (v: Double) in (geo.size.height - 6) * (1 - min(1, v / top)) + 3 }
            let points = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: height($0.element)) }
            ZStack {
                // 這段時間的最高點
                if let peak = values.max(), points.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: height(peak)))
                        p.addLine(to: CGPoint(x: geo.size.width, y: height(peak)))
                    }
                    .stroke(Theme.textMuted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                Path { p in
                    guard let first = points.first, let last = points.last else { return }
                    p.move(to: CGPoint(x: first.x, y: geo.size.height))
                    points.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                }
                .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: first)
                    points.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(color).frame(width: 6, height: 6).position(last)
                }
            }
        }
    }
}

struct CoreBars: View {
    let cores: [Double]
    let efficiency: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // 沒有省電核心的晶片只畫一組
            if efficiency > 0 { group(Array(cores.prefix(efficiency)), "省電") }
            group(Array(cores.dropFirst(efficiency)), efficiency > 0 ? "效能" : "核心")
        }
    }

    private func group(_ values: [Double], _ name: String) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(Theme.live.opacity(0.18))
                        Rectangle().fill(Theme.live).frame(height: max(1, 26 * v / 100))
                    }
                    .frame(width: CoreLayout.barWidth(count: cores.count), height: 26)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5))
                    .help("\(name)核心 \(i + 1)：\(Int(v.rounded()))%")
                }
            }
            Text(name).font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
        }
    }
}

/// 每天一根、依模型堆疊
struct TokenBars: View {
    let days: [DayTokens]
    @Binding var hovered: Date?

    var body: some View {
        let top = max(days.map(\.total).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(days, id: \.day) { day in
                VStack(spacing: 4) {
                    VStack(spacing: 2) {
                        ForEach(ModelFamily.allCases.reversed().filter { (day.output[$0] ?? 0) > 0 }, id: \.self) { f in
                            Rectangle().fill(Theme.family(f))
                                .frame(height: max(1.5, 40 * CGFloat(day.output[f] ?? 0) / CGFloat(top)))
                        }
                    }
                    .frame(width: 22)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    // 只標最高那根，其他靠相對高度讀
                    .overlay(alignment: .top) {
                        if day.total == top && day.total > 0 {
                            Text(Format.tokens(day.total))
                                .font(Theme.mono(9.5, .semibold))
                                .foregroundStyle(Theme.textSub)
                                .fixedSize()
                                .offset(y: -13)
                        }
                    }
                    .frame(height: 56, alignment: .bottom)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1).offset(y: 1) }
                    Text(day.day.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "zh_TW"))))
                        .font(.system(size: 10.5, weight: Calendar.current.isDateInToday(day.day) ? .bold : .regular))
                        .foregroundStyle(hovered == day.day || Calendar.current.isDateInToday(day.day) ? Theme.text : Theme.textMuted)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .opacity(hovered == nil || hovered == day.day ? 1 : 0.45)
                .onHover { inside in
                    if inside { hovered = day.day } else if hovered == day.day { hovered = nil }
                }
                .accessibilityLabel("\(day.day.formatted(date: .abbreviated, time: .omitted)) 輸出 \(Format.tokens(day.total)) token")
            }
        }
    }
}

struct AppIcon: View {
    let bundlePath: String?
    var symbol = "terminal"

    var body: some View {
        Group {
            if let bundlePath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: bundlePath)).resizable().scaledToFit()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
                    .padding(1.5)
            }
        }
        .frame(width: 22, height: 22)
    }
}

struct HoverRow<Content: View>: View {
    var action: (() -> Void)? = nil
    @ViewBuilder let content: (Bool) -> Content
    @State private var hover = false

    var body: some View {
        content(hover)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(hover ? Theme.rowHover : .clear))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture { action?() }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// 浮在底部的圓角膠囊按鈕
struct PillButton: View {
    enum Style { case primary, danger, quiet }
    let title: String
    var style: Style = .quiet
    var wide = false
    var disabled = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(style == .danger ? Color(hex: 0xFF8088) : Theme.text)
                .padding(.horizontal, 16)
                .frame(maxWidth: wide ? .infinity : nil)
                .frame(height: 36)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.06)],
                                                               startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }

    private var fill: Color {
        switch style {
        case .primary: .white.opacity(hover ? 0.18 : 0.12)
        case .danger: Theme.critical.opacity(hover ? 0.30 : 0.20)
        case .quiet: .white.opacity(hover ? 0.11 : 0.05)
        }
    }
}
