import Foundation
import Testing
@testable import DevDeckCore

/// 回了標頭就不再回話的伺服器
private final class SilentServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }
    override func stopLoading() {}
}

/// 一直送資料的伺服器
private final class FloodServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for _ in 0..<64 { client?.urlProtocol(self, didLoad: Data(count: 64 * 1024)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite struct HardeningTests {
    @Test func oversizedResponseIsRefusedWhileItArrives() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FloodServer.self]
        let request = URLRequest(url: URL(string: "http://127.0.0.1:1/x")!)
        #expect(LocalHTTP.data(for: request, configuration: config, deadline: 5, maxBytes: 1 << 20) == nil)
        #expect(LocalHTTP.data(for: request, configuration: config, deadline: 5, maxBytes: 8 << 20)?.count == 4 << 20)
    }

    @Test func nettopNamesWithNewlinesCannotForgeRows() {
        let header = "time,,bytes_in,bytes_out,"
        let output = [header, "09:45:47.5,victim.100,10,20,", "09:45:47.5,x", "time,y.7,1,2,",
                      "09:45:47.5,.100,9999999,0,", "z.8,1,2,"].joined(separator: "\n") + "\n"
        #expect(Parsers.traffic(fromNettop: output).isEmpty)
        #expect(!NetworkAccounting.isComplete(nettop: header + "\ntime,y.7,1,2,\n"))
    }

    @Test func stuckLocalServerCannotStallSampling() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SilentServer.self]
        let start = Date()
        let data = LocalHTTP.data(for: URLRequest(url: URL(string: "http://127.0.0.1:1/x")!),
                                  configuration: config, deadline: 0.5)
        #expect(data == nil)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func absurdModelSizesCannotOverflowTheTotal() {
        let json = #"{"models":[{"name":"a","size":9223372036854775808},{"name":"b","size":9223372036854775808},{"name":"c","size":5000}]}"#
        #expect(Parsers.ollamaModels(Data(json.utf8)).map(\.size) == [0, 0, 5000])
    }

    @Test func terminalControlCharactersAreNotPrinted() {
        #expect(Format.printable("模型\u{1B}[2J\n假的一行\u{9B}") == "模型 [2J 假的一行 ")
    }

    @Test func nettopThatStoppedEarlyIsUnreadable() {
        #expect(!NetworkAccounting.isComplete(nettop: ""))
        #expect(!NetworkAccounting.isComplete(nettop: "time,,bytes_in,bytes_out,\n"))
        #expect(NetworkAccounting.isComplete(nettop: "time,,bytes_in,bytes_out,\ntime,,bytes_in,bytes_out,\n"))
    }
}

@Suite struct HostileInputTests {
    @Test func commasInAProcessNameCannotForgeTraffic() {
        let output = "time,,bytes_in,bytes_out,\n12:00:00,a.1,18000000000000000000,1,.999,10,20,\n"
        #expect(Parsers.traffic(fromNettop: output) == [999: Traffic(bytesIn: 10, bytesOut: 20)])
    }

    @Test func absurdTrafficAndModelListsAreIgnored() {
        let output = "time,,bytes_in,bytes_out,\n12:00:00,a.1,18000000000000000000,1,\n"
        #expect(Parsers.traffic(fromNettop: output).isEmpty)
        let models = Array(repeating: #"{"name":"m","size":1}"#, count: 500).joined(separator: ",")
        #expect(Parsers.ollamaModels(Data("{\"models\":[\(models)]}".utf8)).count == 64)
        #expect(Parsers.ollamaModels(Data(("{\"models\":[]}" + String(repeating: " ", count: 2_000_000)).utf8)).isEmpty)
    }
}

@Suite struct CoreLayoutTests {
    @Test func barsFitTheCardOnAnyChip() {
        for count in [8, 10, 12, 16, 24, 32] {
            let width = CoreLayout.barWidth(count: count)
            #expect(width >= 2)
            // 兩組之間 8、長條之間 2
            #expect(width * Double(count) + 2 * Double(count - 2) + 8 <= CoreLayout.available)
        }
        #expect(CoreLayout.barWidth(count: 8) == 11)
        #expect(CoreLayout.barWidth(count: 0) == 11)
    }
}
