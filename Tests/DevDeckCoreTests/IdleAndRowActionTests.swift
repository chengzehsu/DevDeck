import Foundation
import Testing
@testable import DevDeckCore

private let home = "/Users/me"
private let now = Date(timeIntervalSince1970: 1_000_000)
private let GB: UInt64 = 1_073_741_824
private let MB: UInt64 = 1_048_576

private let notionPath = "/Applications/Notion.app"
private let notion = Proc(pid: 300, path: notionPath + "/Contents/MacOS/Notion", footprint: GB)
private let notionApp = RunningApp(pid: 300, bundleID: "notion", name: "Notion", bundlePath: notionPath)

private func machine(_ procs: [Proc], listeners: [Listener] = [], sessions: [ClaudeSession] = [],
                     models: [OllamaModel] = [], apps: [RunningApp] = []) -> Machine {
    Machine(procs: procs, listeners: listeners, sessions: sessions, models: models, apps: apps,
            now: now, selfPID: 999_999, home: home)
}

private func hoursAgo(_ h: Double) -> Date { now.addingTimeInterval(-h * 3600) }

@Suite struct UnreadablePorts {
    @Test func saysUnreadableInsteadOfNone() {
        var m = machine([notion])
        m.portsUnknown = true
        #expect(PortSummary.make(m, items: []).unreadable)
    }

    @Test func modelIsNotPreselectedWhenClientsAreUnknown() throws {
        var m = machine([Proc(pid: 400, path: "/usr/local/bin/ollama", footprint: GB)],
                        models: [OllamaModel(name: "qwen", size: GB)])
        m.portsUnknown = true
        let item = try #require(CleanupPlanner.plan(m).first)
        #expect(!item.preselected)
        #expect(item.caution == "無法判斷是否使用中")
    }
}

@Suite struct RowActions {
    @Test func appItemPointsAtItsMemoryRow() throws {
        let m = machine([notion], apps: [notionApp])
        let row = try #require(ProcessGrouping.groups(m.procs, responsible: [:]).first)
        #expect(CleanupPlanner.plan(m).first?.group == row.id)
    }

    @Test func loadedModelPointsAtTheOllamaRow() throws {
        let server = Proc(pid: 400, path: "/Applications/Ollama.app/Contents/Resources/ollama", footprint: GB)
        let m = machine([server], listeners: [Listener(pid: 400, port: 11434)], models: [OllamaModel(name: "qwen", size: GB)])
        let row = try #require(ProcessGrouping.groups(m.procs, responsible: [:]).first)
        #expect(CleanupPlanner.plan(m).first?.group == row.id)
    }
}

@Suite struct IdleAndHeavy {
    private func appPlan(lastUsed: Date?) -> [CleanupItem] {
        var m = machine([notion], apps: [notionApp])
        if let lastUsed { m.lastUsed = [notionPath: lastUsed] }
        return CleanupPlanner.plan(m)
    }

    @Test func appUntouchedForAnHourIsSuggested() throws {
        let item = try #require(CleanupPlanner.stale(appPlan(lastUsed: hoursAgo(3))).first)
        #expect(item.title == "Notion")
        #expect(item.idleFor == TimeInterval(3 * 3600))
    }

    @Test func recentlyUsedOrNeverObservedIsNotSuggested() {
        #expect(CleanupPlanner.stale(appPlan(lastUsed: hoursAgo(0.5))).isEmpty)
        #expect(CleanupPlanner.stale(appPlan(lastUsed: nil)).isEmpty)
    }

    @Test func longIdleSessionIsSuggestedButStillUnchecked() throws {
        let claude = Proc(pid: 500, path: "/Users/me/.local/share/claude/versions/2.0.0", footprint: 260 * MB)
        let session = ClaudeSession(pid: 500, name: "bot", cwd: home, status: .idle, statusSince: hoursAgo(18))
        let item = try #require(CleanupPlanner.stale(CleanupPlanner.plan(machine([claude], sessions: [session]))).first)
        #expect(item.idleFor == TimeInterval(18 * 3600))
        #expect(!item.preselected)
    }

