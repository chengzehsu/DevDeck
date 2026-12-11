import Testing
@testable import DevDeckCore

@Suite struct LaunchModes {
    // 核對數字用：選單列面板沒辦法截圖，要能開在一般視窗裡
    @Test func windowIsOnlyOpenedWhenAskedFor() {
        #expect(LaunchMode.opensWindow(["DevDeck", "--window"]))
        #expect(!LaunchMode.opensWindow(["DevDeck"]))
    }

    @Test func theTabToCheckCanBeChosen() {
        #expect(LaunchMode.tab(["DevDeck", "--window", "--tab", "ports"]) == "ports")
        #expect(LaunchMode.tab(["DevDeck", "--window", "--tab"]) == nil)
    }
}
