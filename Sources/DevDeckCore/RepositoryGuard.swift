import Foundation

public enum RepositoryGuard {
    /// 這個路徑（可能還不存在）是不是在某個 git 版本庫裡
    public static func contains(_ path: String) -> Bool {
        var url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        while url.path != "/" {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { return true }
            url.deleteLastPathComponent()
        }
        return false
    }
}
