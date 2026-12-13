import Foundation
import Testing
@testable import DevDeckCore

@Suite struct LiveSnapshotGuard {
    /// 真實資料的截圖不能落在版本庫裡，會跟著公開
    @Test func refusesAnyFolderInsideARepository() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("guard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: repo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        #expect(RepositoryGuard.contains(repo.path))
        // 資料夾還沒建立也要擋
        #expect(RepositoryGuard.contains(repo.path + "/docs/screens"))
        #expect(!RepositoryGuard.contains(root.path + "/outside"))
        // 別的工具留下的空 .git 資料夾（沒有 HEAD）不是版本庫；worktree 的 .git 是檔案
        let shell = root.appendingPathComponent("shell")
        try FileManager.default.createDirectory(at: shell.appendingPathComponent(".git/app-data"), withIntermediateDirectories: true)
        #expect(!RepositoryGuard.contains(shell.path))
        let worktree = root.appendingPathComponent("worktree")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: /elsewhere".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        #expect(RepositoryGuard.contains(worktree.path))
    }
}
