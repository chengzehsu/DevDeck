import Foundation

public struct Traffic: Equatable, Sendable {
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public init(bytesIn: UInt64, bytesOut: UInt64) { self.bytesIn = bytesIn; self.bytesOut = bytesOut }
}

public struct QuotaWindow: Equatable, Sendable {
    /// 已使用百分比 0–100
    public var used: Double
    public var resetsAt: Date
    public init(used: Double, resetsAt: Date) { self.used = used; self.resetsAt = resetsAt }
}

public struct Quota: Equatable, Sendable {
    public var fiveHour: QuotaWindow?
    public var sevenDay: QuotaWindow?
    public var capturedAt: Date
    public init(fiveHour: QuotaWindow?, sevenDay: QuotaWindow?, capturedAt: Date) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.capturedAt = capturedAt
    }
}

public enum Parsers {
    /// `lsof -nP -iTCP -FpnT` 的輸出
    public static func listeners(fromLsof output: String, ignoringClient: Int32? = nil) -> [Listener] {
        struct Key: Hashable { let pid: Int32; let port: Int }
        var pid: Int32 = 0
        var name = ""
        var listening = Set<Key>()
        var incoming: [(key: Key, peer: String)] = []
        var ownEnds = Set<String>()

        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "n": name = value
            case "T" where value == "ST=LISTEN":
                if let port = port(of: name) { listening.insert(Key(pid: pid, port: port)) }
            case "T" where value == "ST=ESTABLISHED":
                if let arrow = name.range(of: "->"), let port = port(of: String(name[..<arrow.lowerBound])) {
                    if pid == ignoringClient { ownEnds.insert(String(name[..<arrow.lowerBound])) }
                    incoming.append((Key(pid: pid, port: port), String(name[arrow.upperBound...])))
                }
            default: break
            }
        }
        let counts = incoming.filter { !ownEnds.contains($0.peer) }
            .reduce(into: [Key: Int]()) { $0[$1.key, default: 0] += 1 }
        return listening
            .sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
            .map { Listener(pid: $0.pid, port: $0.port, connections: counts[$0] ?? 0) }
    }

    /// `pmset -g assertions`：coreaudiod 替誰開著音訊裝置（播放、通話）
    public static func audioPIDs(fromAssertions output: String) -> Set<Int32> {
        var fromAudio = false
        var pids = Set<Int32>()
        for line in output.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("pid ") {
                fromAudio = line.contains("(coreaudiod)")
            } else if fromAudio, line.hasPrefix("Created for PID:"),
                      let pid = Int32(line.filter(\.isNumber)) {
                pids.insert(pid)
            }
        }
        return pids
    }

    /// `launchctl list` 第一欄是執行中工作的 PID
    public static func servicePIDs(fromLaunchctl output: String) -> Set<Int32> {
        // application. 開頭是使用者自己打開的 App（含終端機），不算常駐服務
        Set(output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t")
            guard fields.count >= 3, !fields[2].hasPrefix("application.") else { return nil }
            return Int32(fields[0])
        })
    }

    private static func port(of address: String) -> Int? {
        address.split(separator: ":").last.flatMap { Int($0) }
    }

    /// `nettop -P -d -x -J bytes_in,bytes_out -L 2` 的輸出。第一段是開機累計，只取最後一段差值。
    static let nettopHeader = "time,,bytes_in,bytes_out,"

    public static func traffic(fromNettop output: String) -> [Int32: Traffic] {
        let lines = output.split(separator: "\n")
        // 程式名稱是別人取的，可以含換行：標頭只認整行相同的那一種，資料列一定以時間開頭
        guard let header = lines.lastIndex(where: { $0 == nettopHeader }) else { return [:] }
        var result: [Int32: Traffic] = [:]
        var seen = Set<Int32>()
        for line in lines[(header + 1)...] {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            // 欄位從行尾算：程式名稱是別人取的，裡面可以有逗號
            guard f.count >= 5, f[0].range(of: #"^\d\d:\d\d:\d\d"#, options: .regularExpression) != nil,
                  let pid = f[f.count - 4].split(separator: ".").last.flatMap({ Int32($0) }),
                  let i = UInt64(f[f.count - 3]), let o = UInt64(f[f.count - 2]),
                  max(i, o) <= 1 << 40 else { continue }
            // 每個 PID 只該出現一次；重複就是有人偽造，兩筆都不採信
            if seen.contains(pid) { result[pid] = nil; continue }
            seen.insert(pid)
            result[pid] = Traffic(bytesIn: i, bytesOut: o)
        }
        return result
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func isoDate(_ string: String) -> Date? {
        // 秒以下的位數不固定，直接拿掉
        let trimmed = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }

    public static func quota(_ data: Data) -> Quota? {
        guard let o = object(data), let captured = o["captured_at"] as? Double else { return nil }
        func window(_ key: String) -> QuotaWindow? {
            guard let w = o[key] as? [String: Any], let used = w["utilization"] as? Double else { return nil }
            let reset = (w["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
                ?? (w["resets_at"] as? String).flatMap(isoDate)
            return reset.map { QuotaWindow(used: used, resetsAt: $0) }
        }
        return Quota(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                     capturedAt: Date(timeIntervalSince1970: captured))
    }

    /// `~/.claude/sessions/<pid>.json`
    public static func session(_ data: Data) -> ClaudeSession? {
        guard let o = object(data), let pid = o["pid"] as? Int, let cwd = o["cwd"] as? String else { return nil }
        let since = (o["statusUpdatedAt"] ?? o["updatedAt"] ?? o["startedAt"]) as? Double ?? 0
        return ClaudeSession(
            pid: Int32(pid),
            name: o["name"] as? String ?? (cwd as NSString).lastPathComponent,
            cwd: cwd,
            status: (o["status"] as? String).flatMap(SessionStatus.init) ?? .unknown,
            statusSince: Date(timeIntervalSince1970: since / 1000),
            sessionID: o["sessionId"] as? String ?? "",
            autoName: o["nameSource"] as? String == "derived")
    }

    /// 紀錄檔尾端最後一筆 Claude Code 產生的對話標題
    public static func title(fromTranscriptTail tail: String) -> String? {
        for line in tail.split(separator: "\n").reversed() where line.contains("\"ai-title\"") {
            if let o = object(Data(line.utf8)), o["type"] as? String == "ai-title", let t = o["aiTitle"] as? String {
                return t
            }
        }
        return nil
    }

    /// Ollama `GET /api/ps`
    public static func ollamaModels(_ data: Data) -> [OllamaModel] {
        // 本機 11434 上的不一定是 Ollama：回應太大不解析，模型最多取 64 個
        guard data.count <= 1 << 20 else { return [] }
        return (object(data)?["models"] as? [[String: Any]] ?? []).prefix(64).compactMap { m in
            guard let name = m["name"] as? String else { return nil }
            // 超過 1 TiB 當作讀不到：照單全收的話，加總會溢位讓 App 中止
            let size = (m["size"] as? NSNumber)?.uint64Value ?? 0
            return OllamaModel(name: name, size: size <= 1 << 40 ? size : 0)
        }
    }

    public static func usage(fromTranscriptLine line: String) -> UsageEntry? {
        guard line.contains("\"usage\""), let o = object(Data(line.utf8)), o["type"] as? String == "assistant",
              let message = o["message"] as? [String: Any], let usage = message["usage"] as? [String: Any],
              let id = message["id"] as? String, let model = message["model"] as? String, model != "<synthetic>",
              let output = usage["output_tokens"] as? Int,
              let date = (o["timestamp"] as? String).flatMap(isoDate) else { return nil }
        let family = ModelFamily.allCases.first { model.contains($0.rawValue) } ?? .other
        return UsageEntry(key: "\(id)|\(o["requestId"] as? String ?? "")", date: date, family: family, output: output)
    }
}
