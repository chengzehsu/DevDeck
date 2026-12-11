import AppKit
import DevDeckCore
import SwiftUI

enum Preview {
    private static let GB = 1_073_741_824.0
    private static func gb(_ v: Double) -> UInt64 { UInt64(v * GB) }

    /// 示範資料（數量級取自 2026-12-10 在這台機器量到的值）
    @MainActor static func store() -> Store {
        let s = Store(preview: ())
        let now = Date()
        s.now = now
        s.host = HostStats(cores: [38, 22, 61, 44, 30, 18, 12, 9, 7, 5], efficiencyCores: 2, chip: "M1 Pro",
                           memTotal: gb(32), memApp: gb(18.4), memWired: gb(4.6), memCompressed: gb(5.1), memUsed: gb(29.2),
                           pressure: 1, swapUsed: gb(11.7))
        s.cpuHistory = [12, 15, 14, 22, 35, 31, 28, 24, 40, 55, 48, 33, 27, 22, 19, 21, 30, 26, 24, 25]
        s.quota = Quota(fiveHour: QuotaWindow(used: 64, resetsAt: now.addingTimeInterval(2.4 * 3600)),
                        sevenDay: QuotaWindow(used: 31, resetsAt: now.addingTimeInterval(4.2 * 86400)),
                        capturedAt: now.addingTimeInterval(-140))
        let today = Calendar.current.startOfDay(for: now)
        let sample: [(Int, Int, Int)] = [(420, 160, 20), (780, 240, 0), (190, 90, 10), (60, 20, 0),
                                         (910, 380, 60), (650, 520, 30), (540, 300, 40)]
        s.tokens = sample.enumerated().map { i, v in
            DayTokens(day: Calendar.current.date(byAdding: .day, value: i - 6, to: today)!,
                      output: [.opus: v.0 * 1000, .sonnet: v.1 * 1000, .haiku: v.2 * 1000].filter { $0.value > 0 })
        }
        func app(_ name: String, _ size: Double, _ count: Int) -> AppGroup {
            let path = "/Applications/\(name).app"
            return AppGroup(id: path, name: name, bundlePath: path, pids: (0..<count).map { Int32($0) },
                            footprint: gb(size), cpu: 1)
        }
        s.groups = [app("Ollama", 9.5, 3),
                    AppGroup(id: "claude-code", name: "Claude Code", bundlePath: nil, pids: Array(1...14), footprint: gb(3.9), cpu: 2),
                    app("Docker", 2.6, 6), app("Spotify", 1.1, 5), app("Beeper Desktop", 0.9, 7)]
        s.traffic = [TrafficRow(id: "a", name: "Spotify", bundlePath: "/Applications/Spotify.app", down: 1_900_000, up: 24_000),
                     TrafficRow(id: "claude-code", name: "Claude Code", bundlePath: nil, down: 240_000, up: 410_000),
                     TrafficRow(id: "b", name: "Beeper Desktop", bundlePath: "/Applications/Beeper Desktop.app", down: 32_000, up: 6_000)]
        s.downHistory = [200, 400, 380, 900, 2400, 2100, 600, 500, 1800, 2200].map { $0 * 1024 }
        s.upHistory = [40, 60, 55, 300, 420, 120, 80, 90, 410, 430].map { $0 * 1024 }
        s.ports = PortSummary(rows: [
            PortRow(id: 1, ports: [3100], title: "my-portfolio", owner: "node", connections: 0, cleanupID: "server:1"),
            PortRow(id: 2, ports: [8000], title: "shop-api", owner: "Python", connections: 2, cleanupID: "server:2"),
            PortRow(id: 3, ports: [80, 3000], title: "Docker 容器", owner: "com.docker.backend", connections: 0),
            PortRow(id: 4, ports: [11434], title: "Ollama", owner: "ollama", connections: 0),
        ], claudePorts: 42)
        s.sessions = [
            SessionRow(id: 1, name: "devdeck-menubar", folder: "DevDeck", status: .busy, since: now, bytes: gb(0.38)),
            SessionRow(id: 2, name: "payment-spec", folder: "backend", status: .shell, since: now, bytes: gb(0.31)),
            SessionRow(id: 3, name: "line-bot", folder: "chat-bot", status: .idle, since: now.addingTimeInterval(-18 * 3600), bytes: gb(0.26)),
            SessionRow(id: 4, name: "docs-search", folder: "search", status: .idle, since: now.addingTimeInterval(-5.9 * 86400), bytes: gb(0.22)),
        ]
        func item(_ id: String, _ kind: CleanupKind, _ title: String, _ detail: String, _ size: Double,
                  _ caution: String?, preselected: Bool? = nil, row: String? = nil, idle: Double? = nil) -> CleanupItem {
            CleanupItem(id: id, kind: kind, title: title, detail: detail, bytes: gb(size),
                        preselected: preselected ?? (caution == nil), caution: caution, action: .unloadModel(id),
                        group: row.map { "/Applications/\($0).app" }, idleFor: idle.map { $0 * 3600 })
        }
        s.items = [
            item("server:1", .devServer, "my-portfolio", ":3100 · node · 開了 5 小時 12 分", 0.6, nil),
            item("server:2", .devServer, "shop-api", ":8000 · Python · 開了 1 小時 3 分", 0.2, "有 2 個連線"),
            item("model:q", .model, "qwen2.5:latest", "Ollama 已載入 · 卸載後下次使用再載入", 9.5, nil, row: "Ollama"),
            item("app:spotify", .app, "Spotify", "5 個程序", 1.1, "正在播放或通話", row: "Spotify"),
            item("app:beeper", .app, "Beeper Desktop", "7 個程序", 0.9, nil, row: "Beeper Desktop", idle: 3.2),
            item("app:docker", .app, "Docker", "6 個程序", 2.6, "結束會停掉所有容器", row: "Docker"),
            item("session:3", .claudeSession, "line-bot", "閒置 18 小時 0 分 · chat-bot", 0.26, nil, preselected: false, idle: 18),
        ]
        return s
    }

