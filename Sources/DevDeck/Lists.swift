import DevDeckCore
import SwiftUI

struct TabStrip: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { tab in
                let selected = store.tab == tab
                Button { store.tab = tab } label: {
                    HStack(spacing: 4) {
                        Text(tab.rawValue).foregroundStyle(selected ? Theme.text : Theme.textSub)
                        if let n = count(tab) { Text("\(n)").foregroundStyle(Theme.textMuted).monospacedDigit() }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background {
                        if selected {
                            Capsule().fill(Color.white.opacity(0.12))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.inset))
    }

    private func count(_ tab: Tab) -> Int? {
        switch tab {
        case .ports: store.ports.unreadable ? nil : store.ports.listedPorts
        case .sessions: store.sessions.count
        default: nil
        }
    }
}

struct EmptyNote: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.textMuted)
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSub)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
    }
}

/// 列表前面的小長條，同一個量只用一種顏色
private struct Magnitude: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geo in
            UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2)
                .fill(Theme.live)
                .frame(width: max(2, geo.size.width * fraction))
        }
        .frame(height: 4)
    }
}

private func symbol(for group: String) -> String { group == "claude-code" ? "asterisk" : "terminal" }

struct MemoryList: View {
    let groups: [AppGroup]
    let items: [CleanupItem]
    let limit: Int
    let onClose: (Set<String>) -> Void
    let onSessions: () -> Void

    var body: some View {
        let top = Double(groups.first?.footprint ?? 1)
        let stale = Set(CleanupPlanner.stale(items).map(\.id))
        VStack(spacing: 2) {
            ForEach(groups.prefix(limit)) { g in
                let own = items.filter { $0.group == g.id }
                let idle = own.first { stale.contains($0.id) }?.idleFor
                HoverRow { _ in
                    HStack(spacing: 9) {
                        AppIcon(bundlePath: g.bundlePath, symbol: symbol(for: g.id))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(g.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text)
                                if g.pids.count > 1 {
                                    Text("×\(g.pids.count)").font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                                }
                            }
                            if let idle {
                                HStack(spacing: 3) {
                                    Image(systemName: "moon.zzz.fill").font(.system(size: 8.5, weight: .bold))
                                    Text("閒置 \(Format.duration(idle))").font(.system(size: 10.5))
                                }
                                .foregroundStyle(Theme.warning)
                            }
                        }
                        .lineLimit(1)
                        .frame(width: 118, alignment: .leading)
                        Magnitude(fraction: Double(g.footprint) / top)
                        Text(Format.bytes(g.footprint))
                            .font(Theme.mono(11.5))
                            .foregroundStyle(Theme.textSub)
                            .frame(width: 54, alignment: .trailing)
                        // 沒有能做的事也留同樣寬度，數字才對得齊
                        Group {
                            if !own.isEmpty {
                                RowButton(title: "關閉") { onClose(Set(own.map(\.id))) }
                            } else if g.id == "claude-code" {
                                RowButton(title: "查看", action: onSessions)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: 38, height: 20)
                    }
                }
            }
        }
    }
}

