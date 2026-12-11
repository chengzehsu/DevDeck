import Foundation

/// 記每個 App 最後一次被使用的時間。只算得出「開始觀察之後」的閒置。
public struct ActivityLog: Sendable {
    public private(set) var lastUsed: [String: Date] = [:]
    public init() {}

    /// `focused`：兩次取樣之間切換 App 時記下的時間
    public mutating func observe(_ m: Machine, focused: [String: Date]) {
        let groups = ProcessGrouping.groups(m.procs, responsible: m.responsible)
        var tracked = m.apps.map { app in
            (id: ProcessGrouping.appBundle(of: app.bundlePath + "/") ?? app.bundlePath, frontmost: app.isFrontmost)
        }
        // Docker 沒開儀表板時不算一般 App，但吃記憶體的虛擬機器還在
        if let docker = groups.first(where: { $0.name == "Docker" && $0.bundlePath != nil }) {
            tracked.append((id: docker.id, frontmost: false))
        }
        var seen: [String: Date] = [:]
        for (id, frontmost) in tracked {
            let group = groups.first { $0.id == id }
            let inUse = frontmost || (group?.cpu ?? 0) >= CleanupPlanner.appBusyCPU
                || !(group.map { Set($0.pids).isDisjoint(with: m.audioPIDs) } ?? true)
            let last = inUse ? m.now : lastUsed[id] ?? m.now
            seen[id] = max(seen[id] ?? .distantPast, last, focused[id] ?? .distantPast)
        }
        // 結束的 App 不留紀錄，重開要重新起算
        lastUsed = seen
    }
}
