import Foundation

public enum CleanupPlanner {
    static let serverMinAge: TimeInterval = 30 * 60
    static let quietWindow: TimeInterval = 15 * 60
    static let busyCPU = 5.0
    static let appBusyCPU = 10.0
    static let appMinBytes: UInt64 = 500 * 1_048_576
    /// 閒置超過這麼久、又佔這麼多，才主動建議收掉
    public static let idleSuggestAfter: TimeInterval = 3600
    static let leftoverMinBytes: UInt64 = 200 * 1_048_576

    /// 終端機與編輯器：底下跑的伺服器仍算開發伺服器，但它們本身不預先勾選
    static let hostApps: Set<String> = ["Ghostty", "Terminal", "iTerm", "Warp", "kitty", "Alacritty",
                                        "WezTerm", "Visual Studio Code", "Cursor", "Zed", "Xcode"]
    static let devRuntimes: Set<String> = ["node", "bun", "deno", "ruby", "php", "java"]

    public static func plan(_ m: Machine) -> [CleanupItem] {
        let children = Dictionary(grouping: m.procs.values, by: \.ppid)
        let sessions = m.sessions.filter { s in
            m.procs[s.pid].map { ProcessGrouping.isClaudeCLI($0.path) } ?? false
        }
        let claude = Set(sessions.map(\.pid))
        let servers = devServers(m, children: children, claude: claude)
        let work = claude.union(servers.compactMap { pid(of: $0) })

        let bySize = [servers, modelItems(m), appItems(m, work: work)]
            .flatMap { $0.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) } }
        // 工作階段要看的是閒置多久，不是多大
        return bySize + sessionItems(m, sessions.sorted { $0.statusSince < $1.statusSince }, servers: servers)
    }

    /// 閒置很久又佔資源，大的排前面。只是建議，勾不勾仍照各項目自己的規則。
    public static func stale(_ items: [CleanupItem]) -> [CleanupItem] {
        items.filter { item in
            let minimum = item.kind == .app ? appMinBytes : leftoverMinBytes
            return (item.idleFor ?? 0) >= idleSuggestAfter && item.bytes >= minimum
        }
        .sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    public static func revalidate(selected: [CleanupItem], fresh: [CleanupItem])
        -> (run: [CleanupItem], skipped: [(item: CleanupItem, reason: String)]) {
        var run: [CleanupItem] = []
        var skipped: [(item: CleanupItem, reason: String)] = []
        for s in selected {
            guard let f = fresh.first(where: { $0.id == s.id }) else {
                skipped.append((s, "已經不在了")); continue
            }
            // 清單上沒看過的新警示一律不動手；同一種警示只是數字變了不算
            let kind = { (c: String?) in c?.filter { !$0.isNumber } }
            if f.action != s.action { skipped.append((s, "已經不是同一個程序")) }
            // 停 Docker 本來就不預勾，是使用者看過警示自己選的
            else if f.action != .stopDocker, let warning = f.caution, kind(warning) != kind(s.caution) { skipped.append((s, warning)) }
            else if s.preselected && !f.preselected { skipped.append((s, "狀態變了")) }
            else { run.append(f) }
        }
        return (run, skipped)
    }

    // MARK: - 共用

    private static func pid(of item: CleanupItem) -> Int32? {
        if case .terminate(let id) = item.action { return id.pid }
        return nil
    }

    private static func mayTouch(_ p: Proc, _ m: Machine) -> Bool {
        p.uid == m.uid && p.pid > 1 && p.pid != m.selfPID
            && !["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains { p.path.hasPrefix($0) }
    }

    private static func ancestors(_ pid: Int32, _ m: Machine) -> [Proc] {
        var result: [Proc] = []
        var seen: Set<Int32> = [pid]
        var current = m.procs[pid]
        while let c = current, let parent = m.procs[c.ppid], seen.insert(parent.pid).inserted {
            result.append(parent)
            current = parent
        }
        return result
    }

    private static func subtree(_ pid: Int32, _ children: [Int32: [Proc]], excluding: Set<Int32> = []) -> Set<Int32> {
        var seen = Set<Int32>()
        var stack = [pid]
        while let next = stack.popLast() {
            guard !excluding.contains(next), seen.insert(next).inserted else { continue }
            stack += (children[next] ?? []).map(\.pid)
        }
        return seen
    }

    private static func bytes(of pids: Set<Int32>, _ m: Machine) -> UInt64 {
        pids.reduce(0) { $0 + (m.procs[$1]?.footprint ?? 0) }
    }

    /// 工作階段的大小：整棵程序樹，扣掉清單上自己列一項的伺服器，避免重複計算
    public static func sessionBytes(_ pid: Int32, _ m: Machine, items: [CleanupItem]) -> UInt64 {
        let children = Dictionary(grouping: m.procs.values, by: \.ppid)
        let listed = Set(items.filter { $0.kind == .devServer }.compactMap { self.pid(of: $0) })
        return bytes(of: subtree(pid, children, excluding: listed), m)
    }

    private static func isModelServer(_ p: Proc) -> Bool { ["ollama", "llama-server"].contains(p.executable) }

    // MARK: - 開發伺服器

    private static func devServers(_ m: Machine, children: [Int32: [Proc]], claude: Set<Int32>) -> [CleanupItem] {
        let byPID = Dictionary(grouping: m.listeners, by: \.pid)
        let candidates = Set(byPID.keys.filter { isDevServer($0, m, claude: claude) })
        // reload／多 worker 的伺服器父子共用同一個埠：只列最上層，連線和忙碌看整棵樹
        let roots = candidates.filter { pid in !ancestors(pid, m).contains { candidates.contains($0.pid) } }

        return roots.compactMap { pid in
            guard let p = m.procs[pid] else { return nil }
            let tree = subtree(pid, children)
            let hostsSession = !tree.isDisjoint(with: claude)
            let listeners = tree.flatMap { byPID[$0] ?? [] }
            let fromClaude = ancestors(pid, m).contains { claude.contains($0.pid) }
            let connections = listeners.reduce(0) { $0 + $1.connections }
            let cpu = tree.reduce(0) { $0 + (m.procs[$1]?.cpu ?? 0) }
            let age = m.now.timeIntervalSince1970 - p.startTime
            let lastSeen = tree.compactMap { m.procs[$0].flatMap { m.lastActive[$0.identity] } }.max()
            let usedLately = lastSeen.map { m.now.timeIntervalSince($0) < quietWindow } ?? false
            let isService = m.services.contains(pid) || ancestors(pid, m).contains { m.services.contains($0.pid) }
            // 看得出沒在用才計閒置；剛開始觀察時從第一次看到起算，不是從啟動起算
            let quiet = connections == 0 && p.cpu != nil && cpu < busyCPU && !isService && !hostsSession && !m.unverified
            let idleSince = quiet ? lastSeen ?? m.firstSeen[p.identity] : nil
            let caution: String? =
                connections > 0 ? "有 \(connections) 個連線"
                : fromClaude ? "由 Claude 工作階段啟動"
                : hostsSession ? "底下有 Claude 工作階段"
                : isService ? "常駐服務，可能會自動重開"
                : m.unverified ? "無法判斷是否使用中"
                : p.cpu == nil ? "還在偵測"
                : cpu >= busyCPU ? "忙碌中"
                : age < serverMinAge ? "剛啟動不久"
                : usedLately ? "最近有人使用"
                : nil
            let ports = Set(listeners.map(\.port)).sorted().map { ":\($0)" }.joined(separator: " ")
            return CleanupItem(
                id: "server:\(pid)", kind: .devServer, title: (p.cwd as NSString).lastPathComponent,
                detail: "\(ports) · \(p.executable) · 開了 \(Format.duration(age))",
                bytes: bytes(of: subtree(pid, children, excluding: claude), m), preselected: caution == nil, caution: caution,
                action: .terminate(p.identity), idleFor: idleSince.map { m.now.timeIntervalSince($0) })
        }
    }

    private static func isDevServer(_ pid: Int32, _ m: Machine, claude: Set<Int32>) -> Bool {
        guard let p = m.procs[pid], mayTouch(p, m), !claude.contains(pid), !isModelServer(p),
              ProcessGrouping.appBundle(of: p.path) == nil else { return false }

        let chain = ancestors(pid, m)
        let fromClaude = chain.contains { claude.contains($0.pid) }
        let ownedByApp = chain.contains {
            guard let bundle = ProcessGrouping.appBundle(of: $0.path) else { return false }
            return !hostApps.contains(ProcessGrouping.appName(ofBundle: bundle))
        }
        if ownedByApp && !fromClaude { return false }

        // 只認「在自己某個專案資料夾裡跑的」程序
        guard p.cwd.hasPrefix(m.home + "/"), !p.cwd.hasPrefix(m.home + "/Library/"),
              !p.cwd.hasPrefix(m.home + "/.") else { return false }
        let runtime = p.executable.lowercased()
        return devRuntimes.contains(runtime) || runtime.hasPrefix("python") || p.path.hasPrefix(p.cwd + "/")
    }

    // MARK: - 本機模型

    private static func modelItems(_ machine: Machine) -> [CleanupItem] {
        // 11434 上不一定是你的 Ollama：連接埠看得到、卻不是你的 ollama 程序在監聽時，回應不採信
        var m = machine
        let ownServer = m.listeners.contains { $0.port == 11434 && m.procs[$0.pid]?.executable == "ollama" }
        if !m.portsUnknown && !ownServer { m.models = [] }
        let servers = m.procs.values.filter { isModelServer($0) && mayTouch($0, m) }
        let underOllama = servers.filter { p in ancestors(p.pid, m).contains { $0.executable == "ollama" } }
        func caution(clients: Int, procs: [Proc]) -> String? {
            if m.portsUnknown { return "無法判斷是否使用中" }
            if clients > 0 { return "有程式正在使用" }
            if procs.contains(where: { $0.cpu == nil }) { return "還在偵測" }
            return procs.reduce(0) { $0 + ($1.cpu ?? 0) } >= busyCPU ? "忙碌中" : nil
        }

        let apiClients = m.listeners
            .filter { $0.port == 11434 && m.procs[$0.pid]?.executable == "ollama" }
            .reduce(0) { $0 + $1.connections }
        let loadedBytes = underOllama.reduce(0) { $0 + $1.footprint }
        let ollamaRow = ProcessGrouping.groups(m.procs, responsible: m.responsible)
            .first { g in g.pids.contains { m.procs[$0]?.executable == "ollama" } }?.id
        var items = m.models.map { model in
            let why = caution(clients: apiClients, procs: underOllama)
            let bytes = m.models.count == 1 && loadedBytes > 0 ? loadedBytes : model.size
            return CleanupItem(id: "model:\(model.name)", kind: .model, title: model.name,
                               detail: "Ollama 已載入 · 卸載後下次使用再載入", bytes: bytes,
                               preselected: why == nil, caution: why, action: .unloadModel(model.name), group: ollamaRow)
        }

        // 不經 Ollama、自己開的 llama-server
        for p in servers where p.executable == "llama-server" && !underOllama.contains(p) {
            let own = m.listeners.filter { $0.pid == p.pid }
            guard let first = own.first else { continue }
            let why = caution(clients: own.reduce(0) { $0 + $1.connections }, procs: [p])
            items.append(CleanupItem(id: "llama:\(p.pid)", kind: .model, title: "llama-server",
                                     detail: ":\(first.port)", bytes: p.footprint, preselected: why == nil,
                                     caution: why, action: .terminate(p.identity), group: "cmd:llama-server"))
        }
        return items
    }

    // MARK: - 一般 App

    private static func appItems(_ m: Machine, work: Set<Int32>) -> [CleanupItem] {
        let groups = ProcessGrouping.groups(m.procs, responsible: m.responsible)
        var seen = Set<String>()
        let items: [CleanupItem] = m.apps.compactMap { app in
            // 有些 App 的視窗程式包在裡面一層，一律對到最外層
            let bundle = ProcessGrouping.appBundle(of: app.bundlePath + "/") ?? app.bundlePath
            guard !bundle.hasPrefix("/System/"), app.bundleID != "com.apple.finder",
                  ProcessGrouping.appName(ofBundle: bundle) != "Docker",
                  let p = m.procs[app.pid], mayTouch(p, m),
                  let group = groups.first(where: { $0.id == bundle }), group.footprint >= appMinBytes,
                  !(app.name == "Ollama" && !m.models.isEmpty), seen.insert(bundle).inserted else { return nil }

            let members = Set(group.pids)
            let hostsWork = work.contains { pid in ancestors(pid, m).contains { members.contains($0.pid) } }
            let caution: String? =
                app.isFrontmost ? "正在使用中"
                : !members.isDisjoint(with: m.audioPIDs) ? "正在播放或通話"
                : m.unverified ? "無法判斷是否使用中"
                : hostApps.contains(ProcessGrouping.appName(ofBundle: bundle)) ? "裡面可能有工作在跑"
                : hostsWork ? "裡面有工作階段或伺服器在跑"
                : group.cpu == nil ? "還在偵測"
                : group.cpu! >= appBusyCPU ? "忙碌中" : nil
            return CleanupItem(id: "app:\(app.bundleID)", kind: .app, title: app.name,
                               detail: group.pids.count > 1 ? "\(group.pids.count) 個程序" : "App",
                               bytes: group.footprint, preselected: caution == nil, caution: caution,
                               action: .quitApp(p.identity), group: bundle,
                               idleFor: caution == nil ? m.lastUsed[bundle].map { m.now.timeIntervalSince($0) } : nil)
        }
        return items + dockerItem(m, groups)
    }

    /// 記憶體在虛擬機器上，關視窗沒有用，要用 Docker 自己的停止指令
    private static func dockerItem(_ m: Machine, _ groups: [AppGroup]) -> [CleanupItem] {
        guard let group = groups.first(where: { $0.name == "Docker" && $0.bundlePath != nil }),
              group.footprint >= appMinBytes, m.containers != nil || group.pids.contains(where: {
                  m.procs[$0].map { mayTouch($0, m) } ?? false
              }) else { return [] }
        let caution = m.containers.map { "會停掉 \($0) 個容器" } ?? "結束會停掉所有容器"
        return [CleanupItem(id: "docker", kind: .app, title: "Docker", detail: "虛擬機器與引擎",
                            bytes: group.footprint, preselected: false, caution: caution, action: .stopDocker,
                            group: group.id, idleFor: m.lastUsed[group.id].map { m.now.timeIntervalSince($0) })]
    }

    // MARK: - Claude 工作階段

    private static func sessionItems(_ m: Machine, _ sessions: [ClaudeSession],
                                     servers: [CleanupItem]) -> [CleanupItem] {
        sessions.compactMap { s in
            guard s.status == .idle, let p = m.procs[s.pid], mayTouch(p, m) else { return nil }
            let folder = (s.cwd as NSString).lastPathComponent
            return CleanupItem(
                id: "session:\(s.pid)", kind: .claudeSession, title: s.name,
                detail: "閒置 \(Format.duration(m.now.timeIntervalSince(s.statusSince))) · \(folder)",
                bytes: sessionBytes(s.pid, m, items: servers), preselected: false, caution: nil,
                action: .terminate(p.identity), idleFor: m.now.timeIntervalSince(s.statusSince))
        }
    }
}
