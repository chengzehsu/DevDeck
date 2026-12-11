import Testing
import DevDeckCore

/// 大數字要和「活動監視器」的「記憶體用量」一致：實體記憶體扣掉空閒與檔案快取。
/// 只把 App、系統、壓縮三項相加會少算硬體保留與可清除的部分（32 GB 機器實測少 1.3 GB）。
@Suite struct MemoryAccountingTests {
    let page: UInt64 = 16_384
    let total: UInt64 = 32 * 1_073_741_824

    @Test func usedIsPhysicalMinusFreeAndFileCache() {
        let used = MemoryAccounting.used(total: total, freePages: 53_000, speculativePages: 1_000,
                                         fileBackedPages: 459_366, pageSize: page)
        // 預讀分頁同時算在 free 與檔案快取裡，只能扣一次
        #expect(used == total - (52_000 + 459_366) * page)
    }

    @Test func neverUnderflows() {
        #expect(MemoryAccounting.used(total: page, freePages: 10, speculativePages: 20,
                                      fileBackedPages: 10, pageSize: page) == 0)
    }
}
