import Foundation
import Testing
@testable import DevDeckCore

private let home = "/Users/me"
private let now = Date(timeIntervalSince1970: 1_000_000)
private let GB: UInt64 = 1_073_741_824
private let old = now.timeIntervalSince1970 - 5 * 3600

private let ghostty = Proc(pid: 100, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty", footprint: 2 * GB)
private let shell = Proc(pid: 101, ppid: 100, path: "/bin/zsh", cwd: home)
private let nextDev = Proc(pid: 200, ppid: 101, startTime: old, path: "/opt/homebrew/bin/node",
                           cwd: home + "/projects/my-portfolio", footprint: GB / 2)

private func plan(_ procs: [Proc], listeners: [Listener] = [], sessions: [ClaudeSession] = [],
                  models: [OllamaModel] = [], apps: [RunningApp] = [],
                  lastActive: [ProcessIdentity: Date] = [:], selfPID: Int32 = 999_999) -> [CleanupItem] {
    CleanupPlanner.plan(Machine(procs: procs, listeners: listeners, sessions: sessions, models: models,
                                apps: apps, lastActive: lastActive, now: now, selfPID: selfPID, home: home))
}

@Suite struct DevServers {
    @Test func quietOldServerInProjectIsPreselected() throws {
        let items = plan([ghostty, shell, nextDev], listeners: [Listener(pid: 200, port: 3100)])
        let item = try #require(items.first { $0.kind == .devServer })
        #expect(item.title == "my-portfolio")
        #expect(item.detail.contains(":3100"))
        #expect(item.preselected)
        #expect(item.action == .terminate(nextDev.identity))
    }

    @Test func serverWithConnectionIsListedButNotPreselected() throws {
        let items = plan([ghostty, shell, nextDev], listeners: [Listener(pid: 200, port: 3100, connections: 2)])
        let item = try #require(items.first { $0.kind == .devServer })
        #expect(!item.preselected)
        #expect(item.caution != nil)
    }

    @Test(arguments: [
        (cpu: Double?.none, start: old, activeAgo: Double?.none),   // 還沒取樣到
        (cpu: Double?(40), start: old, activeAgo: nil),             // 忙碌中
        (cpu: Double?(0), start: now.timeIntervalSince1970 - 60, activeAgo: nil), // 剛啟動
        (cpu: Double?(0), start: old, activeAgo: Double?(60)),      // 一分鐘前還有人用
    ])
    func notPreselectedWhenMaybeInUse(cpu: Double?, start: Double, activeAgo: Double?) throws {
        var p = nextDev; p.cpu = cpu; p.startTime = start
        let active = activeAgo.map { [p.identity: now.addingTimeInterval(-$0)] } ?? [:]
        let items = plan([ghostty, shell, p], listeners: [Listener(pid: 200, port: 3100)], lastActive: active)
        #expect(try #require(items.first { $0.kind == .devServer }).preselected == false)
    }

    @Test func appInternalNodeIsNeverListed() {
        let raycast = Proc(pid: 300, path: "/Applications/Raycast.app/Contents/MacOS/Raycast")
        let backend = Proc(pid: 301, ppid: 300, startTime: old,
                           path: home + "/Library/Application Support/com.raycast.macos/node/bin/node", cwd: "/")
        let items = plan([raycast, backend], listeners: [Listener(pid: 301, port: 7265)])
        #expect(items.isEmpty)
    }

    @Test func appChildWithProjectLikeFolderIsStillNotListed() {
        let app = Proc(pid: 300, path: "/Applications/Some.app/Contents/MacOS/Some")
        let child = Proc(pid: 301, ppid: 300, startTime: old, path: "/usr/local/bin/node", cwd: home + "/stuff")
        #expect(plan([app, child], listeners: [Listener(pid: 301, port: 9000)]).isEmpty)
    }

    @Test func dockerPortsAreNeverTerminated() {
        let docker = Proc(pid: 400, path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend")
        let items = plan([docker], listeners: [Listener(pid: 400, port: 3000), Listener(pid: 400, port: 80)])
        #expect(items.isEmpty)
    }

    @Test func pythonFrameworkBundleDoesNotCountAsAnApp() {
        let py = Proc(pid: 500, ppid: 101, startTime: old,
                      path: "/opt/homebrew/Cellar/python@3.13/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python",
                      cwd: home + "/projects/api")
        let items = plan([ghostty, shell, py], listeners: [Listener(pid: 500, port: 8000)])
        #expect(items.map(\.title) == ["api"])
    }

    @Test func serverStartedByClaudeSessionIsNotPreselected() throws {
        let claude = Proc(pid: 600, ppid: 101, path: home + "/.local/share/claude/versions/2.1.341")
        var p = nextDev; p.ppid = 600
        let session = ClaudeSession(pid: 600, name: "s", cwd: p.cwd, status: .busy, statusSince: now)
        let items = plan([ghostty, shell, claude, p], listeners: [Listener(pid: 200, port: 3100)], sessions: [session])
        #expect(try #require(items.first { $0.kind == .devServer }).preselected == false)
    }

    @Test func otherUsersAndSelfAreNeverListed() {
        var other = nextDev; other.uid = 0
        #expect(plan([other], listeners: [Listener(pid: 200, port: 3100)]).isEmpty)
        #expect(plan([nextDev], listeners: [Listener(pid: 200, port: 3100)], selfPID: 200).isEmpty)
    }
}

@Suite struct Models_ {
    private let app = Proc(pid: 700, path: "/Applications/Ollama.app/Contents/MacOS/Ollama")
    private let serve = Proc(pid: 701, ppid: 700, path: "/Applications/Ollama.app/Contents/Resources/ollama")
    private let runner = Proc(pid: 702, ppid: 701, path: "/Applications/Ollama.app/Contents/Resources/llama-server",
                              footprint: 9 * GB)
    private let model = OllamaModel(name: "qwen2.5:latest", size: 5 * GB)

    @Test func idleModelIsUnloadedNotKilled() throws {
        let items = plan([app, serve, runner],
                         listeners: [Listener(pid: 701, port: 11434), Listener(pid: 702, port: 50143, connections: 1)],
                         models: [model])
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.action == .unloadModel("qwen2.5:latest"))
        #expect(item.bytes == 9 * GB)
        #expect(item.preselected)
    }

    @Test func modelWithClientIsNotPreselected() throws {
        let items = plan([app, serve, runner], listeners: [Listener(pid: 701, port: 11434, connections: 1)],
                         models: [model])
        #expect(try #require(items.first).preselected == false)
    }
}

@Suite struct Apps {
    private let spotify = Proc(pid: 800, path: "/Applications/Spotify.app/Contents/MacOS/Spotify", footprint: GB / 4)
    private let helper = Proc(pid: 801, ppid: 800,
                              path: "/Applications/Spotify.app/Contents/Frameworks/Spotify Helper (Renderer).app/Contents/MacOS/Spotify Helper (Renderer)",
                              footprint: GB)
    private func app(_ pid: Int32, _ name: String, _ id: String, front: Bool = false) -> RunningApp {
        RunningApp(pid: pid, bundleID: id, name: name, bundlePath: "/Applications/\(name).app", isFrontmost: front)
    }

    @Test func bigAppCountsItsHelpersAndIsPreselected() throws {
        let items = plan([spotify, helper], apps: [app(800, "Spotify", "com.spotify.client")])
        let item = try #require(items.first)
        #expect(item.bytes == GB + GB / 4)
        #expect(item.preselected)
        #expect(item.action == .quitApp(spotify.identity))
    }

    @Test func smallAppIsNotListed() {
        var h = helper; h.footprint = 0
        #expect(plan([spotify, h], apps: [app(800, "Spotify", "com.spotify.client")]).isEmpty)
    }

    @Test func frontmostBusyTerminalAndDockerAreNotPreselected() throws {
        let front = plan([spotify, helper], apps: [app(800, "Spotify", "com.spotify.client", front: true)])
        #expect(try #require(front.first).preselected == false)

        var busy = helper; busy.cpu = 30
        #expect(try #require(plan([spotify, busy], apps: [app(800, "Spotify", "com.spotify.client")]).first).preselected == false)

        let term = plan([ghostty], apps: [app(100, "Ghostty", "com.mitchellh.ghostty")])
        #expect(try #require(term.first).preselected == false)

        let docker = Proc(pid: 900, path: "/Applications/Docker.app/Contents/MacOS/Docker Desktop", footprint: GB)
        let d = try #require(plan([docker], apps: [app(900, "Docker", "com.docker.docker")]).first)
        #expect(!d.preselected)
        #expect(d.caution?.contains("容器") == true)
    }

    @Test func appHostingAClaudeSessionIsNotPreselected() throws {
        let host = Proc(pid: 950, path: "/Applications/Claude.app/Contents/MacOS/Claude", footprint: GB)
        let cli = Proc(pid: 951, ppid: 950, path: home + "/.local/share/claude/versions/2.1.341")
        let s = ClaudeSession(pid: 951, name: "s", cwd: home, status: .busy, statusSince: now)
        let items = plan([host, cli], sessions: [s], apps: [app(950, "Claude", "com.anthropic.claudefordesktop")])
        #expect(try #require(items.first { $0.kind == .app }).preselected == false)
    }
}

@Suite struct Sessions {
    private func claude(_ pid: Int32) -> Proc {
        Proc(pid: pid, ppid: 101, startTime: old, path: home + "/.local/share/claude/versions/2.1.341",
             footprint: GB / 4)
    }
    private func session(_ pid: Int32, _ status: SessionStatus) -> ClaudeSession {
        ClaudeSession(pid: pid, name: "name\(pid)", cwd: home + "/p", status: status,
                      statusSince: now.addingTimeInterval(-18 * 3600))
    }

    @Test func onlyIdleSessionsAreOfferedAndNeverPreselected() {
        let items = plan([claude(1001), claude(1002), claude(1003)],
                         sessions: [session(1001, .idle), session(1002, .busy), session(1003, .shell)])
        #expect(items.map(\.title) == ["name1001"])
        #expect(items.allSatisfy { !$0.preselected })
        #expect(items.first?.detail.contains("18") == true)
    }

    @Test func staleRecordWhosePidIsNowSomethingElseIsIgnored() {
        let other = Proc(pid: 1001, path: "/opt/homebrew/bin/node")
        #expect(plan([other], sessions: [session(1001, .idle)]).isEmpty)
    }
}

@Suite struct Revalidation {
    private func item(_ id: String, preselected: Bool, start: Double = 1) -> CleanupItem {
        CleanupItem(id: id, kind: .devServer, title: id, detail: "", bytes: 1, preselected: preselected,
                    caution: preselected ? nil : "有 1 個連線",
                    action: .terminate(ProcessIdentity(pid: 1, startTime: start)))
    }

    @Test func skipsGoneChangedOrReusedItems() {
        let selected = [item("gone", preselected: true), item("nowBusy", preselected: true),
                        item("reused", preselected: true), item("ok", preselected: true),
                        item("userPickedRisky", preselected: false)]
        let fresh = [item("nowBusy", preselected: false), item("reused", preselected: true, start: 2),
                     item("ok", preselected: true), item("userPickedRisky", preselected: false)]
        let r = CleanupPlanner.revalidate(selected: selected, fresh: fresh)
        #expect(r.run.map(\.id) == ["ok", "userPickedRisky"])
        #expect(r.skipped.map(\.item.id) == ["gone", "nowBusy", "reused"])
    }
}

@Suite struct UnverifiedOllamaTests {
    private let app = Proc(pid: 700, path: "/Applications/Ollama.app/Contents/MacOS/Ollama")
    private let serve = Proc(pid: 701, ppid: 700, path: "/Applications/Ollama.app/Contents/Resources/ollama")
    private let fake = [OllamaModel(name: "別人取的名字", size: 1 << 30)]

    @Test func peerOnTheOllamaPortThatIsNotYourOllamaAddsNothing() {
        let items = plan([app], listeners: [], models: fake)
        #expect(!items.contains { $0.kind == .model })
    }

    @Test func yourOwnOllamaListenerStillCounts() {
        let items = plan([app, serve], listeners: [Listener(pid: 701, port: 11434)], models: fake)
        #expect(items.contains { $0.kind == .model })
    }
}
