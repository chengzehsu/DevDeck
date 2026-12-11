import Foundation
import Testing
@testable import DevDeckCore

@Suite struct PortRows {
    @Test func foldsClaudeSessionPortsAndNamesTheOwners() throws {
        let home = "/Users/me"
        let now = Date(timeIntervalSince1970: 1_000_000)
        let claude = Proc(pid: 600, path: home + "/.local/share/claude/versions/2.1.341")
        let docker = Proc(pid: 400, path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend")
        let node = Proc(pid: 200, path: "/opt/homebrew/bin/node", cwd: home + "/projects/my-portfolio")
        let m = Machine(
            procs: [claude, docker, node],
            listeners: [Listener(pid: 600, port: 50248), Listener(pid: 600, port: 50252),
                        Listener(pid: 400, port: 80), Listener(pid: 400, port: 3000, connections: 1),
                        Listener(pid: 200, port: 3100)],
            sessions: [ClaudeSession(pid: 600, name: "s", cwd: home, status: .idle, statusSince: now)],
            now: now, home: home)
        let summary = PortSummary.make(m, items: CleanupPlanner.plan(m))
        #expect(summary.claudePorts == 2)
        // 分頁上的數字是 Port 數，不是列數
        #expect(summary.listedPorts == 3)
        try #require(summary.rows.map(\.title) == ["my-portfolio", "Docker 容器"])
        #expect(summary.rows[0].cleanupID == "server:200")
        #expect(summary.rows[1].ports == [80, 3000])
        #expect(summary.rows[1].connections == 1)
        #expect(summary.rows[1].cleanupID == nil)
    }
}

@Suite struct PortLabels {
    @Test func portNumbersHaveNoThousandsSeparator() {
        #expect(PortRow(id: 1, ports: [11434, 50143], title: "", owner: "", connections: 0).label == ":11434")
    }
}

@Suite struct DockerAndOwners {
    private let home = "/Users/me"
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let GB: UInt64 = 1_073_741_824

    // 實機情況：有 Dock 圖示的是包在裡面的 Docker Desktop.app，記憶體在系統代管的虛擬機器上
    @Test func dockerIsOfferedOnceWithItsVMAndStoppedByItsOwnCommand() throws {
        let backend = Proc(pid: 900, path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", footprint: GB / 4)
        let window = Proc(pid: 902, ppid: 900,
                          path: "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop",
                          footprint: GB / 4)
        let vm = Proc(pid: 901, path: "/System/Library/Frameworks/Virtualization.framework/XPCServices/VirtualMachine", footprint: 14 * GB)
        let gui = RunningApp(pid: 902, bundleID: "com.electron.dockerdesktop", name: "Docker Desktop",
                             bundlePath: "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app", isFrontmost: false)
        var m = Machine(procs: [backend, window, vm], apps: [gui], responsible: [901: 900], now: now, home: home)
        m.containers = 12
        let items = CleanupPlanner.plan(m)
        try #require(items.count == 1)
        #expect(items[0].bytes == 14 * GB + GB / 2)
        #expect(items[0].action == .stopDocker)
        #expect(items[0].caution == "會停掉 12 個容器")
        #expect(!items[0].preselected)
    }

    @Test func nestedBundleAppsMatchTheirOutermostApp() throws {
        let main = Proc(pid: 10, path: "/Applications/Foo.app/Contents/MacOS/Foo Window.app/Contents/MacOS/Foo", footprint: GB)
        let gui = RunningApp(pid: 10, bundleID: "foo", name: "Foo",
                             bundlePath: "/Applications/Foo.app/Contents/MacOS/Foo Window.app")
        let items = CleanupPlanner.plan(Machine(procs: [main], apps: [gui], now: now, home: home))
        #expect(items.map(\.bytes) == [GB])
    }

    @Test func helperProcessPortsAreNamedAfterTheAppThatLaunchedThem() {
        let raycast = Proc(pid: 300, path: "/Applications/Raycast.app/Contents/MacOS/Raycast")
        let backend = Proc(pid: 301, ppid: 300, path: home + "/Library/Application Support/com.raycast.macos/node/bin/node")
        let m = Machine(procs: [raycast, backend], listeners: [Listener(pid: 301, port: 7265)], now: now, home: home)
        let row = PortSummary.make(m, items: []).rows.first
        #expect(row?.title == "Raycast")
        #expect(row?.owner == "node")
    }
}
