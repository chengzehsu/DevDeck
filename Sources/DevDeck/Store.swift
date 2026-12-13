import AppKit
import DevDeckCore
import SwiftUI

enum Tab: String, CaseIterable {
    case memory = "記憶體", network = "網速", ports = "Port", sessions = "工作階段"
}

struct TrafficRow: Identifiable {
    var id: String
    var name: String
    var bundlePath: String?
    var down: Double
    var up: Double
}

struct SessionRow: Identifiable {
    var id: Int32
    var name: String
    var folder: String
    var status: SessionStatus
    var since: Date
    var bytes: UInt64
}

/// 清理完成當下的紀錄，之後不再跟著即時狀態變動
struct CleanupReport {
    var closed: [String]
    var stillRunning: [String]
    var skipped: [(title: String, reason: String)]
    /// 實測前後差值，不是預估
    var freed: Int64
}

enum PanelMode {
    case dashboard
    case review(items: [CleanupItem], selected: Set<String>)
    case running
    case done(CleanupReport)
}

struct Snapshotted {
    var machine: Machine
    var items: [CleanupItem]
}

/// 所有系統取樣都在這裡，不佔主執行緒
actor Sampler {
    private let processes = ProcessSampler()
    private var lastActive: [ProcessIdentity: Date] = [:]
    private var firstSeen: [ProcessIdentity: Date] = [:]
    private var activity = ActivityLog()

    func sample(apps: [RunningApp], focused: [String: Date] = [:]) -> Snapshotted {
        let now = Date()
        let procs = processes.sample(now: now)
        let listeners = Sources.listeners()
        let byPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        for l in listeners ?? [] {
            guard let p = byPID[l.pid] else { continue }
            if firstSeen[p.identity] == nil { firstSeen[p.identity] = now }
            if l.connections > 0 || (p.cpu ?? 0) >= 5 { lastActive[p.identity] = now }
        }
        var machine = Machine(
            procs: procs, listeners: listeners ?? [], sessions: Sources.claudeSessions(), models: Sources.ollamaModels(),
            apps: apps, lastActive: lastActive, responsible: ProcessSampler.responsible(procs),
            now: now, selfPID: getpid(), uid: getuid(), home: Sources.home)
        if procs.contains(where: { $0.path.contains("/Docker.app/") }) { machine.containers = Sources.runningContainers() }
        let audio = Sources.audioPIDs()
        let services = Sources.servicePIDs()
        machine.audioPIDs = audio ?? []
        machine.services = services ?? []
        machine.unverified = audio == nil || services == nil || listeners == nil
        machine.portsUnknown = listeners == nil
        machine.firstSeen = firstSeen
        activity.observe(machine, focused: focused)
        machine.lastUsed = activity.lastUsed
        return Snapshotted(machine: machine, items: CleanupPlanner.plan(machine))
    }
}

/// 第一次掃紀錄要好幾秒，獨立一條佇列，不擋畫面上的即時數字
actor TokenSampler {
    private let scanner = TokenScanner()
    func daily() -> [DayTokens] { scanner.daily() }
}

@MainActor
final class Store: ObservableObject {
    @Published var host = HostStats()
    @Published var cpuHistory: [Double] = []
    @Published var quota: Quota?
    @Published var tokens: [DayTokens] = []
    @Published var groups: [AppGroup] = []
    @Published var traffic: [TrafficRow] = []
    @Published var downHistory: [Double] = []
    @Published var upHistory: [Double] = []
    @Published var trafficUnreadable = false
    /// 各 App 的清單量到第一次了沒
    @Published var trafficMeasured = false
    @Published var ports = PortSummary(rows: [], claudePorts: 0)
    @Published var sessions: [SessionRow] = []
    @Published var items: [CleanupItem] = []
    @Published var tab: Tab = .memory
    @Published var mode: PanelMode = .dashboard
    @Published var now = Date()
    /// 面板每打開一次加一，給進場動作當觸發
    @Published var openCount = 0
    /// 還沒做過第一次完整取樣
    @Published var loading = true
    /// GitHub 上比現在新的版本號
    @Published var newVersion: String?

    private let hostSampler = HostSampler()
    private let sampler = Sampler()
    private let tokenSampler = TokenSampler()
    private var focused: [String: Date] = [:]
    private var panelVisible = false
    private var loops: [Task<Void, Never>] = []
    private var totalTracker = RateTracker()

    init() { start() }

    /// 離線截圖用：只放資料，不取樣
    init(preview: Void) { loading = false }

