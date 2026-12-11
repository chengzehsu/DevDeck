/// 吉祥物的心情只反映真的量到的狀態，門檻和畫面上的警示一致
public enum VillainMood: Equatable, Sendable {
    case calm, hasty, greedy, cramped, furious, starved

    public static func of(fiveHour: Double?, week: Double?, runningOut: Bool, memory: Double, pressure: Int) -> VillainMood {
        let quota = max(fiveHour ?? 0, week ?? 0)
        if quota >= 99.5 { return .starved }
        if quota >= 90 || pressure >= 4 { return .furious }
        if quota >= 70 { return .greedy }
        if runningOut { return .hasty }
        if pressure >= 2 || memory >= 0.9 { return .cramped }
        return .calm
    }

    public var line: String {
        switch self {
        case .calm: "嘿嘿，一切都在我掌握中"
        case .hasty: "吃這麼兇喔？省點用啦"
        case .greedy: "額度快被我吃光了"
        case .cramped: "記憶體快爆了，關幾個吧"
        case .furious: "快撐不住了喔"
        case .starved: "額度吃光了，等重設吧"
        }
    }
}
