import AppKit
import Darwin
import DevDeckCore

private func sysctlValue<T: BitwiseCopyable>(_ name: String, _ initial: T) -> T {
    var value = initial
    var size = MemoryLayout<T>.size
    _ = withUnsafeMutableBytes(of: &value) { sysctlbyname(name, $0.baseAddress, &size, nil, 0) }
    return value
}

private func sysctlString(_ name: String) -> String {
    var size = 0
    sysctlbyname(name, nil, &size, nil, 0)
    var buffer = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname(name, &buffer, &size, nil, 0)
    return String(cString: buffer)
}

struct HostStats {
    /// 每顆核心 0–100，省電核心排前面
    var cores: [Double] = []
    var efficiencyCores = 0
    var chip = ""
    var memTotal: UInt64 = 0
    var memApp: UInt64 = 0
    var memWired: UInt64 = 0
    var memCompressed: UInt64 = 0
    var memUsed: UInt64 = 0
    /// 1 正常、2 偏高、4 危急
    var pressure = 1
    var swapUsed: UInt64 = 0

    /// 已用量裡不屬於上面三項的部分
    var memOther: UInt64 { memUsed - min(memUsed, memApp + memWired + memCompressed) }
    var memFraction: Double { memTotal == 0 ? 0 : Double(memUsed) / Double(memTotal) }
    var cpu: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
}

struct NetworkSample {
    var down: Double
    var up: Double
    var programs: [Int32: Traffic]
}

final class HostSampler {
    private var previous: [[UInt32]] = []
    private var cached: [Double] = []
    private var measuredAt: TimeInterval?
    private let chip = sysctlString("machdep.cpu.brand_string").replacingOccurrences(of: "Apple ", with: "")
    // 有些晶片的第二級核心不是省電核心，看名稱才算
    private let efficiency = sysctlString("hw.perflevel1.name") == "Efficiency"
        ? Int(sysctlValue("hw.perflevel1.logicalcpu", Int32(0))) : 0

    func sample() -> HostStats {
        var s = HostStats()
        s.chip = chip
        s.efficiencyCores = efficiency
        // 開面板時會多取一次：間隔太短量出來的是雜訊，沿用上一次的
        // 用開機時間算：系統改時間時牆上時鐘會往回跳
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = measuredAt.map { now - $0 }
        if elapsed.map({ $0 >= 1 }) ?? true {
            cached = cores()
            measuredAt = now
        }
        s.cores = cached
        s.memTotal = ProcessInfo.processInfo.physicalMemory

        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            // 三項分類與總量都照「活動監視器」的算法
            let page = UInt64(sysctlValue("hw.pagesize", Int(16384)))
            s.memApp = (UInt64(vm.internal_page_count) - min(UInt64(vm.internal_page_count), UInt64(vm.purgeable_count))) * page
            s.memWired = UInt64(vm.wire_count) * page
            s.memCompressed = UInt64(vm.compressor_page_count) * page
            s.memUsed = MemoryAccounting.used(total: s.memTotal, freePages: UInt64(vm.free_count),
                                              speculativePages: UInt64(vm.speculative_count),
                                              fileBackedPages: UInt64(vm.external_page_count), pageSize: page)
        }
        s.pressure = Int(sysctlValue("kern.memorystatus_vm_pressure_level", Int32(1)))
        s.swapUsed = sysctlValue("vm.swapusage", xsw_usage()).xsu_used
        return s
    }

    private func cores() -> [Double] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size))
        }
        let states = Int(CPU_STATE_MAX)
        let ticks = (0..<Int(cpuCount)).map { core in
            (0..<states).map { UInt32(bitPattern: info[core * states + $0]) }
        }
        defer { previous = ticks }
        guard previous.count == ticks.count else { return Array(repeating: 0, count: ticks.count) }
        return zip(ticks, previous).map { now, then in
            let delta = zip(now, then).map { Double($0 &- $1) }
            let total = delta.reduce(0, +)
            return total == 0 ? 0 : (total - delta[Int(CPU_STATE_IDLE)]) / total * 100
        }
    }
}

