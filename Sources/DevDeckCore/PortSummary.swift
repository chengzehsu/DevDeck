import Foundation

public struct PortRow: Identifiable, Equatable, Sendable {
    public var id: Int32
    public var ports: [Int]
    public var title: String
    public var owner: String
    public var connections: Int
    public var cleanupID: String?
    public var bundlePath: String?
    public init(id: Int32, ports: [Int], title: String, owner: String, connections: Int,
                cleanupID: String? = nil, bundlePath: String? = nil) {
        self.id = id; self.ports = ports; self.title = title; self.owner = owner
        self.connections = connections; self.cleanupID = cleanupID; self.bundlePath = bundlePath
    }
}

extension PortRow {
    /// 給畫面用的字串；直接把 Int 插進 SwiftUI 的 Text 會變成「:11,434」
    public var label: String { ":\(ports.first ?? 0)" }
}

public struct PortSummary: Equatable, Sendable {
    public var rows: [PortRow]
    /// 每個 Claude 工作階段固定開幾個本機埠，逐列列出只是雜訊，收成一個數字
    public var claudePorts: Int
    /// 查不到 Port 資料，畫面不能寫「沒有」
    public var unreadable: Bool
    /// 清單裡的 Port 總數（一列可能有好幾個）
    public var listedPorts: Int { rows.reduce(0) { $0 + $1.ports.count } }
    public init(rows: [PortRow], claudePorts: Int, unreadable: Bool = false) {
        self.rows = rows; self.claudePorts = claudePorts; self.unreadable = unreadable
    }

    public static func make(_ m: Machine, items: [CleanupItem]) -> PortSummary {
        var claudePorts = 0
        var rows: [PortRow] = []
        let servers = Set(items.filter { $0.kind == .devServer }.compactMap { Int32($0.id.dropFirst("server:".count)) })
        // 父子共用埠的伺服器併成一列，掛在清單上那個最上層程序
        func owner(_ pid: Int32) -> Int32 {
            var current = pid
            var seen: Set<Int32> = []
            while let p = m.procs[current], seen.insert(current).inserted {
                if servers.contains(current) { return current }
                current = p.ppid
            }
            return pid
        }
        for (pid, listeners) in Dictionary(grouping: m.listeners, by: { owner($0.pid) }) {
            guard let p = m.procs[pid] else { continue }
            if ProcessGrouping.isClaudeCLI(p.path) {
                claudePorts += listeners.count
                continue
            }
            let item = items.first { $0.id == "server:\(pid)" || $0.id == "llama:\(pid)" }
            // 自己不在 App 裡的輔助程序，用啟動它的 App 命名（終端機除外，那只是你開它的地方）
            let bundle = ProcessGrouping.appBundle(of: p.path) ?? launcher(of: p, in: m)
            let appName = bundle.map(ProcessGrouping.appName)
            let title = item?.title ?? (appName == "Docker" ? "Docker 容器" : appName ?? p.executable)
            rows.append(PortRow(id: pid, ports: Set(listeners.map(\.port)).sorted(), title: title, owner: p.executable,
                                connections: listeners.reduce(0) { $0 + $1.connections },
                                cleanupID: item?.id, bundlePath: bundle))
        }
        // 可以收的排前面
        rows.sort { ($0.cleanupID == nil ? 1 : 0, $0.ports.first ?? 0) < ($1.cleanupID == nil ? 1 : 0, $1.ports.first ?? 0) }
        return PortSummary(rows: rows, claudePorts: claudePorts, unreadable: m.portsUnknown)
    }

    private static func launcher(of proc: Proc, in m: Machine) -> String? {
        var seen: Set<Int32> = [proc.pid]
        var current = proc
        while let parent = m.procs[current.ppid], seen.insert(parent.pid).inserted {
            if let bundle = ProcessGrouping.appBundle(of: parent.path),
               !CleanupPlanner.hostApps.contains(ProcessGrouping.appName(ofBundle: bundle)) { return bundle }
            current = parent
        }
        return nil
    }
}
