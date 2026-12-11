import Foundation

public enum MemoryAccounting {
    /// 「活動監視器」的「記憶體用量」：實體記憶體扣掉空閒與檔案快取。
    /// 不是 App、系統、壓縮三項相加；硬體保留與可清除的分頁也算已用。
    public static func used(total: UInt64, freePages: UInt64, speculativePages: UInt64,
                            fileBackedPages: UInt64, pageSize: UInt64) -> UInt64 {
        // vm_statistics64 的 free_count 含預讀分頁，而預讀分頁也算在檔案快取裡
        let unused = (freePages - min(freePages, speculativePages) + fileBackedPages) * pageSize
        return total - min(total, unused)
    }
}
