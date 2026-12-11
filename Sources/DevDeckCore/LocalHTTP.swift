import Foundation

public enum LocalHTTP {
    /// 同步取回應，限時、限大小、不跟轉址。
    /// 對方不一定是我們以為的服務：`timeoutInterval` 只管「多久沒資料」，所以另外有整體期限；
    /// 大小要在收的途中擋，等收完再檢查記憶體已經用掉了。
    public static func data(for request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                            deadline: TimeInterval, maxBytes: Int = 1 << 20) -> Data? {
        let done = DispatchSemaphore(value: 0)
        let collector = Collector(maxBytes: maxBytes, done: done)
        let session = URLSession(configuration: configuration, delegate: collector, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        guard done.wait(timeout: .now() + deadline) == .success else { return nil }
        return collector.result()
    }

    private final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var body = Data()
        private var ok = false
        private var failed = false
        private let maxBytes: Int
        private let done: DispatchSemaphore

        init(maxBytes: Int, done: DispatchSemaphore) { self.maxBytes = maxBytes; self.done = done }

        func result() -> Data? { lock.withLock { ok && !failed ? body : nil } }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            if http?.statusCode == 200, response.expectedContentLength <= Int64(maxBytes) {
                lock.withLock { ok = true }
                completionHandler(.allow)
            } else {
                lock.withLock { failed = true }
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let tooBig: Bool = lock.withLock {
                body.append(data)
                if body.count > maxBytes { failed = true }
                return failed
            }
            if tooBig { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if error != nil { lock.withLock { failed = true } }
            done.signal()
        }
    }
}
