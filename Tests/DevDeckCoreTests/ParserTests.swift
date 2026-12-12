import Foundation
import Testing
@testable import DevDeckCore

@Suite struct Lsof {
    // lsof -nP -iTCP -FpnT 的實際格式
    private let sample = """
    p735
    f12
    n*:3100
    TST=LISTEN
    TQR=0
    f13
    n127.0.0.1:3100->127.0.0.1:55001
    TST=ESTABLISHED
    f14
    n127.0.0.1:60000->127.0.0.1:443
    TST=ESTABLISHED
    p93282
    f20
    n127.0.0.1:80
    TST=LISTEN
    f21
    n[::1]:80
    TST=LISTEN
    f22
    n127.0.0.1:80->127.0.0.1:55002
    TST=CLOSE_WAIT
    """

    @Test func listenersWithIncomingConnectionCounts() {
        let l = Parsers.listeners(fromLsof: sample)
        #expect(l == [Listener(pid: 93282, port: 80, connections: 0), Listener(pid: 735, port: 3100, connections: 1)])
    }
}

@Suite struct Nettop {
    private let sample = """
    time,,bytes_in,bytes_out,
    09:45:45.1,launchd.1,999999,999999,
    time,,bytes_in,bytes_out,
    09:45:47.5,mDNSResponder.688,208,0,
    09:45:47.5,2.1.335.36482,10,20,
    09:45:47.5,Spotify Helper.72416,4096,512,
    """

    @Test func readsOnlyTheLastDeltaBlockKeyedByPid() {
        let t = Parsers.traffic(fromNettop: sample)
        #expect(t.count == 3)
        #expect(t[36482] == Traffic(bytesIn: 10, bytesOut: 20))
        #expect(t[72416] == Traffic(bytesIn: 4096, bytesOut: 512))
        #expect(t[1] == nil)
    }
}

@Suite struct QuotaFile {
    @Test func acceptsEpochAndISOResetTimes() throws {
        let json = #"{"captured_at":1000,"five_hour":{"utilization":42.5,"resets_at":2000},"seven_day":{"utilization":31,"resets_at":"2026-12-15T01:00:00.123+00:00"}}"#
        let q = try #require(Parsers.quota(Data(json.utf8)))
        #expect(q.capturedAt == Date(timeIntervalSince1970: 1000))
        #expect(q.fiveHour == QuotaWindow(used: 42.5, resetsAt: Date(timeIntervalSince1970: 2000)))
        #expect(q.sevenDay?.used == 31)
        #expect(q.sevenDay?.resetsAt == ISO8601DateFormatter().date(from: "2026-12-15T01:00:00Z"))
    }

    @Test func missingWindowsAndGarbage() throws {
        let q = try #require(Parsers.quota(Data(#"{"captured_at":1,"five_hour":null}"#.utf8)))
        #expect(q.fiveHour == nil && q.sevenDay == nil)
        #expect(Parsers.quota(Data("nope".utf8)) == nil)
    }
}

@Suite struct SessionAndModels {
    @Test func sessionRecord() throws {
        let json = #"{"pid":1121,"cwd":"/Users/me/p","name":"fix-bug","status":"idle","statusUpdatedAt":1796867278846,"startedAt":1}"#
        let s = try #require(Parsers.session(Data(json.utf8)))
        #expect(s.pid == 1121 && s.name == "fix-bug" && s.status == .idle)
        #expect(s.statusSince == Date(timeIntervalSince1970: 1_796_867_278.846))
    }

