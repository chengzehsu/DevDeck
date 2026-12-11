import Foundation

/// 向 GitHub 查有沒有新版。只看版本號；下載頁網址固定寫在這裡，不用回應給的連結。
public enum UpdateCheck {
    public static let api = URL(string: "https://api.github.com/repos/chengzehsu/DevDeck/releases/latest")!
    public static let page = URL(string: "https://github.com/chengzehsu/DevDeck/releases/latest")!

    public static func newVersion(in data: Data, current: String) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let tag = object?["tag_name"] as? String else { return nil }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let new = numbers(latest), let old = numbers(current) else { return nil }
        let length = max(new.count, old.count)
        func padded(_ v: [Int]) -> [Int] { v + Array(repeating: 0, count: length - v.count) }
        return padded(old).lexicographicallyPrecedes(padded(new)) ? latest : nil
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}
