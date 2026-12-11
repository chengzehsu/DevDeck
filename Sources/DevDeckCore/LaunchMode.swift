public enum LaunchMode {
    /// `--window`：把面板開在一般視窗裡，才能和活動監視器並排核對
    public static func opensWindow(_ arguments: [String]) -> Bool { arguments.contains("--window") }

    /// `--tab memory|network|ports|sessions`
    public static func tab(_ arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: "--tab"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }
}
