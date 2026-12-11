import Foundation

public enum Shell {
    /// 拿不到完整輸出一律回 nil，呼叫端要當成「查不到」，不能當成「沒有」。
    /// 不用 waitUntilExit：它在背景執行緒上曾經子程序結束了還不返回。
    public static func run(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> String? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return nil }

        // 另一條佇列讀輸出，避免管線塞滿卡死
        let drained = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var data = Data()
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            drained.signal()
        }

        let deadline = DispatchTime.now() + timeout
        guard exited.wait(timeout: deadline) == .success else {
            // 超時只中止自己開的子程序；已經結束就不送訊號，避免打到重用的 PID
            if p.isRunning {
                p.terminate()
                if exited.wait(timeout: .now() + 1) == .timedOut, p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
            return nil
        }
        guard drained.wait(timeout: deadline) == .success else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
