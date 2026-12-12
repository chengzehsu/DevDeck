import Foundation

/// 順序固定：圖表配色跟著模型走，不跟著排名走
public enum ModelFamily: String, CaseIterable, Sendable, Codable { case opus, sonnet, haiku, fable, other }

public struct UsageEntry: Equatable, Sendable, Codable {
    public var key: String
    public var date: Date
    public var family: ModelFamily
    public var output: Int
}

public struct DayTokens: Equatable, Sendable {
    public var day: Date
    public var output: [ModelFamily: Int]
    public var total: Int { output.values.reduce(0, +) }
    public init(day: Date, output: [ModelFamily: Int]) { self.day = day; self.output = output }
}

public enum TokenStats {
    /// 同一則回覆在紀錄檔裡會寫好幾行，用 message id + request id 去重
    public static func daily(_ entries: [UsageEntry], days: Int, now: Date, calendar: Calendar) -> [DayTokens] {
        let today = calendar.startOfDay(for: now)
        let starts = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var totals: [Date: [ModelFamily: Int]] = [:]
        var seen = Set<String>()
        for e in entries where seen.insert(e.key).inserted {
            totals[calendar.startOfDay(for: e.date), default: [:]][e.family, default: 0] += e.output
        }
        return starts.map { DayTokens(day: $0, output: totals[$0] ?? [:]) }
    }
}

public enum QuotaLevel: Equatable, Sendable { case ok, warning, critical }

public enum QuotaPace {
    /// 照目前速度會用完，就算還不到七成也要警告
    public static func level(used: Double, runningOut: Bool) -> QuotaLevel {
        used >= 90 ? .critical : used >= 70 || runningOut ? .warning : .ok
    }

    /// 用量到頂（畫面四捨五入顯示 100%），而且還沒重設
    public static func isExhausted(_ window: QuotaWindow, now: Date) -> Bool {
        window.used >= 99.5 && window.resetsAt > now
    }

    /// 這個額度視窗的時間過了幾成
    public static func elapsed(_ window: QuotaWindow, length: TimeInterval, now: Date) -> Double {
        min(1, max(0, 1 - window.resetsAt.timeIntervalSince(now) / length))
    }

    /// 照目前速度會在重設前用完的話，回傳用完的時間
    public static func exhaustion(_ window: QuotaWindow, length: TimeInterval, now: Date) -> Date? {
        let remaining = window.resetsAt.timeIntervalSince(now)
        let spent = length - remaining
        // 剛開始的速度沒有代表性：短視窗等 10 分鐘；跨日的視窗等滿 1 天，不然等於假設整週不睡覺
        let warmup: TimeInterval = length > 86400 ? 86400 : 600
        guard remaining > 0, spent >= warmup, window.used > 0, !isExhausted(window, now: now) else { return nil }
        let left = max(0, 100 - window.used) / (window.used / spent)
        return left < remaining ? now.addingTimeInterval(left) : nil
    }
}

public enum Format {
    /// 印到終端機前把控制字元換掉：模型名、工作階段標題是別人給的字串
    public static func printable(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0.properties.generalCategory == .control ? " " : $0
        }))
    }

    public static func bytes(_ b: UInt64) -> String {
        let mb = Double(b) / 1_048_576
        return mb >= 1023.5 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    /// 記憶體分項用，單位寫在大數字旁邊
    public static func gigabytes(_ b: UInt64) -> String { String(format: "%.1f", Double(b) / 1_073_741_824) }

    /// 網速和活動監視器一樣顯示位元、1000 進位（記憶體則是位元組、1024）
    public static func rate(_ bytesPerSecond: Double) -> String {
        let bits = bytesPerSecond * 8
        return bits >= 999_500
            ? String(format: "%.1f Mb/s", bits / 1_000_000)
            : String(format: "%.0f kb/s", bits / 1000)
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        if s < 60 { return "不到 1 分鐘" }
        if s < 3600 { return "\(s / 60) 分鐘" }
        if s < 86400 { return "\(s / 3600) 小時 \(s % 3600 / 60) 分" }
        return "\(s / 86400) 天 \(s % 86400 / 3600) 小時"
    }

    /// 今天只顯示時間，其他天加星期
    public static func clock(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return "週\(names[(c.weekday ?? 1) - 1]) \(time)"
    }

    public static func tokens(_ n: Int) -> String {
        if n >= 999_500 { return String(format: "%.1fM", (Double(n) / 100_000).rounded() / 10) }
        if n >= 1000 { return String(format: "%.0fK", Double(n) / 1000) }
        return "\(n)"
    }
}