final class ProcessSampler {
    private var previous: [ProcessIdentity: (cpuSeconds: Double, at: Date)] = [:]
    private let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    /// 只回傳讀得到記憶體用量的程序（也就是自己帳號的）
    func sample(now: Date = Date()) -> [Proc] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var result: [Proc] = []
        var next: [ProcessIdentity: (Double, Date)] = [:]

        for pid in pids.prefix(max(0, Int(n))) where pid > 0 {
            var bsd = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { continue }
            var usage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { continue }

            let start = Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6
            let identity = ProcessIdentity(pid: pid, startTime: start)
            let cpuSeconds = Double(usage.ri_user_time + usage.ri_system_time) * secondsPerTick
            var cpu: Double?
            if let last = previous[identity], now.timeIntervalSince(last.at) > 0.2 {
                cpu = max(0, (cpuSeconds - last.cpuSeconds) / now.timeIntervalSince(last.at) * 100)
            }
            next[identity] = (cpuSeconds, now)

            result.append(Proc(pid: pid, ppid: Int32(bsd.pbi_ppid), uid: bsd.pbi_uid, startTime: start,
                               path: Self.path(pid), cwd: Self.cwd(pid),
                               footprint: usage.ri_phys_footprint, cpu: cpu))
        }
        previous = next
        return result
    }

    /// 動手前再確認一次這個 PID 還是同一個程序
    static func identity(of pid: Int32) -> ProcessIdentity? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { return nil }
        return ProcessIdentity(pid: pid, startTime: Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6)
    }

    private static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, 4096) > 0 { return String(cString: buffer) }
        // 執行檔被更新刪掉時（Claude Code 自動更新常見）改讀啟動時的路徑
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
        var args = [CChar](repeating: 0, count: size)
        guard sysctl(&mib, 3, &args, &size, nil, 0) == 0 else { return "" }
        return args.withUnsafeBufferPointer { String(cString: $0.baseAddress! + 4) }
    }

    private static func cwd(_ pid: pid_t) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "/" }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// 系統代管程序（虛擬機器等）是替哪個程序跑的
    static func responsible(_ procs: [Proc]) -> [Int32: Int32] {
        typealias Function = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return [:] }
        let function = unsafeBitCast(symbol, to: Function.self)
        var result: [Int32: Int32] = [:]
        for p in procs where p.path.hasPrefix("/System/") {
            let owner = function(p.pid)
            if owner > 0 && owner != p.pid { result[p.pid] = owner }
        }
        return result
    }
}

enum Sources {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let support = home + "/Library/Application Support/DevDeck"

    static let docker = "/Applications/Docker.app/Contents/Resources/bin/docker"

    static func runningContainers() -> Int? {
        guard FileManager.default.isExecutableFile(atPath: docker),
              let out = Shell.run(docker, ["ps", "-q"], timeout: 3), !out.isEmpty else { return nil }
        return out.split(separator: "\n").count
    }

    static func stopDocker() -> Bool {
        Shell.run(docker, ["desktop", "stop", "--timeout", "60"], timeout: 70) != nil
    }

