import Foundation

public struct InterfaceCounters: Equatable, Sendable {
    public var name: String
    public var received: UInt64
    public var sent: UInt64
    public init(name: String, received: UInt64, sent: UInt64) {
        self.name = name; self.received = received; self.sent = sent
    }
}

/// 總網速照「活動監視器」的做法讀網卡計數；各程式的用量另外用 nettop 量
public enum NetworkAccounting {
    /// 每秒位元組。只算實體網卡（Wi-Fi、有線、USB 分享都叫 en*）：
    /// lo0 是本機流量，utun（VPN）和 bridge 會和 en* 重複計算
    /// `alsoCounting`：預設路由走的不是 en*（例如手機以 USB 分享的虛擬網卡）時，把它也算進來
    public static func rate(from before: [InterfaceCounters], to after: [InterfaceCounters],
                            seconds: Double, alsoCounting extra: String? = nil) -> (down: Double, up: Double) {
        guard seconds > 0 else { return (0, 0) }
        var down: UInt64 = 0
        var up: UInt64 = 0
        for now in after where now.name.hasPrefix("en") || now.name == extra {
            guard let then = before.first(where: { $0.name == now.name }) else { continue }
            down += delta(then.received, now.received)
            up += delta(then.sent, now.sent)
        }
        return (Double(down) / seconds, Double(up) / seconds)
    }

    /// `route -n get default` 輸出裡的 `interface: xxx`
    public static func defaultInterface(fromRoute output: String) -> String? {
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "interface", !parts[1].isEmpty { return parts[1] }
        }
        return nil
    }

    /// 預設路由的網卡不是 en*，也不是本機、VPN、橋接等會和 en* 重複計算的類型時，才額外算它
    public static func extraInterface(forDefault name: String?) -> String? {
        guard let name else { return nil }
        let duplicates = ["en", "lo", "utun", "bridge", "awdl", "llw", "gif", "stf", "ap", "ipsec", "ppp"]
        return duplicates.contains { name.hasPrefix($0) } ? nil : name
    }

    /// 系統給一般程式的計數可能在 4 GB 繞回 0；其他的變小當作網卡重置
    private static func delta(_ then: UInt64, _ now: UInt64) -> UInt64 {
        if now >= then { return now - then }
        guard then <= UInt64(UInt32.max) else { return 0 }
        let wrapped = now + (1 << 32) - then
        return wrapped < (1 << 31) ? wrapped : 0
    }

    /// `-t external`：不加的話，本機程式互傳（localhost）會被算成下載和上傳
    /// nettop 沒跑完（參數不認得、一啟動就出錯）要當作讀不到，不然會一直重跑
    public static func isComplete(nettop output: String) -> Bool {
        output.split(separator: "\n").filter { $0 == Parsers.nettopHeader }.count >= 2
    }

    public static func nettopArguments(seconds: UInt64) -> [String] {
        ["-P", "-d", "-x", "-n", "-t", "external", "-J", "bytes_in,bytes_out", "-L", "2", "-s", String(seconds)]
    }
}

/// 每秒讀一次網卡計數，和上一次比，算出整機網速（和活動監視器一樣是 1 秒的瞬間值）
public struct RateTracker: Sendable {
    private var last: (counters: [InterfaceCounters], at: Double)?

    public init() {}

    public mutating func reset() { last = nil }

    /// `at` 要用單調時鐘的秒數。第一次、或時間沒往前走時回 nil
    public mutating func add(_ counters: [InterfaceCounters], extra: String?,
                             at: Double) -> (down: Double, up: Double)? {
        defer { last = (counters, at) }
        guard let last, at > last.at else { return nil }
        return NetworkAccounting.rate(from: last.counters, to: counters, seconds: at - last.at, alsoCounting: extra)
    }
}