    @Test func quietServerCountsFromWhenItWasLastUsed() throws {
        let server = Proc(pid: 600, startTime: now.timeIntervalSince1970 - 9 * 3600, path: "/opt/homebrew/bin/node",
                          cwd: home + "/projects/web", footprint: 300 * MB)
        var m = machine([server], listeners: [Listener(pid: 600, port: 3000)])
        // 剛開始觀察：不能把「開了 9 小時」當成「閒置 9 小時」
        m.firstSeen = [server.identity: now]
        #expect(CleanupPlanner.stale(CleanupPlanner.plan(m)).isEmpty)
        m.firstSeen = [server.identity: hoursAgo(5)]
        m.lastActive = [server.identity: hoursAgo(2)]
        #expect(CleanupPlanner.stale(CleanupPlanner.plan(m)).first?.idleFor == TimeInterval(2 * 3600))
    }
}

@Suite struct Activity {
    private func observe(_ log: inout ActivityLog, at date: Date, frontmost: Bool = false, cpu: Double = 0,
                         audio: Set<Int32> = [], running: Bool = true) -> Date? {
        var app = notionApp
        app.isFrontmost = frontmost
        var proc = notion
        proc.cpu = cpu
        var m = machine(running ? [proc] : [], apps: running ? [app] : [])
        m.now = date
        m.audioPIDs = audio
        log.observe(m, focused: [:])
        return log.lastUsed[notionPath]
    }

    @Test func countsFromFirstSightUntilUsedAgain() {
        var log = ActivityLog()
        #expect(observe(&log, at: hoursAgo(4)) == hoursAgo(4))
        #expect(observe(&log, at: hoursAgo(3)) == hoursAgo(4))
        #expect(observe(&log, at: hoursAgo(2), frontmost: true) == hoursAgo(2))
        #expect(observe(&log, at: hoursAgo(1.5), cpu: 30) == hoursAgo(1.5))
        #expect(observe(&log, at: hoursAgo(1), audio: [300]) == hoursAgo(1))
        #expect(observe(&log, at: now, running: false) == nil)
    }

    @Test func switchingToAnAppBetweenSamplesCounts() {
        var log = ActivityLog()
        _ = observe(&log, at: hoursAgo(4))
        var m = machine([notion], apps: [notionApp])
        m.now = now
        log.observe(m, focused: [notionPath: hoursAgo(1)])
        #expect(log.lastUsed[notionPath] == hoursAgo(1))
    }
}

@Suite struct IdleEdges {
    @Test func aWorkerUsedRecentlyKeepsTheServerBusy() {
        func python(_ pid: Int32, _ ppid: Int32) -> Proc {
            Proc(pid: pid, ppid: ppid, startTime: now.timeIntervalSince1970 - 9 * 3600,
                 path: "/opt/homebrew/bin/python3", cwd: home + "/projects/api", footprint: 300 * MB)
        }
        let root = python(700, 1), worker = python(701, 700)
        var m = machine([root, worker], listeners: [Listener(pid: 700, port: 8000), Listener(pid: 701, port: 8000)])
        m.firstSeen = [root.identity: hoursAgo(5)]
        m.lastActive = [worker.identity: hoursAgo(0.2)]
        #expect(CleanupPlanner.stale(CleanupPlanner.plan(m)).isEmpty)
    }

    @Test func dockerIsTrackedWithoutADashboardWindow() {
        let backend = Proc(pid: 800, path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", footprint: GB)
        var log = ActivityLog()
        var m = machine([backend])
        m.now = hoursAgo(2)
        log.observe(m, focused: [:])
        #expect(log.lastUsed["/Applications/Docker.app"] == hoursAgo(2))
    }
}