    /// 和打開面板走同一條取樣路徑，跑一段時間後回傳
    @MainActor private static func sampled(seconds: TimeInterval) -> Store {
        let s = Store()
        s.setPanelVisible(true)
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        return s
    }

    /// ImageRenderer 預設可能輸出 HDR（PQ），一般看圖軟體會發灰，指定畫進 sRGB
    @MainActor private static func write(_ view: some View, scale: CGFloat = 1, to path: String) {
        let renderer = ImageRenderer(content: view)
        var image: CGImage?
        renderer.render { size, draw in
            guard let context = CGContext(data: nil, width: Int((size.width * scale).rounded()),
                                          height: Int((size.height * scale).rounded()),
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.scaleBy(x: scale, y: scale)
            draw(context)
            image = context.makeImage()
        }
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }

    /// App 圖示和面板用同一隻吉祥物
    @MainActor static func iconset(to directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let plate = RoundedRectangle(cornerRadius: 186, style: .continuous)
        let icon = ZStack {
            plate.fill(LinearGradient(colors: [Color(hex: 0x3A3A3E), Color(hex: 0x1C1C1E)], startPoint: .top, endPoint: .bottom))
            plate.strokeBorder(Color.white.opacity(0.14), lineWidth: 10)
            Mascot(mood: .calm).frame(width: 640, height: 640).shadow(color: .black.opacity(0.4), radius: 30, y: 12)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
        for size in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                let suffix = factor == 1 ? "" : "@2x"
                write(icon, scale: CGFloat(size * factor) / 1024, to: "\(directory)/icon_\(size)x\(size)\(suffix).png")
            }
        }
    }

