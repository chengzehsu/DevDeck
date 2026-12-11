import DevDeckCore
import SwiftUI

private let taiwan = Locale(identifier: "zh_TW")

struct QuotaCard: View {
    let quota: Quota?
    let tokens: [DayTokens]
    let now: Date
    @State var hovered: Date?

    private static let fiveHours: TimeInterval = 5 * 3600
    private static let week: TimeInterval = 7 * 86400

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caption("Claude 額度")
                Spacer()
                if let quota { freshness(quota.capturedAt) }
            }
            if let quota, quota.fiveHour != nil || quota.sevenDay != nil {
                HStack(alignment: .top, spacing: 18) {
                    column("5 小時", quota.fiveHour, length: Self.fiveHours)
                    column("本週", quota.sevenDay, length: Self.week)
                }
                if let text = usedUp(quota) {
                    Note(icon: "exclamationmark.octagon.fill", color: Theme.critical, text: text)
                } else if let warning = projection(quota) {
                    Note(icon: "exclamationmark.triangle.fill", color: Theme.warning, text: warning)
                }
            } else {
                Text("還沒有額度資料。先照說明安裝額度回報，再到 Claude Code 送出一則訊息。")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if tokens.contains(where: { $0.total > 0 }) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                tokenSection
            }
        }
        .card()
    }

    private func freshness(_ captured: Date) -> some View {
        let age = now.timeIntervalSince(captured)
        return HStack(spacing: 4) {
            if age > 1800 { Image(systemName: "clock").font(.system(size: 9.5, weight: .semibold)) }
            Text(age < 60 ? "剛剛更新" : "\(Format.duration(age))前的資料").font(.system(size: 10.5))
        }
        .foregroundStyle(Theme.textMuted)
    }

    private func column(_ title: String, _ window: QuotaWindow?, length: TimeInterval) -> some View {
        let live = window.flatMap { $0.resetsAt > now ? $0 : nil }
        let runningOut = live.flatMap { QuotaPace.exhaustion($0, length: length, now: now) } != nil
        let level = QuotaPace.level(used: live?.used ?? 0, runningOut: runningOut)
        let color = Theme.color(level, normal: length > 86400 ? Theme.second : Theme.live)
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(Theme.textSub)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(live.map { "\(Int($0.used.rounded()))" } ?? "—")
                    .font(Theme.mono(30, .bold)).foregroundStyle(Theme.text)
                if live != nil { Text("%").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.textSub) }
                if level != .ok {
                    Image(systemName: level == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(color)
                        .padding(.leading, 3)
                }
            }
            QuotaMeter(used: live?.used ?? 0,
                       elapsed: live.map { QuotaPace.elapsed($0, length: length, now: now) },
                       color: color)
                .help("白線是時間進度，超過白線代表用得太快")
            Text(resetText(window, length: length))
                .font(.system(size: 11)).foregroundStyle(Theme.textMuted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resetText(_ window: QuotaWindow?, length: TimeInterval) -> String {
        guard let window else { return "沒有資料" }
        let left = window.resetsAt.timeIntervalSince(now)
        if left <= 0 { return "已重設，下次對話後更新" }
        return left < 86400 ? "\(Format.duration(left))後重設" : "\(Format.clock(window.resetsAt, now: now)) 重設"
    }

    /// 兩個都用完時，講比較晚重設的那個：它重設前都不能用
    private func usedUp(_ q: Quota) -> String? {
        let blocking = [("5 小時", q.fiveHour), ("本週", q.sevenDay)]
            .compactMap { name, window in window.map { (name: name, window: $0) } }
            .filter { QuotaPace.isExhausted($0.window, now: now) }
            .max { $0.window.resetsAt < $1.window.resetsAt }
        guard let blocking else { return nil }
        return "\(blocking.name)額度已用完，\(Format.clock(blocking.window.resetsAt, now: now)) 重設後才能再用"
    }

    private func projection(_ q: Quota) -> String? {
        for (name, window, length) in [("5 小時", q.fiveHour, Self.fiveHours), ("本週", q.sevenDay, Self.week)] {
            if let window, let out = QuotaPace.exhaustion(window, length: length, now: now) {
                return "照目前速度，\(name)額度約 \(Format.clock(out, now: now)) 用完"
            }
        }
        return nil
    }

    private var tokenSection: some View {
        let focus = tokens.first { $0.day == hovered } ?? tokens.last
        let families = ModelFamily.allCases.filter { f in tokens.contains { ($0.output[f] ?? 0) > 0 } }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Caption("近 7 天輸出 token")
                Spacer()
                if let focus {
                    let name = hovered == nil ? "今天" : focus.day.formatted(.dateTime.month().day().locale(taiwan))
                    Text("\(name) \(Format.tokens(focus.total))")
                        .font(Theme.mono(11, .semibold))
                        .foregroundStyle(Theme.textSub)
                }
            }
            TokenBars(days: tokens, hovered: $hovered)
            // 圖例兼提示框：指到某一天就顯示那天各模型的量
            HStack(spacing: 10) {
                ForEach(families, id: \.self) { f in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.family(f)).frame(width: 8, height: 8)
                        Text(f == .other ? "其他" : f.rawValue.capitalized).foregroundStyle(Theme.textMuted)
                        if hovered != nil {
                            Text(Format.tokens(focus?.output[f] ?? 0)).foregroundStyle(Theme.textSub).font(Theme.mono(10.5))
                        }
                    }
                }
            }
            .font(.system(size: 10.5))
        }
    }
}

