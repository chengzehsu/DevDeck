import Foundation
import Testing
@testable import DevDeckCore

private let home = "/Users/me"
private let now = Date(timeIntervalSince1970: 1_000_000)
private let GB: UInt64 = 1_073_741_824
private let old = now.timeIntervalSince1970 - 5 * 3600

private let parent = Proc(pid: 200, startTime: old, path: "/opt/homebrew/bin/python3",
                          cwd: home + "/projects/api", footprint: GB / 8)
private let worker = Proc(pid: 201, ppid: 200, startTime: old, path: "/opt/homebrew/bin/python3",
                          cwd: home + "/projects/api", footprint: GB / 2)
private let shared = [Listener(pid: 200, port: 8000), Listener(pid: 201, port: 8000, connections: 2)]

private func machine(_ procs: [Proc], listeners: [Listener] = [], sessions: [ClaudeSession] = [],
                     apps: [RunningApp] = [], audio: Set<Int32> = [], services: Set<Int32> = []) -> Machine {
    var m = Machine(procs: procs, listeners: listeners, sessions: sessions, apps: apps, now: now,
                    selfPID: 999_999, home: home)
    m.audioPIDs = audio
    m.services = services
    return m
}

@Suite struct ReviewFindings {
    @Test func parentAndWorkerSharingASocketAreOneItemThatSeesTheConnections() throws {
        let items = CleanupPlanner.plan(machine([parent, worker], listeners: shared))
        let item = try #require(items.first { $0.kind == .devServer })
        #expect(items.filter { $0.kind == .devServer }.count == 1)
        #expect(item.id == "server:200")
        #expect(!item.preselected)
        #expect(item.caution == "有 2 個連線")
        #expect(item.bytes == GB / 8 + GB / 2)
    }

    @Test func appPlayingAudioIsNotPreselected() throws {
        let spotify = Proc(pid: 300, path: "/Applications/Spotify.app/Contents/MacOS/Spotify", footprint: GB)
        let helper = Proc(pid: 301, ppid: 300, path: "/Applications/Spotify.app/Contents/Frameworks/Helper")
        let app = RunningApp(pid: 300, bundleID: "com.spotify.client", name: "Spotify",
                             bundlePath: "/Applications/Spotify.app", isFrontmost: false)
        let item = try #require(CleanupPlanner.plan(machine([spotify, helper], apps: [app], audio: [301])).first)
        #expect(!item.preselected)
        #expect(item.caution == "正在播放或通話")
    }

    @Test func launchdServiceIsNotPreselected() throws {
        let items = CleanupPlanner.plan(machine([parent], listeners: [Listener(pid: 200, port: 8000)], services: [200]))
        let item = try #require(items.first)
        #expect(!item.preselected)
        #expect(item.caution == "常駐服務，可能會自動重開")
    }

    @Test func manualPickIsSkippedWhenANewWarningAppeared() {
        func item(_ caution: String?) -> CleanupItem {
            CleanupItem(id: "server:200", kind: .devServer, title: "api", detail: "", bytes: 1,
                        preselected: false, caution: caution, action: .terminate(parent.identity))
        }
        #expect(CleanupPlanner.revalidate(selected: [item("剛啟動不久")], fresh: [item("有 1 個連線")]).run.isEmpty)
        #expect(CleanupPlanner.revalidate(selected: [item(nil)], fresh: [item("忙碌中")]).run.isEmpty)
        // 使用者看過同一種警示還是勾了：照做，數字變動不算
        #expect(CleanupPlanner.revalidate(selected: [item("有 2 個連線")], fresh: [item("有 3 個連線")]).run.count == 1)
        #expect(CleanupPlanner.revalidate(selected: [item("剛啟動不久")], fresh: [item(nil)]).run.count == 1)
    }

    @Test func staleSessionRecordDoesNotSwallowAnotherProgramsPort() {
        let node = Proc(pid: 735, startTime: old, path: "/opt/homebrew/bin/node", cwd: home + "/projects/web")
        let stale = ClaudeSession(pid: 735, name: "old", cwd: home, status: .idle, statusSince: now)
        let summary = PortSummary.make(machine([node], listeners: [Listener(pid: 735, port: 3000)],
                                               sessions: [stale]), items: [])
        #expect(summary.claudePorts == 0)
        #expect(summary.rows.map(\.ports) == [[3000]])
    }

    @Test func sessionSizeLeavesOutServersThatAreListedOnTheirOwn() throws {
        let claude = Proc(pid: 500, path: "/Users/me/.local/share/claude/versions/2.0.0", footprint: GB / 4)
        let child = Proc(pid: 200, ppid: 500, startTime: old, path: "/opt/homebrew/bin/node",
                         cwd: home + "/projects/web", footprint: GB)
        let session = ClaudeSession(pid: 500, name: "s", cwd: home, status: .idle, statusSince: now)
        let items = CleanupPlanner.plan(machine([claude, child], listeners: [Listener(pid: 200, port: 3000)],
                                                sessions: [session]))
        #expect(items.first { $0.id == "session:500" }?.bytes == GB / 4)
        #expect(items.first { $0.id == "server:200" }?.bytes == GB)
    }