    @MainActor static func snapshot(to directory: String, live: Bool) {
        let s = live ? sampled(seconds: 16) : store()
        func save(_ name: String) {
            write(PanelView(store: s, live: false).fixedSize(horizontal: false, vertical: true),
                  to: directory + "/\(name).png")
        }
        for tab in Tab.allCases {
            s.tab = tab
            save("\(tab)")
        }
        // 即時模式只看不動，清理結果畫面用示範資料就好
        if live {
            s.openReview()
            save("review")
            return
        }
        // 選單列圖示放在淺色底上看形狀
        let icon = MenuIcon.draw(claude: 64, memory: 88)
        let size = NSSize(width: 160, height: 24)
        let strip = NSImage(size: size, flipped: false) { rect in
            NSColor(white: 0.93, alpha: 1).setFill()
            rect.fill()
            icon.draw(at: NSPoint(x: 20, y: 4), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        if let tiff = strip.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory + "/menubar.png"))
        }
        let moods: [VillainMood] = [.calm, .hasty, .greedy, .cramped, .furious, .starved]
        write(HStack(spacing: 24) {
            ForEach(Array(moods.enumerated()), id: \.offset) { _, mood in
                VStack(spacing: 8) {
                    Mascot(mood: mood).frame(width: 110, height: 110)
                    Text(mood.line).font(.system(size: 11)).foregroundStyle(Theme.textSub)
                }
            }
        }.padding(20).background(Theme.abyss), to: directory + "/moods.png")
        s.openReview()
        save("review")
        if let one = s.items.first(where: { $0.group != nil }) {
            s.openReview(only: [one.id])
            save("review-one")
        }
        s.openIdleReview()
        save("review-idle")
        s.mode = .done(CleanupReport(closed: ["my-portfolio", "qwen2.5:latest"], stillRunning: ["Spotify"],
                                     skipped: [("shop-api", "有 2 個連線")], freed: Int64(10.1 * GB)))
        save("report")
    }

    static func probe() {
        // 名稱是別人給的字串：印出前把控制字元換掉
        func print(_ line: String) {
            // 開頭的空行是版面，保留
            let body = line.drop { $0 == "\n" }
            Swift.print(String(line.prefix(line.count - body.count)) + Format.printable(String(body)))
        }
        let host = HostSampler()
        let processes = ProcessSampler()
        _ = host.sample()
        _ = processes.sample()
        let apps = MainActor.assumeIsolated { Sources.runningApps() }
        let network = Sources.network(seconds: 5)  // 順便當 CPU 的取樣間隔
        let traffic = network?.programs ?? [:]
        let h = host.sample()
        let procs = processes.sample()
        let listeners = Sources.listeners()
        var machine = Machine(
            procs: procs, listeners: listeners ?? [], sessions: Sources.claudeSessions(),
            models: Sources.ollamaModels(), apps: apps, responsible: ProcessSampler.responsible(procs),
            now: Date(), selfPID: getpid(), uid: getuid(), home: Sources.home)
        machine.containers = Sources.runningContainers()
        let audio = Sources.audioPIDs()
        let services = Sources.servicePIDs()
        machine.audioPIDs = audio ?? []
        machine.services = services ?? []
        machine.unverified = audio == nil || services == nil || listeners == nil
        machine.portsUnknown = listeners == nil
        let items = CleanupPlanner.plan(machine)

        print("晶片 \(h.chip)  省電核心 \(h.efficiencyCores)/\(h.cores.count)  CPU \(Int(h.cpu))%")
        print("記憶體 \(Format.bytes(h.memUsed)) / \(Format.bytes(h.memTotal))（App \(Format.bytes(h.memApp))、固定 \(Format.bytes(h.memWired))、壓縮 \(Format.bytes(h.memCompressed))） 壓力 \(h.pressure)  swap \(Format.bytes(h.swapUsed))")
        print("\n[記憶體前 8]")
        let groups = ProcessGrouping.groups(machine.procs, responsible: machine.responsible)
        for g in groups.prefix(8) { print("  \(g.name) ×\(g.pids.count)  \(Format.bytes(g.footprint))") }
        print("\n[網速] 整機 ↓\(Format.rate(network?.down ?? 0)) ↑\(Format.rate(network?.up ?? 0))")
        print("[網速] 有流量的程序 \(traffic.values.filter { $0.bytesIn + $0.bytesOut > 1024 }.count) 個")
        for g in groups {
            let down = g.pids.reduce(0) { $0 + (traffic[$1]?.bytesIn ?? 0) }
            let up = g.pids.reduce(0) { $0 + (traffic[$1]?.bytesOut ?? 0) }
            if down + up > 10_240 { print("  \(g.name)  ↓\(Format.rate(Double(down)))  ↑\(Format.rate(Double(up)))") }
        }
        let ports = PortSummary.make(machine, items: items)
        print("\n[Port] Claude 內部 Port \(ports.claudePorts) 個")
        for r in ports.rows { print("  \(r.ports)  \(r.title)  連線 \(r.connections)  \(r.cleanupID == nil ? "不可清" : "可清")") }
        let live = machine.sessions.filter { machine.procs[$0.pid] != nil }
        print("\n[工作階段] 紀錄 \(machine.sessions.count)、還活著 \(live.count)、閒置 \(live.filter { $0.status == .idle }.count)")
        print("\n[記憶體列可關閉] \(groups.prefix(10).map { g in "\(g.name)\(items.contains { $0.group == g.id } ? "＝有" : "＝無")" }.joined(separator: "、"))")
        print("\n[清理清單] ✓ = 預先打勾")
        for i in items { print("  \(i.preselected ? "✓" : " ") \(i.kind) \(i.title)  \(Format.bytes(i.bytes))  \(i.caution ?? "")") }
        if let q = Sources.quota() {
            print("\n[額度] 5h \(q.fiveHour?.used ?? -1)%  週 \(q.sevenDay?.used ?? -1)%  取得於 \(q.capturedAt)")
        } else {
            print("\n[額度] 還沒有 quota.json")
        }
        let started = Date()
        let days = TokenScanner().daily()
        print(String(format: "\n[7 日輸出 token] 掃描 %.1f 秒", Date().timeIntervalSince(started)))
        for d in days { print("  \(d.day.formatted(date: .numeric, time: .omitted))  \(Format.tokens(d.total))") }
    }
}
