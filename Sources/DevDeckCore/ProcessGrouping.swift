import Foundation

public struct AppGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var bundlePath: String?
    public var pids: [Int32]
    public var footprint: UInt64
    public var cpu: Double?
    public init(id: String, name: String, bundlePath: String?, pids: [Int32], footprint: UInt64, cpu: Double?) {
        self.id = id; self.name = name; self.bundlePath = bundlePath
        self.pids = pids; self.footprint = footprint; self.cpu = cpu
    }
}

public enum ProcessGrouping {
    /// 最外層的 .app。Homebrew／官方 Python 的直譯器本身包成 Python.app，不能當成一個 App。
    public static func appBundle(of path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<r.lowerBound]) + ".app"
        return (bundle as NSString).lastPathComponent == "Python.app" ? nil : bundle
    }

    public static func appName(ofBundle bundle: String) -> String {
        ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    public static func isClaudeCLI(_ path: String) -> Bool {
        path.contains("/claude/versions/") || (path as NSString).lastPathComponent == "claude"
    }

    /// Helper 併回主 App；系統代管的程序（虛擬機器、網頁內容）併回負責它的 App
    public static func groups(_ procs: [Int32: Proc], responsible: [Int32: Int32]) -> [AppGroup] {
        var groups: [String: AppGroup] = [:]
        for p in procs.values {
            var bundle = appBundle(of: p.path)
            if bundle == nil, p.path.hasPrefix("/System/"), let owner = responsible[p.pid].flatMap({ procs[$0] }) {
                bundle = appBundle(of: owner.path)
            }
            let id: String, name: String
            if let bundle { (id, name) = (bundle, appName(ofBundle: bundle)) }
            else if isClaudeCLI(p.path) { (id, name) = ("claude-code", "Claude Code") }
            else { (id, name) = ("cmd:" + p.executable, p.executable) }

            var g = groups[id] ?? AppGroup(id: id, name: name, bundlePath: bundle, pids: [], footprint: 0, cpu: nil)
            g.pids.append(p.pid)
            g.footprint += p.footprint
            if let cpu = p.cpu { g.cpu = (g.cpu ?? 0) + cpu }
            groups[id] = g
        }
        return groups.values.sorted { ($0.footprint, $1.name) > ($1.footprint, $0.name) }
    }
}
