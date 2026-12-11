import Foundation
import Testing
@testable import DevDeckCore

@Suite(.serialized) struct ShellRuns {
    /// 一次卡住不能讓同一個指令從此不再執行（Port 清單曾因此永遠是空的）
    @Test func aHungCommandDoesNotDisableLaterRuns() {
        // sh 忽略 SIGTERM，被 SIGKILL 後 sleep 還握著管線
        let hung = Shell.run("/bin/sh", ["-c", "trap '' TERM; sleep 8; :"], timeout: 1)
        #expect(hung == nil)
        #expect(Shell.run("/bin/sh", ["-c", "echo ok"]) == "ok\n")
    }

    @Test func manyRunsFromABackgroundThreadAllReturn() async {
        let failures = await Task.detached {
            (0..<200).filter { Shell.run("/bin/echo", ["\($0)"], timeout: 3) != "\($0)\n" }.count
        }.value
        #expect(failures == 0)
    }
}