    @Test func unknownStatusIsNotTreatedAsIdle() {
        let s = Parsers.session(Data(#"{"pid":1,"cwd":"/x","status":"waiting"}"#.utf8))
        #expect(s?.status == .unknown)
    }

    @Test func ollamaLoadedModels() {
        let json = #"{"models":[{"name":"qwen2.5:latest","size":5000,"expires_at":"x"}]}"#
        #expect(Parsers.ollamaModels(Data(json.utf8)) == [OllamaModel(name: "qwen2.5:latest", size: 5000)])
    }
}

@Suite struct Transcript {
    private func line(_ id: String, model: String = "claude-opus-5-5", output: Int = 7) -> String {
        #"{"type":"assistant","timestamp":"2026-12-10T01:39:40.527Z","requestId":"r-\#(id)","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":1,"output_tokens":\#(output),"cache_read_input_tokens":999,"cache_creation_input_tokens":3}}}"#
    }

    @Test func readsUsageAndModelFamily() throws {
        let e = try #require(Parsers.usage(fromTranscriptLine: line("a")))
        #expect(e.family == .opus && e.output == 7 && e.key == "a|r-a")
        #expect(Parsers.usage(fromTranscriptLine: line("b", model: "claude-sonnet-5-5"))?.family == .sonnet)
        #expect(Parsers.usage(fromTranscriptLine: line("c", model: "<synthetic>", output: 0)) == nil)
        #expect(Parsers.usage(fromTranscriptLine: #"{"type":"user","message":{"content":"usage"}}"#) == nil)
    }

    @Test func dailyTotalsCountEachMessageOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Taipei"))
        let entries = ["a", "a", "b"].compactMap { Parsers.usage(fromTranscriptLine: line($0)) }
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-10T05:00:00Z"))
        let days = TokenStats.daily(entries, days: 7, now: now, calendar: calendar)
        #expect(days.count == 7)
        #expect(days.last?.output[.opus] == 14)
        #expect(days.dropLast().allSatisfy { $0.output.isEmpty })
    }
}

@Suite struct QuotaPaceTests {
    private let now = Date(timeIntervalSince1970: 100_000)
    private let fiveHours: TimeInterval = 5 * 3600
    private func window(used: Double, remaining: TimeInterval) -> QuotaWindow {
        QuotaWindow(used: used, resetsAt: now.addingTimeInterval(remaining))
    }

    @Test func elapsedFractionOfTheWindow() {
        #expect(QuotaPace.elapsed(window(used: 0, remaining: fiveHours / 4), length: fiveHours, now: now) == 0.75)
        #expect(QuotaPace.elapsed(window(used: 0, remaining: fiveHours * 2), length: fiveHours, now: now) == 0)
    }

    @Test func weeklyForecastWaitsForAFullDay() {
        let week: TimeInterval = 7 * 86400
        // 重設後不到 3 小時用掉 5%：這段速度含不到睡眠，不能拿來推整週
        #expect(QuotaPace.exhaustion(window(used: 5, remaining: 594_812), length: week, now: now) == nil)
        #expect(QuotaPace.exhaustion(window(used: 30, remaining: week - 86400), length: week, now: now) != nil)
    }

    @Test func projectsRunningOutOnlyWhenBurningFasterThanTheClock() throws {
        // 過了 1 小時用掉 50% → 再 1 小時用完
        let fast = window(used: 50, remaining: 4 * 3600)
        let out = try #require(QuotaPace.exhaustion(fast, length: fiveHours, now: now))
        #expect(abs(out.timeIntervalSince(now) - 3600) < 1)
        #expect(QuotaPace.exhaustion(window(used: 10, remaining: 3600), length: fiveHours, now: now) == nil)
    }

    @Test func noProjectionInTheFirstTenMinutesOrAfterReset() {
        #expect(QuotaPace.exhaustion(window(used: 30, remaining: fiveHours - 60), length: fiveHours, now: now) == nil)
        #expect(QuotaPace.exhaustion(window(used: 99, remaining: -1), length: fiveHours, now: now) == nil)
    }
}

@Suite struct Formatting {
    @Test func bytesRatesAndDurations() {
        #expect(Format.bytes(9_535 * 1_048_576) == "9.3 GB")
        #expect(Format.bytes(383 * 1_048_576) == "383 MB")
        #expect(Format.rate(0) == "0 kb/s")
        #expect(Format.rate(1_572_864) == "12.6 Mb/s")
        #expect(Format.duration(30) == "不到 1 分鐘")
        #expect(Format.duration(2 * 3600 + 13 * 60) == "2 小時 13 分")
        #expect(Format.duration(3 * 86400 + 3600) == "3 天 1 小時")
        #expect(Format.tokens(1_250_000) == "1.3M")
        #expect(Format.tokens(980) == "980")
    }
}

@Suite struct Grouping {
    @Test func helpersFoldIntoOutermostAppAndVMsIntoTheirOwner() throws {
        let procs = [
            Proc(pid: 1, path: "/Applications/Docker.app/Contents/MacOS/Docker", footprint: 10),
            Proc(pid: 2, path: "/System/Library/Frameworks/Virtualization.framework/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine", footprint: 200),
            Proc(pid: 3, path: "/Users/me/.local/share/claude/versions/2.1.341", footprint: 5),
            Proc(pid: 4, path: "/Users/me/.local/share/claude/versions/2.1.336", footprint: 5),
            Proc(pid: 5, ppid: 1, path: "/opt/homebrew/bin/node", footprint: 1),
        ]
        let g = ProcessGrouping.groups(Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) }),
                                       responsible: [2: 1, 5: 1])
        try #require(g.map(\.name) == ["Docker", "Claude Code", "node"])
        #expect(g.first?.footprint == 210)
        #expect(g[1].pids.sorted() == [3, 4])
    }
}
