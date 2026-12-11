import Foundation
import Testing
@testable import DevDeckCore

@Suite struct Moods {
    private func mood(_ five: Double? = 40, week: Double? = 20, out: Bool = false,
                      memory: Double = 0.7, pressure: Int = 1) -> VillainMood {
        VillainMood.of(fiveHour: five, week: week, runningOut: out, memory: memory, pressure: pressure)
    }

    @Test func calmUntilSomethingIsActuallyTight() {
        #expect(mood() == .calm)
        #expect(mood(nil, week: nil) == .calm)
    }

    @Test func greedyWhenQuotaIsBurning() {
        #expect(mood(75) == .greedy)
        #expect(mood(week: 70) == .greedy)
    }

    /// 用量還低、只是速度快的時候，不能說快啃光了
    @Test func fastBurnAtLowUsageDoesNotClaimItIsNearlyGone() {
        let fast = mood(34, out: true)
        #expect(fast == .hasty)
        #expect(fast.line == "吃這麼兇喔？省點用啦")
        #expect(mood(75, out: true) == .greedy)
    }

    @Test func crampedWhenMemoryIsTight() {
        #expect(mood(pressure: 2) == .cramped)
        #expect(mood(memory: 0.92) == .cramped)
    }

    @Test func furiousBeatsEverything() {
        #expect(mood(95, memory: 0.95, pressure: 2) == .furious)
        #expect(mood(pressure: 4) == .furious)
    }
}

@Suite struct ExhaustedQuota {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func window(_ used: Double, resetsIn: TimeInterval) -> QuotaWindow {
        QuotaWindow(used: used, resetsAt: now.addingTimeInterval(resetsIn))
    }

    @Test func usedUpIsNotAForecast() {
        #expect(QuotaPace.exhaustion(window(100, resetsIn: 3600), length: 18000, now: now) == nil)
        // 畫面上四捨五入顯示 100% 時，也算用完
        #expect(QuotaPace.exhaustion(window(99.6, resetsIn: 3600), length: 18000, now: now) == nil)
    }

    @Test func usedUpOnlyUntilItResets() {
        #expect(QuotaPace.isExhausted(window(100, resetsIn: 3600), now: now))
        #expect(!QuotaPace.isExhausted(window(99, resetsIn: 3600), now: now))
        #expect(!QuotaPace.isExhausted(window(100, resetsIn: -1), now: now))
    }

    @Test func mascotStopsThreateningOnceItIsGone() {
        let mood = VillainMood.of(fiveHour: 100, week: 30, runningOut: false, memory: 0.5, pressure: 1)
        #expect(mood == .starved)
        #expect(mood.line == "額度吃光了，等重設吧")
    }
}