    private func start() {
        // 記下剛離開哪個 App：閒置時間從那一刻起算，不用靠取樣剛好撞到
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let path = app?.bundleURL?.path else { return }
                let bundle = ProcessGrouping.appBundle(of: path + "/") ?? path
                MainActor.assumeIsolated { self?.focused[bundle] = Date() }
            }
        }
        // 一天查一次有沒有新版；查不到就不提示
        loops.append(Task { [weak self] in
            guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            else { return }
            while !Task.isCancelled {
                let request = URLRequest(url: UpdateCheck.api, timeoutInterval: 10)
                let data = await Task.detached { LocalHTTP.data(for: request, deadline: 15) }.value
                if let found = data.flatMap({ UpdateCheck.newVersion(in: $0, current: current) }) {
                    self?.newVersion = found
                }
                try? await Task.sleep(for: .seconds(86_400))
            }
        })
        // 輕量：選單列圖示要用的數字
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.sampleHost()
                try? await Task.sleep(for: .seconds(3))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.panelVisible {
                    await self.measureNetwork()
                    // 量不到時不要連續重試
                    if self.trafficUnreadable { try? await Task.sleep(for: .seconds(3)) }
                } else {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        })
        // 整機網速：每秒讀一次網卡計數（很輕），和活動監視器一樣是 1 秒的瞬間值
        loops.append(Task { [weak self] in
            var extra: String?
            var extraAt = -100.0
            while !Task.isCancelled {
                guard let self else { return }
                if self.panelVisible {
                    let uptime = ProcessInfo.processInfo.systemUptime
                    let refresh = uptime - extraAt > 30
                    let reading = await Task.detached { (Sources.interfaceCounters(), refresh ? Sources.extraInterface() : nil) }.value
                    if refresh { extra = reading.1; extraAt = uptime }
                    self.addTotal(reading.0, extra: extra, at: ProcessInfo.processInfo.systemUptime)
                } else {
                    self.totalTracker.reset()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        })
        // 重量：面板開著時快，關著時只為了追蹤伺服器有沒有人用
        loops.append(Task { [weak self] in
            var idleTicks = 0
            while !Task.isCancelled {
                guard let self else { return }
                if self.panelVisible || idleTicks >= 30 {
                    idleTicks = 0
                    await self.refresh()
                } else {
                    idleTicks += 1
                }
                try? await Task.sleep(for: .seconds(2))
            }
        })
    }

    func setPanelVisible(_ visible: Bool) {
        // 核對視窗模式：選單列面板關掉時，浮著的視窗還看得到
        if !visible && LaunchMode.opensWindow(CommandLine.arguments) { return }
        guard visible != panelVisible else { return }
        panelVisible = visible
        if visible {
            openCount += 1
            sampleHost()
            Task { await refresh() }
            Task { tokens = await tokenSampler.daily() }
        } else {
            // 關掉面板就丟掉清單：下次打開要看當下的狀態，不能拿舊清單按確認
            switch mode {
            case .review, .done: mode = .dashboard
            case .dashboard, .running: break
            }
            traffic = []
            downHistory = []
            upHistory = []
            totalTracker.reset()
            trafficMeasured = false
            trafficUnreadable = false
        }
    }

    private func sampleHost() {
        now = Date()
        host = hostSampler.sample()
        cpuHistory = Array((cpuHistory + [host.cpu]).suffix(40))
        quota = Sources.quota()
    }

    private func refresh() async {
        let shot = await sampler.sample(apps: Sources.runningApps(), focused: focused)
        apply(shot)
    }

    private func addTotal(_ counters: [InterfaceCounters]?, extra: String?, at: Double) {
        guard panelVisible else { return }
        guard let counters else {
            totalTracker.reset()
            downHistory = []
            upHistory = []
            return
        }
        guard let rate = totalTracker.add(counters, extra: extra, at: at) else { return }
        downHistory = Array((downHistory + [rate.down]).suffix(60))
        upHistory = Array((upHistory + [rate.up]).suffix(60))
    }

    /// 各程式的流量：獨立於其他取樣，一次要好幾秒，不能擋住清單和清理
    private func measureNetwork() async {
        let opened = openCount
        // 第一次量短一點，打開面板不用等太久；之後和活動監視器一樣 5 秒
        let seconds: UInt64 = trafficMeasured ? 5 : 2
        let sample = await Task.detached { Sources.network(seconds: seconds) }.value
        // 量到一半面板關過，這筆就不要了
        guard panelVisible, opened == openCount else { return }
        guard let sample else {
            // 舊數字留著會被當成現在的
            trafficUnreadable = true
            traffic = []
            return
        }
        trafficUnreadable = false
        trafficMeasured = true
        traffic = groups.compactMap { g -> TrafficRow? in
            let used = g.pids.compactMap { sample.programs[$0] }
            let down = Double(used.reduce(0) { $0 + $1.bytesIn })
            let up = Double(used.reduce(0) { $0 + $1.bytesOut })
            return down + up >= 1024 ? TrafficRow(id: g.id, name: g.name, bundlePath: g.bundlePath,
                                                  down: down, up: up) : nil
        }
        .sorted { $0.down + $0.up > $1.down + $1.up }
    }

    func apply(_ shot: Snapshotted) {
        let m = shot.machine
        groups = ProcessGrouping.groups(m.procs, responsible: m.responsible)
        items = shot.items
        ports = PortSummary.make(m, items: shot.items)
        sessions = m.sessions.compactMap { s in
            guard let p = m.procs[s.pid], ProcessGrouping.isClaudeCLI(p.path) else { return nil }
            let bytes = CleanupPlanner.sessionBytes(p.pid, m, items: shot.items)
            return SessionRow(id: s.pid, name: s.name, folder: (s.cwd as NSString).lastPathComponent,
                              status: s.status, since: s.statusSince, bytes: bytes)
        }.sorted { ($0.status == .idle ? 1 : 0, $0.since) < ($1.status == .idle ? 1 : 0, $1.since) }

        loading = false
    }

    // MARK: - 清理

    /// 清單在這一刻凍結，勾選時不會跳動
    func openReview() {
        mode = .review(items: items, selected: Set(items.filter(\.preselected).map(\.id)))
    }

    /// 從某一列按「關閉」：確認清單只放那幾項，而且已經勾好
    func openReview(only ids: Set<String>) {
        let chosen = items.filter { ids.contains($0.id) }
        mode = .review(items: chosen, selected: Set(chosen.map(\.id)))
    }

    /// 從閒置警示進來：只列建議的項目，勾不勾照各項目自己的規則
    func openIdleReview() {
        let chosen = CleanupPlanner.stale(items)
        mode = .review(items: chosen, selected: Set(chosen.filter(\.preselected).map(\.id)))
    }

    func toggle(_ id: String) {
        guard case .review(let items, var selected) = mode else { return }
        if selected.remove(id) == nil { selected.insert(id) }
        mode = .review(items: items, selected: selected)
    }

    func runCleanup() {
        guard case .review(let shown, let selected) = mode else { return }
        let chosen = shown.filter { selected.contains($0.id) }
        mode = .running
        Task {
            // 動手前重新取樣，狀態變了的就跳過
            let before = hostSampler.sample().memUsed
            let fresh = await sampler.sample(apps: Sources.runningApps(), focused: focused)
            let plan = CleanupPlanner.revalidate(selected: chosen, fresh: fresh.items)
            var failed = Set<String>()
            for item in plan.run where !(await perform(item.action)) { failed.insert(item.id) }

            try? await Task.sleep(for: .seconds(5))
            let after = await sampler.sample(apps: Sources.runningApps(), focused: focused)
            var closed: [String] = []
            var alive: [String] = []
            for item in plan.run {
                let gone: Bool
                switch item.action {
                case .terminate(let id), .quitApp(let id): gone = ProcessSampler.identity(of: id.pid) != id
                case .unloadModel(let name): gone = !after.machine.models.contains { $0.name == name }
                case .stopDocker: gone = !after.items.contains { $0.id == item.id }
                }
                if gone && !failed.contains(item.id) { closed.append(item.title) } else { alive.append(item.title) }
            }
            apply(after)
            mode = .done(CleanupReport(
                closed: closed, stillRunning: alive,
                skipped: plan.skipped.map { ($0.item.title, $0.reason) },
                freed: Int64(before) - Int64(hostSampler.sample().memUsed)))
        }
    }

    /// 只送正常結束的訊號，不強制砍除
    private func perform(_ action: CleanupAction) async -> Bool {
        switch action {
        case .terminate(let id):
            return ProcessSampler.identity(of: id.pid) == id && kill(id.pid, SIGTERM) == 0
        case .quitApp(let id):
            guard ProcessSampler.identity(of: id.pid) == id,
                  let app = NSRunningApplication(processIdentifier: id.pid) else { return false }
            return app.terminate()
        case .unloadModel(let name):
            return await Task.detached { Sources.unload(model: name) }.value
        case .stopDocker:
            return await Task.detached { Sources.stopDocker() }.value
        }
    }
}