    @Test func audioAssertionsNameTheProgramBeingPlayedFor() {
        let sample = """
           pid 799(coreaudiod): [0x000f092b00019b96] 00:03:43 PreventUserIdleSystemSleep named: "com.apple.audio.x:output.context.preventuseridlesleep"
        \tCreated for PID: 71957.
        \tResources: audio-out x:output
           pid 562(powerd): [0x000eea8d000197da] 02:14:21 PreventUserIdleSystemSleep named: "Powerd - Prevent sleep while display is on"
           pid 88584(caffeinate): [0x000f090400019fb9] 00:03:02 PreventUserIdleSystemSleep named: "caffeinate command-line tool"
        """
        #expect(Parsers.audioPIDs(fromAssertions: sample) == [71957])
    }

    @Test func launchctlListGivesRunningServicePIDs() {
        let sample = "PID\tStatus\tLabel\n-\t0\tcom.apple.a\n4321\t0\tcom.me.bot\n"
        #expect(Parsers.servicePIDs(fromLaunchctl: sample) == [4321])
    }

    @Test func ownRequestsDoNotCountAsSomeoneUsingTheServer() {
        let sample = """
        p900
        n127.0.0.1:11434
        TST=LISTEN
        n127.0.0.1:11434->127.0.0.1:50001
        TST=ESTABLISHED
        n127.0.0.1:11434->127.0.0.1:50002
        TST=ESTABLISHED
        p111
        n127.0.0.1:50001->127.0.0.1:11434
        TST=ESTABLISHED
        """
        #expect(Parsers.listeners(fromLsof: sample, ignoringClient: 111) == [Listener(pid: 900, port: 11434, connections: 1)])
    }
}

@Suite struct QuotaLevels {
    @Test func runningOutIsAWarningEvenBelowSeventyPercent() {
        #expect(QuotaPace.level(used: 40, runningOut: false) == .ok)
        #expect(QuotaPace.level(used: 64, runningOut: true) == .warning)
        #expect(QuotaPace.level(used: 70, runningOut: false) == .warning)
        #expect(QuotaPace.level(used: 93, runningOut: false) == .critical)
    }
}

@Suite struct SecondReview {
    private let npm = Proc(pid: 600, startTime: old, path: "/bin/zsh", cwd: home + "/projects/bot")
    private let app = Proc(pid: 601, ppid: 600, startTime: old, path: "/opt/homebrew/bin/node",
                           cwd: home + "/projects/bot", footprint: GB)

    @Test func openedAppsAreNotServices() {
        let sample = "PID\tStatus\tLabel\n10\t0\tapplication.com.mitchellh.ghostty.1.2\n11\t0\tcom.me.bot\n"
        #expect(Parsers.servicePIDs(fromLaunchctl: sample) == [11])
    }

    @Test func wrappedServiceIsStillAService() throws {
        let items = CleanupPlanner.plan(machine([npm, app], listeners: [Listener(pid: 601, port: 3000)], services: [600]))
        #expect(try #require(items.first).caution == "常駐服務，可能會自動重開")
    }

    @Test func unreadableUsageSignalsMeanNothingIsPreselected() throws {
        var m = machine([parent], listeners: [Listener(pid: 200, port: 8000)])
        m.unverified = true
        let item = try #require(CleanupPlanner.plan(m).first)
        #expect(!item.preselected)
        #expect(item.caution == "無法判斷是否使用中")
    }

    @Test func serverHostingAClaudeSessionIsNotPreselected() throws {
        let claude = Proc(pid: 602, ppid: 601, path: "/Users/me/.local/share/claude/versions/2.0.0", footprint: GB / 2)
        let session = ClaudeSession(pid: 602, name: "s", cwd: home, status: .idle, statusSince: now)
        let items = CleanupPlanner.plan(machine([app, claude], listeners: [Listener(pid: 601, port: 3000)],
                                                sessions: [session]))
        let server = try #require(items.first { $0.kind == .devServer })
        #expect(server.caution == "底下有 Claude 工作階段")
        #expect(server.bytes == GB)
    }

    @Test func choosingToStopDockerSurvivesADifferentlyWordedWarning() {
        func item(_ caution: String) -> CleanupItem {
            CleanupItem(id: "docker", kind: .app, title: "Docker", detail: "", bytes: 1,
                        preselected: false, caution: caution, action: .stopDocker)
        }
        let plan = CleanupPlanner.revalidate(selected: [item("會停掉 3 個容器")], fresh: [item("結束會停掉所有容器")])
        #expect(plan.run.count == 1)
    }

    @Test func sharedSocketIsOnePortRowWithTheRealConnectionCount() {
        let m = machine([parent, worker], listeners: shared)
        let summary = PortSummary.make(m, items: CleanupPlanner.plan(m))
        #expect(summary.rows.count == 1)
        #expect(summary.rows.first?.connections == 2)
        #expect(summary.rows.first?.ports == [8000])
        #expect(summary.rows.first?.cleanupID == "server:200")
    }
}
