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
        #expect(RepositoryGuard.contains(repo.path))
        // 資料夾還沒建立也要擋
        #expect(RepositoryGuard.contains(repo.path + "/docs/screens"))
        #expect(!RepositoryGuard.contains(root.path + "/outside"))
    }
}
