import Foundation

public enum RepositoryGuard {
    /// 這個路徑（可能還不存在）是不是在某個 git 版本庫裡
    public static func contains(_ path: String) -> Bool {
        var url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        while url.path != "/" {
            if isGitEntry(url.appendingPathComponent(".git")) { return true }
            url.deleteLastPathComponent()
        }
        return false
    }

    /// worktree 的 .git 是檔案；一般版本庫是有 HEAD 的資料夾（別的工具也會在 .git 底下放自己的資料）
    private static func isGitEntry(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        return !isDirectory.boolValue || FileManager.default.fileExists(atPath: url.appendingPathComponent("HEAD").path)
    }
}
