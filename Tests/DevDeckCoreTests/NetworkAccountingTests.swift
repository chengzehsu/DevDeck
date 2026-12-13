import Testing
@testable import DevDeckCore

@Suite struct InterfaceRates {
    private func counters(_ name: String, _ received: UInt64, _ sent: UInt64) -> InterfaceCounters {
        InterfaceCounters(name: name, received: received, sent: sent)
    }

    @Test func addsUpEthernetInterfacesAndAveragesOverTheElapsedTime() {
        let rate = NetworkAccounting.rate(from: [counters("en0", 1000, 500), counters("en1", 0, 0)],
                                          to: [counters("en0", 9000, 2500), counters("en1", 2000, 0)], seconds: 2)
        #expect(rate.down == 5000)
        #expect(rate.up == 1000)
    }

    // 本機流量不是網速；VPN 的 utun 和 bridge 會和實體網卡重複計算
    @Test func ignoresLoopbackAndVirtualInterfaces() {
        let before = [counters("lo0", 0, 0), counters("utun4", 0, 0), counters("bridge0", 0, 0), counters("en0", 0, 0)]
        let after = [counters("lo0", 900, 900), counters("utun4", 900, 900), counters("bridge0", 900, 900),
                     counters("en0", 100, 10)]
        let rate = NetworkAccounting.rate(from: before, to: after, seconds: 1)
        #expect(rate.down == 100)
        #expect(rate.up == 10)
    }

    // macOS 給一般程式的計數會在 4 GB 繞回 0
    @Test func countsAcrossTheFourGigabyteWrap() {
        let rate = NetworkAccounting.rate(from: [counters("en0", 4_294_967_000, 0)],
                                          to: [counters("en0", 704, 0)], seconds: 1)
        #expect(rate.down == 1000)
    }

    // 網卡重置不能變成一個天文數字
    @Test func aResetCounterCountsAsNothing() {
        let rate = NetworkAccounting.rate(from: [counters("en0", 9_000_000_000, 5000)],
                                          to: [counters("en0", 100, 10)], seconds: 1)
        #expect(rate.down == 0)
        #expect(rate.up == 0)
    }

    @Test func anInterfaceThatJustAppearedCountsFromNextTime() {
        let rate = NetworkAccounting.rate(from: [], to: [counters("en5", 800_000, 0)], seconds: 1)
        #expect(rate.down == 0)
    }

    @Test func perProgramSamplingLeavesOutLoopback() {
        let arguments = NetworkAccounting.nettopArguments(seconds: 2)
        let type = arguments.firstIndex(of: "-t")
        #expect(type.map { arguments[$0 + 1] } == "external")
    }

    // 反查網域名稱會讓取樣從 5 秒拖到 10～16 秒，超過逾時就整個讀不到
    @Test func perProgramSamplingDoesNotLookUpHostNames() {
        #expect(NetworkAccounting.nettopArguments(seconds: 5).contains("-n"))
    }
}

@Suite struct DisplayedNumbers {
    // 活動監視器的下載、上傳是位元（Mb），輸入的是每秒位元組
    @Test func networkSpeedIsShownInBitsLikeActivityMonitor() {
        #expect(Format.rate(2_237_500) == "17.9 Mb/s")
        #expect(Format.rate(103_819) == "831 kb/s")
        #expect(Format.rate(124_970) == "1.0 Mb/s")
    }

    @Test func memoryBreakdownKeepsOneDecimal() {
        #expect(Format.gigabytes(1_589_137_899) == "1.5")
        #expect(Format.gigabytes(4_144_643_441) == "3.9")
    }

    @Test func sizesJustUnderTheNextUnitDoNotOverflowTheirOwn() {
        #expect(Format.bytes(1_073_700_000) == "1.0 GB")
        #expect(Format.tokens(999_700) == "1.0M")
    }
}

@Suite struct DefaultRouteTests {
    private func counters(_ name: String, _ received: UInt64, _ sent: UInt64) -> InterfaceCounters {
        InterfaceCounters(name: name, received: received, sent: sent)
    }

    @Test func trafficOnAVirtualDefaultInterfaceIsCounted() {
        // en0 閒置，真正的流量走預設路由 feth40（feth41 是它的另一端，不能重複算）
        let before = [counters("en0", 5000, 5000), counters("feth40", 0, 0), counters("feth41", 0, 0)]
        let after = [counters("en0", 5000, 5000), counters("feth40", 2000, 500), counters("feth41", 500, 2000)]
        let rate = NetworkAccounting.rate(from: before, to: after, seconds: 1, alsoCounting: "feth40")
        #expect(rate.down == 2000 && rate.up == 500)
        let plain = NetworkAccounting.rate(from: before, to: after, seconds: 1)
        #expect(plain.down == 0 && plain.up == 0)
    }

    @Test func readsTheDefaultInterfaceFromRoute() {
        let route = "   route to: default\n destination: default\n       mask: default\n    gateway: 10.0.0.1\n  interface: feth40\n      flags: <UP,GATEWAY>\n"
        #expect(NetworkAccounting.defaultInterface(fromRoute: route) == "feth40")
        #expect(NetworkAccounting.defaultInterface(fromRoute: "route: writing to routing socket: not in table") == nil)
    }

    @Test func onlyUnusualDefaultInterfacesAreAdded() {
        #expect(NetworkAccounting.extraInterface(forDefault: "feth40") == "feth40")
        for name in ["en0", "en6", "utun3", "lo0", "bridge0", "awdl0"] {
            #expect(NetworkAccounting.extraInterface(forDefault: name) == nil)
        }
        #expect(NetworkAccounting.extraInterface(forDefault: nil) == nil)
    }
}

@Suite struct RateTrackerTests {
    private func en0(_ received: UInt64, _ sent: UInt64) -> [InterfaceCounters] {
        [InterfaceCounters(name: "en0", received: received, sent: sent)]
    }

    @Test func needsTwoReadingsAndUsesTheRealElapsedTime() {
        var tracker = RateTracker()
        #expect(tracker.add(en0(1000, 0), extra: nil, at: 10) == nil)
        let rate = tracker.add(en0(3000, 500), extra: nil, at: 11.5)
        #expect(rate?.down == 2000 / 1.5)
        #expect(rate?.up == 500 / 1.5)
    }

    @Test func resetForgetsThePreviousReading() {
        var tracker = RateTracker()
        _ = tracker.add(en0(0, 0), extra: nil, at: 0)
        tracker.reset()
        #expect(tracker.add(en0(9_999, 0), extra: nil, at: 1) == nil)
    }

    @Test func aClockThatDidNotAdvanceGivesNothing() {
        var tracker = RateTracker()
        _ = tracker.add(en0(0, 0), extra: nil, at: 5)
        #expect(tracker.add(en0(100, 0), extra: nil, at: 5) == nil)
    }
}