struct SystemCards: View {
    let host: HostStats
    let history: [Double]

    var body: some View {
        HStack(alignment: .top, spacing: Theme.outer) {
            cpu.frame(maxHeight: .infinity, alignment: .top).card()
            memory.frame(maxHeight: .infinity, alignment: .top).card()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 6) {
            Caption("CPU")
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(Int(host.cpu.rounded()))").font(Theme.mono(22, .heavy))
                    Text("%").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSub)
                }
                .foregroundStyle(Theme.text)
                Sparkline(values: history, ceiling: 100, color: Theme.live).frame(height: 20)
            }
            CoreBars(cores: host.cores, efficiency: host.efficiencyCores)
        }
    }

    private var memory: some View {
        let gb = 1_073_741_824.0
        let parts = [
            SegmentedBar.Part(value: Double(host.memApp), color: Theme.live, name: "App"),
            SegmentedBar.Part(value: Double(host.memWired), color: Theme.second, name: "系統核心"),
            SegmentedBar.Part(value: Double(host.memCompressed), color: Color(hex: 0x7A7A80), name: "壓縮"),
        ]
        let pressure: (String, String, Color) = switch host.pressure {
        case 4: ("exclamationmark.octagon.fill", "壓力危急", Theme.critical)
        case 2: ("exclamationmark.triangle.fill", "壓力偏高", Theme.warning)
        default: ("checkmark.circle.fill", "壓力正常", Theme.ok)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Caption("記憶體")
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(format: "%.1f", Double(host.memUsed) / gb))
                    .font(Theme.mono(22, .heavy)).foregroundStyle(Theme.text)
                Text("/ \(Int(Double(host.memTotal) / gb)) GB")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSub)
                Spacer(minLength: 2)
                Text("\(Int((host.memFraction * 100).rounded()))%")
                    .font(Theme.mono(12, .semibold)).foregroundStyle(Theme.textSub)
            }
            .frame(height: 26)
            // 長條多一段「其他」讓長度等於上面的大數字；圖例維持三項，和活動監視器一樣
            SegmentedBar(parts: parts + [SegmentedBar.Part(value: Double(host.memOther), color: Color(hex: 0x55555A), name: "其他")],
                         total: Double(host.memTotal))
            // 名稱和數字上下排：卡片只有半個面板寬，排成一行會被截掉
            HStack(spacing: 0) {
                ForEach(parts, id: \.name) { p in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            Circle().fill(p.color).frame(width: 6, height: 6)
                            Text(p.name)
                        }
                        Text(Format.gigabytes(UInt64(p.value))).font(Theme.mono(10.5)).foregroundStyle(Theme.textSub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 10)).foregroundStyle(Theme.textMuted).lineLimit(1)
            Note(icon: pressure.0, color: pressure.2, text: "\(pressure.1) · swap \(Format.bytes(host.swapUsed))")
        }
    }
}
