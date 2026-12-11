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
    public static func rate(from before: [InterfaceCounters], to after: [InterfaceCounters],
                            seconds: Double) -> (down: Double, up: Double) {
        guard seconds > 0 else { return (0, 0) }
        var down: UInt64 = 0
        var up: UInt64 = 0
        for now in after where now.name.hasPrefix("en") {
            guard let then = before.first(where: { $0.name == now.name }) else { continue }
            down += delta(then.received, now.received)
            up += delta(then.sent, now.sent)
        }
        return (Double(down) / seconds, Double(up) / seconds)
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
