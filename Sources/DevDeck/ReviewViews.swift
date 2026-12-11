import DevDeckCore
import SwiftUI

/// 唯一能結束東西的入口：先看清單、再按確認
struct ReviewView: View {
    @ObservedObject var store: Store
    let items: [CleanupItem]
    let selected: Set<String>
    var live = true

    var body: some View {
        let bytes = items.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes }
        VStack(spacing: Theme.outer) {
            preview(freeing: bytes)
            if live {
                ScrollView(.vertical, showsIndicators: false) { sections }.frame(height: listHeight)
            } else {
                sections
            }
            Text("只會正常關閉，不會強制結束。有沒存的內容，App 會先問你。")
                .font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
            HStack(spacing: 8) {
                PillButton(title: "取消") { store.mode = .dashboard }
                PillButton(title: selected.isEmpty ? "請先勾選" : "清理 \(selected.count) 個",
                           style: .danger, wide: true, disabled: selected.isEmpty) { store.runCleanup() }
            }
            .padding(.bottom, 2)
        }
    }

    /// 只確認一兩項時不要留一大片空白
    private var listHeight: CGFloat {
        let kinds = Set(items.map(\.kind))
        let wanted = CGFloat(items.count) * 36 + CGFloat(kinds.count) * 30 + (kinds.contains(.claudeSession) ? 20 : 0)
        return min(360, max(80, wanted))
    }

    /// 清完大概會剩多少：亮的那一段是要釋放的
    private func preview(freeing bytes: UInt64) -> some View {
        let used = store.host.memUsed
        let total = Double(max(store.host.memTotal, 1))
        let freed = min(bytes, used)
        return VStack(alignment: .leading, spacing: 8) {
            Caption("清理後的記憶體")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("可釋放約").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSub)
                Text(Format.bytes(freed)).font(Theme.mono(24, .heavy)).foregroundStyle(Theme.text)
                Text("\(Format.bytes(used)) → \(Format.bytes(used - freed))")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSub)
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Rectangle().fill(Color.white.opacity(0.42)).frame(width: geo.size.width * Double(used - freed) / total)
                    Rectangle().fill(Theme.live).frame(width: geo.size.width * Double(freed) / total)
                    Rectangle().fill(Theme.track)
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
        }
        .card()
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(CleanupKind.allCases, id: \.self) { kind in
                let group = items.filter { $0.kind == kind }
                if !group.isEmpty {
                    Caption(title(kind)).padding(.horizontal, 8).padding(.top, 8)
                    if kind == .claudeSession {
                        Text("結束後可用 claude --resume 接回；掛著的背景排程會一起停。")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.textMuted).padding(.horizontal, 8)
                    }
                    ForEach(group) { row($0) }
                }
            }
            if items.isEmpty { EmptyNote(icon: "checkmark.circle", text: "沒有可以清理的項目").padding(.bottom, 40) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ kind: CleanupKind) -> String {
        switch kind {
        case .devServer: "開發伺服器"
        case .model: "本機模型"
        case .app: "佔記憶體的 App"
        case .claudeSession: "閒置的 Claude 工作階段"
        }
    }

    private func row(_ item: CleanupItem) -> some View {
        let on = selected.contains(item.id)
        return HoverRow(action: { store.toggle(item.id) }) { _ in
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(on ? Theme.live : .clear)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(on ? Theme.live : Theme.textMuted, lineWidth: 1.5)
                    if on {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                    }
                }
                .frame(width: 15, height: 15)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text)
                    HStack(spacing: 4) {
                        if let caution = item.caution {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.warning)
                            Text(caution).foregroundStyle(Theme.textSub)
                            Text("·").foregroundStyle(Theme.textMuted)
                        }
                        Text(item.detail).foregroundStyle(Theme.textMuted)
                    }
                    .font(.system(size: 10.5))
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Text(Format.bytes(item.bytes))
                    .font(Theme.mono(11.5))
                    .foregroundStyle(on ? Theme.text : Theme.textSub)
            }
        }
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

struct ReportView: View {
    let report: CleanupReport
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: Theme.outer) {
            VStack(spacing: 6) {
                let clean = report.stillRunning.isEmpty && report.skipped.isEmpty
                Image(systemName: clean ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 28, weight: .semibold)).foregroundStyle(clean ? Theme.ok : Theme.warning)
                Text("已清理 \(report.closed.count) 個")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                // 數字是前後各量一次的差，期間其他程式的變化也算在內
                Text(report.freed > 0 ? "記憶體實際少用了 \(Format.bytes(UInt64(report.freed)))" : "記憶體用量還沒下降")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSub)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .card()

            if !report.closed.isEmpty { section("已關閉", report.closed.map { ($0, "") }) }
            if !report.stillRunning.isEmpty {
                section("還沒關掉（可能在等你存檔）", report.stillRunning.map { ($0, "") })
            }
            if !report.skipped.isEmpty { section("跳過", report.skipped.map { ($0.title, $0.reason) }) }
            PillButton(title: "完成", wide: true, action: onDone).padding(.bottom, 2)
        }
    }

    private func section(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Caption(title)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack {
                    Text(r.0).foregroundStyle(Theme.text)
                    Spacer()
                    Text(r.1).foregroundStyle(Theme.textMuted)
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
            }
        }
        .card()
    }
}