/// 列尾的小膠囊按鈕，指到才變紅
struct RowButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(hover ? Color(hex: 0xFF8088) : Theme.textSub)
                .frame(width: 38, height: 20)
                .background(Capsule().fill(Color.white.opacity(hover ? 0.14 : 0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// 閒置很久又佔資源的提醒，整條可點
struct IdleAlert: View {
    static let height: CGFloat = 46
    let items: [CleanupItem]
    let action: () -> Void

    var body: some View {
        let bytes = items.reduce(0) { $0 + $1.bytes }
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "moon.zzz.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(items.count) 個閒置超過 1 小時，佔 \(Format.bytes(bytes))")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(items.prefix(3).map { "\($0.title) \(Format.duration($0.idleFor ?? 0))" }.joined(separator: "、"))
                        .font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.warning.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.30), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NetworkList: View {
    let rows: [TrafficRow]
    let down: [Double]
    let up: [Double]
    let limit: Int
    var unreadable = false
    var measured = true

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 14) {
                total("arrow.down", "下載", down)
                total("arrow.up", "上傳", up)
            }
            .padding(.horizontal, 8)
            Text("上面整台 Mac 是每秒；下面各程式是 5 秒平均，只列查得到的")
                .font(.system(size: 10)).foregroundStyle(Theme.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            if rows.isEmpty {
                EmptyNote(icon: "network", text: unreadable ? "讀不到網速資料，幾秒後再試"
                    : !measured ? "正在量網速…" : "目前幾乎沒有網路流量")
                    .padding(.top, -28)
            }
            let top = rows.first.map { $0.down + $0.up } ?? 1
            ForEach(rows.prefix(limit)) { r in
                HoverRow { _ in
                    HStack(spacing: 9) {
                        AppIcon(bundlePath: r.bundlePath, symbol: symbol(for: r.id))
                        Text(r.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text)
                            .lineLimit(1).frame(width: 108, alignment: .leading)
                        Magnitude(fraction: (r.down + r.up) / top)
                        value("↓", r.down)
                        value("↑", r.up)
                    }
                }
            }
        }
    }

    private func value(_ arrow: String, _ rate: Double) -> some View {
        Text("\(arrow) \(Format.rate(rate))")
            .font(Theme.mono(10.5))
            .foregroundStyle(Theme.textSub)
            .frame(width: 70, alignment: .trailing)
    }

    // 下載與上傳量級常差很多，各畫各的，不共用座標
    private func total(_ icon: String, _ name: String, _ history: [Double]) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Image(systemName: icon).font(.system(size: 9, weight: .bold))
                    Text(name).font(.system(size: 10.5))
                }
                .foregroundStyle(Theme.textMuted)
                Text(history.last.map(Format.rate) ?? "—")
                    .font(Theme.mono(12.5, .bold)).foregroundStyle(Theme.text)
            }
            .frame(width: 76, alignment: .leading)
            Sparkline(values: history, color: Theme.live).frame(height: 24)
        }
        .frame(maxWidth: .infinity)
    }
}

struct PortList: View {
    let summary: PortSummary
    let limit: Int
    let onEnd: (String) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(summary.rows.prefix(limit)) { r in
                HoverRow { hover in
                    HStack(spacing: 9) {
                        Text(verbatim: r.label)
                            .font(Theme.mono(12.5, .bold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 58, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text)
                            Text(r.ports.count > 1 ? "\(r.owner) · 另有 \(r.ports.count - 1) 個 Port" : r.owner)
                                .font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        if hover, let id = r.cleanupID {
                            Button("關閉") { onEnd(id) }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.critical)
                        } else {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(r.connections > 0 ? Theme.live : .clear)
                                    .overlay(Circle().strokeBorder(r.connections > 0 ? Theme.live : Theme.textMuted, lineWidth: 1))
                                    .frame(width: 7, height: 7)
                                Text(r.connections > 0 ? "\(r.connections) 個連線" : "沒有連線")
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.textSub)
                            }
                        }
                    }
                }
            }
            if summary.unreadable {
                EmptyNote(icon: "exclamationmark.triangle", text: "讀不到 Port 資料，幾秒後再試")
            } else if summary.rows.isEmpty {
                EmptyNote(icon: "powerplug", text: "沒有程式佔用 Port")
            }
            if !summary.unreadable {
                Text(summary.claudePorts > 0
                     ? "只列你帳號的程式。Claude Code 工作階段另佔 \(summary.claudePorts) 個 Port"
                     : "只列你帳號的程式")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.top, 6)
            }
        }
    }
}

struct SessionList: View {
    let rows: [SessionRow]
    let now: Date
    let limit: Int
    let onEnd: (String) -> Void

    var body: some View {
        VStack(spacing: 2) {
            if rows.isEmpty { EmptyNote(icon: "asterisk", text: "沒有開著的 Claude 工作階段") }
            ForEach(rows.prefix(limit)) { r in
                HoverRow { hover in
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text)
                            Text(r.folder).font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        if hover && r.status == .idle {
                            Button("關閉") { onEnd("session:\(r.id)") }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.critical)
                        } else {
                            status(r)
                        }
                        Text(Format.bytes(r.bytes))
                            .font(Theme.mono(11.5))
                            .foregroundStyle(Theme.textSub)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func status(_ r: SessionRow) -> some View {
        let (icon, color, text): (String, Color, String) = switch r.status {
        case .busy: ("circle.fill", Theme.live, "忙碌中")
        case .shell: ("terminal.fill", Theme.live, "執行指令中")
        case .idle: ("moon.fill", Theme.textMuted, "閒置 \(Format.duration(now.timeIntervalSince(r.since)))")
        case .unknown: ("questionmark.circle", Theme.textMuted, "狀態不明")
        }
        return HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 8, weight: .bold)).foregroundStyle(color)
            Text(text).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.textSub)
        }
    }
}
