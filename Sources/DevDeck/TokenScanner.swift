import DevDeckCore
import Foundation

/// 增量讀 Claude Code 的對話紀錄，只取用量數字。每個檔案記住讀到哪裡，之後只讀新增的部分。
final class TokenScanner {
    private struct FileState: Codable {
        var offset: Int
        var entries: [UsageEntry]
    }

    private let root = Sources.home + "/.claude/projects"
    private let cacheURL = URL(fileURLWithPath: Sources.support + "/tokens.json")
    private var files: [String: FileState]

    init() {
        files = (try? Data(contentsOf: cacheURL))
            .flatMap { try? JSONDecoder().decode([String: FileState].self, from: $0) } ?? [:]
    }

    func daily(days: Int = 7, now: Date = Date()) -> [DayTokens] {
        let cutoff = now.addingTimeInterval(-Double(days + 1) * 86400)
        var live: Set<String> = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  let modified = values.contentModificationDate, modified >= cutoff,
                  let size = values.fileSize else { continue }
            live.insert(url.path)
            autoreleasepool { read(url, size: size, since: cutoff) }
        }
        files = files.filter { live.contains($0.key) }
        save()
        return TokenStats.daily(files.values.flatMap(\.entries), days: days, now: now, calendar: .current)
    }

    private func read(_ url: URL, size: Int, since cutoff: Date) {
        var state = files[url.path] ?? FileState(offset: 0, entries: [])
        if size < state.offset { state = FileState(offset: 0, entries: []) }
        guard size > state.offset, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }

        let marker = Data("\"usage\"".utf8)
        var start = state.offset
        // 最後一行可能還沒寫完，只處理到最後一個換行
        while start < data.count, let end = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<end]
            if line.range(of: marker) != nil,
               let entry = Parsers.usage(fromTranscriptLine: String(decoding: line, as: UTF8.self)),
               entry.date >= cutoff, state.entries.last?.key != entry.key {
                state.entries.append(entry)
            }
            start = end + 1
        }
        state.offset = start
        state.entries.removeAll { $0.date < cutoff }
        files[url.path] = state
    }

    private func save() {
        try? FileManager.default.createDirectory(atPath: Sources.support, withIntermediateDirectories: true)
        try? JSONEncoder().encode(files).write(to: cacheURL, options: .atomic)
    }
}
