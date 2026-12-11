/// CPU 卡片只有一半寬：核心多的晶片（Pro／Max／Ultra）長條要跟著變窄
public enum CoreLayout {
    public static let available = 148.0

    public static func barWidth(count: Int) -> Double {
        guard count > 2 else { return 11 }
        return max(2, min(11, ((available - 8 - 2 * Double(count - 2)) / Double(count)).rounded(.down)))
    }
}