    static func listeners() -> [Listener]? {
        Shell.run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(getuid()), "-iTCP", "-FpnT"])
            .map { Parsers.listeners(fromLsof: $0, ignoringClient: getpid()) }
    }

    /// 查不到回傳 nil，不能當成「沒有」
    static func audioPIDs() -> Set<Int32>? {
        Shell.run("/usr/bin/pmset", ["-g", "assertions"])
            .flatMap { $0.isEmpty ? nil : Parsers.audioPIDs(fromAssertions: $0) }
    }

    static func servicePIDs() -> Set<Int32>? {
        Shell.run("/bin/launchctl", ["list"]).flatMap { $0.isEmpty ? nil : Parsers.servicePIDs(fromLaunchctl: $0) }
    }

    /// 預設路由走的不是 en* 時，要多算的那張網卡
    static func extraInterface() -> String? {
        Shell.run("/sbin/route", ["-n", "get", "default"], timeout: 3)
            .flatMap { NetworkAccounting.extraInterface(forDefault: NetworkAccounting.defaultInterface(fromRoute: $0)) }
    }

    /// 整台和各程式的每秒位元組，量的是同一段時間，清單才不會比總量大。取樣本身要花 seconds 秒。
    static func network(seconds: UInt64) -> NetworkSample? {
        let before = interfaceCounters()
        let extra = extraInterface()
        let start = Date()
        guard let out = Shell.run("/usr/bin/nettop", NetworkAccounting.nettopArguments(seconds: seconds),
                                  timeout: TimeInterval(seconds) + 20),
              NetworkAccounting.isComplete(nettop: out),
              let before, let after = interfaceCounters() else { return nil }
        let total = NetworkAccounting.rate(from: before, to: after,
                                           seconds: Date().timeIntervalSince(start), alsoCounting: extra)
        let programs = Parsers.traffic(fromNettop: out)
            .mapValues { Traffic(bytesIn: $0.bytesIn / seconds, bytesOut: $0.bytesOut / seconds) }
        return NetworkSample(down: total.down, up: total.up, programs: programs)
    }

    /// 注意：系統給一般程式的計數只有低 32 位元、以 1 KB 為單位（2026-12-11 和 netstat 對照過），要處理繞回
    static func interfaceCounters() -> [InterfaceCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        // 多留空間：兩次呼叫之間可能多了網卡
        size += size / 4 + 512
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw in
            var result: [InterfaceCounters] = []
            var offset = 0
            // 每則訊息開頭固定是長度（2 bytes）、版本、類型
            while offset + 4 <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                if length == 0 { break }
                if Int32(raw[offset + 3]) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil {
                        result.append(InterfaceCounters(name: String(cString: name), received: info.ifm_data.ifi_ibytes,
                                                        sent: info.ifm_data.ifi_obytes))
                    }
                }
                offset += length
            }
            return result
        }
    }

    /// 只讀 .json；同資料夾的 .key 檔是金鑰，不碰
    static func claudeSessions() -> [ClaudeSession] {
        let dir = home + "/.claude/sessions"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".json") }.compactMap {
            FileManager.default.contents(atPath: dir + "/" + $0).flatMap(Parsers.session)
        }
        .map { session in
            var s = session
            if s.autoName, let title = title(of: s.sessionID) { s.name = title }
            return s
        }
    }

    /// 只讀紀錄檔最後一段找標題
    private static func title(of sessionID: String) -> String? {
        let root = home + "/.claude/projects"
        guard !sessionID.isEmpty,
              let folder = (try? FileManager.default.contentsOfDirectory(atPath: root))?
                  .first(where: { FileManager.default.fileExists(atPath: "\(root)/\($0)/\(sessionID).jsonl") }),
              let file = FileHandle(forReadingAtPath: "\(root)/\(folder)/\(sessionID).jsonl") else { return nil }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 524_288 ? size - 524_288 : 0)
        let data = (try? file.readToEnd()) ?? Data()
        return Parsers.title(fromTranscriptTail: String(decoding: data, as: UTF8.self))
    }

    static func quota() -> Quota? {
        FileManager.default.contents(atPath: support + "/quota.json").flatMap(Parsers.quota)
    }

    private static func ollama(_ path: String, body: [String: Any]? = nil) -> Data? {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434" + path)!, timeoutInterval: 3)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return LocalHTTP.data(for: request, deadline: 5)
    }

    static func ollamaModels() -> [OllamaModel] { ollama("/api/ps").map(Parsers.ollamaModels) ?? [] }

    static func unload(model: String) -> Bool {
        ollama("/api/generate", body: ["model": model, "keep_alive": 0]) != nil
    }

    @MainActor static func runningApps() -> [RunningApp] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundle = app.bundleURL?.path else { return nil }
                return RunningApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? bundle,
                                  name: app.localizedName ?? ProcessGrouping.appName(ofBundle: bundle),
                                  bundlePath: bundle, isFrontmost: app.processIdentifier == front)
            }
    }
}
