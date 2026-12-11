import Foundation
import Testing
@testable import DevDeckCore

@Suite struct UpdateCheckTests {
    private func latest(_ tag: String) -> Data { Data(#"{"tag_name":"\#(tag)","html_url":"https://example.com/x"}"#.utf8) }

    @Test func offersOnlyANewerVersion() {
        #expect(UpdateCheck.newVersion(in: latest("v0.1.1"), current: "0.1.0") == "0.1.1")
        #expect(UpdateCheck.newVersion(in: latest("v0.10.0"), current: "0.9.0") == "0.10.0")
        #expect(UpdateCheck.newVersion(in: latest("v0.2"), current: "0.1.9") == "0.2")
        #expect(UpdateCheck.newVersion(in: latest("v0.1.0"), current: "0.1.0") == nil)
        #expect(UpdateCheck.newVersion(in: latest("v0.1"), current: "0.1.0") == nil)
        #expect(UpdateCheck.newVersion(in: latest("v0.0.9"), current: "0.1.0") == nil)
    }

    @Test func ignoresAnythingThatIsNotAPlainVersion() {
        #expect(UpdateCheck.newVersion(in: latest("v9.0.0-beta"), current: "0.1.0") == nil)
        #expect(UpdateCheck.newVersion(in: latest("請到別的網站下載"), current: "0.1.0") == nil)
        #expect(UpdateCheck.newVersion(in: Data(#"{"message":"Not Found"}"#.utf8), current: "0.1.0") == nil)
        #expect(UpdateCheck.newVersion(in: latest("v0.2.0"), current: "") == nil)
    }
}
