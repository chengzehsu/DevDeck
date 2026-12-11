import DevDeckCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: Store
    /// 離線截圖畫不出捲動區與毛玻璃
    var live = true

    private let listHeight: CGFloat = 220

    var body: some View {
        VStack(spacing: Theme.outer) {
            header
            switch store.mode {
            case .dashboard: dashboard
            case .review(let items, let selected):
                ReviewView(store: store, items: items, selected: selected, live: live)
            case .running: running
            case .done(let report): ReportView(report: report) { store.mode = .dashboard }
            }
        }
        .padding(Theme.outer)
        .frame(width: Theme.width)
        .glassPanel(live: live)
        .environment(\.colorScheme, .dark)
    }

    private var mood: VillainMood {
        let live = { (w: QuotaWindow?) in w.flatMap { $0.resetsAt > store.now ? $0 : nil } }
        let five = live(store.quota?.fiveHour)
        let week = live(store.quota?.sevenDay)
        let runningOut = [(five, 5 * 3600.0), (week, 7 * 86400.0)].contains { window, length in
            window.flatMap { QuotaPace.exhaustion($0, length: length, now: store.now) } != nil
        }
        return .of(fiveHour: five?.used, week: week?.used, runningOut: runningOut,
                   memory: store.host.memFraction, pressure: store.host.pressure)
    }

    private var header: some View {
        let mood = mood
        return HStack(spacing: 10) {
            Mascot(mood: mood).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("DevDeck").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(mood.line).font(.system(size: 11.5)).foregroundStyle(Theme.textSub)
            }
            Spacer(minLength: 4)
            if let version = store.newVersion {
                Button { NSWorkspace.shared.open(UpdateCheck.page) } label: {
                    Label("新版 \(version)", systemImage: "arrow.down.circle")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.blue)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打開下載頁")
            }
            Text("\(store.host.chip) · \(Int((Double(store.host.memTotal) / 1_073_741_824).rounded()))G")
                .font(Theme.mono(10.5)).foregroundStyle(Theme.textMuted)
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textMuted).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("結束 DevDeck")
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }

    @ViewBuilder private var dashboard: some View {
        let stale = CleanupPlanner.stale(store.items)
        QuotaCard(quota: store.quota, tokens: store.tokens, now: store.now)
        SystemCards(host: store.host, history: store.cpuHistory)
        if !stale.isEmpty { IdleAlert(items: stale) { store.openIdleReview() } }
        // 警示出現時清單讓出一點高度，但維持完整的 5 列，不切在半列
        let height = stale.isEmpty ? listHeight : 5 * 36 - 2
        VStack(spacing: 6) {
            TabStrip(store: store)
            if live {
                ScrollView(.vertical, showsIndicators: false) { list(limit: 40) }
                    .frame(height: height)
            } else {
                list(limit: 5).frame(height: height, alignment: .top).clipped()
            }
        }
        footer
    }

    @ViewBuilder private func list(limit: Int) -> some View {
        if store.loading {
            EmptyNote(icon: "hourglass", text: "讀取中…")
        } else {
            switch store.tab {
            case .memory:
                MemoryList(groups: store.groups, items: store.items, limit: limit,
                           onClose: { store.openReview(only: $0) }, onSessions: { store.tab = .sessions })
            case .network: NetworkList(rows: store.traffic, down: store.downHistory, up: store.upHistory, limit: limit,
                                       unreadable: store.trafficUnreadable, measured: store.trafficMeasured)
            case .ports: PortList(summary: store.ports, limit: limit) { store.openReview(only: [$0]) }
            case .sessions: SessionList(rows: store.sessions, now: store.now, limit: limit) { store.openReview(only: [$0]) }
            }
        }
    }

    private var footer: some View {
        let ready = store.items.filter(\.preselected)
        let bytes = ready.reduce(0) { $0 + $1.bytes }
        return Group {
            if ready.isEmpty {
                PillButton(title: "選擇要清理的項目（\(store.items.count)）", wide: true,
                           disabled: store.items.isEmpty) { store.openReview() }
            } else {
                PillButton(title: "清理 \(ready.count) 個，可釋放約 \(Format.bytes(bytes))", style: .primary, wide: true) {
                    store.openReview()
                }
            }
        }
        .padding(.bottom, 2)
    }

    private var running: some View {
        VStack(spacing: 12) {
            if live { ProgressView().controlSize(.small) }
            Text("清理中，幾秒後顯示結果…").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.textSub)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
    }
}
