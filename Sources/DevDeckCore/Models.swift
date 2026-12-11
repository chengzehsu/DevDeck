import Foundation

/// PID 會被系統重複使用，所以動手前一定要連啟動時間一起比對。
public struct ProcessIdentity: Hashable, Sendable {
    public let pid: Int32
    public let startTime: Double
    public init(pid: Int32, startTime: Double) { self.pid = pid; self.startTime = startTime }
}

public struct Proc: Sendable, Equatable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var startTime: Double
    public var path: String
    public var cwd: String
    /// 與「活動監視器」相同的 phys_footprint，不是 RSS
    public var footprint: UInt64
    /// 單核百分比；要取樣兩次才算得出來
    public var cpu: Double?

    public init(pid: Int32, ppid: Int32 = 1, uid: UInt32 = 501, startTime: Double = 0,
                path: String, cwd: String = "/", footprint: UInt64 = 0, cpu: Double? = 0) {
        self.pid = pid; self.ppid = ppid; self.uid = uid; self.startTime = startTime
        self.path = path; self.cwd = cwd; self.footprint = footprint; self.cpu = cpu
    }

    public var identity: ProcessIdentity { ProcessIdentity(pid: pid, startTime: startTime) }
    public var executable: String { (path as NSString).lastPathComponent }
}

public struct Listener: Sendable, Equatable {
    public var pid: Int32
    public var port: Int
    /// 目前連進這個埠的已建立連線數
    public var connections: Int
    public init(pid: Int32, port: Int, connections: Int = 0) {
        self.pid = pid; self.port = port; self.connections = connections
    }
}

public enum SessionStatus: String, Sendable { case idle, busy, shell, unknown }

public struct ClaudeSession: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var cwd: String
    public var status: SessionStatus
    public var statusSince: Date
    public var sessionID: String
    /// 名稱是自動編的代號（例如 user-29），畫面上改用對話標題
    public var autoName: Bool
    public init(pid: Int32, name: String, cwd: String, status: SessionStatus, statusSince: Date,
                sessionID: String = "", autoName: Bool = false) {
        self.pid = pid; self.name = name; self.cwd = cwd; self.status = status; self.statusSince = statusSince
        self.sessionID = sessionID; self.autoName = autoName
    }
}

public struct OllamaModel: Sendable, Equatable {
    public var name: String
    public var size: UInt64
    public init(name: String, size: UInt64) { self.name = name; self.size = size }
}

/// 有 Dock 圖示的一般 App
public struct RunningApp: Sendable, Equatable {
    public var pid: Int32
    public var bundleID: String
    public var name: String
    public var bundlePath: String
    public var isFrontmost: Bool
    public init(pid: Int32, bundleID: String, name: String, bundlePath: String, isFrontmost: Bool = false) {
        self.pid = pid; self.bundleID = bundleID; self.name = name
        self.bundlePath = bundlePath; self.isFrontmost = isFrontmost
    }
}

public enum CleanupKind: Int, CaseIterable, Sendable { case devServer, model, app, claudeSession }

/// 刻意沒有強制砍除（SIGKILL）這個選項
public enum CleanupAction: Sendable, Equatable {
    case terminate(ProcessIdentity)
    case quitApp(ProcessIdentity)
    case unloadModel(String)
    /// 走 `docker desktop stop`，不是對程序送訊號
    case stopDocker
}

public struct CleanupItem: Identifiable, Sendable, Equatable {
    public var id: String
    public var kind: CleanupKind
    public var title: String
    public var detail: String
    public var bytes: UInt64
    public var preselected: Bool
    /// 沒有預先打勾的原因
    public var caution: String?
    public var action: CleanupAction
    /// 記憶體分頁哪一列可以直接收掉它（AppGroup 的 id）
    public var group: String?
    /// 已經閒置多久；忙碌中或無從判斷是 nil
    public var idleFor: TimeInterval?
    public init(id: String, kind: CleanupKind, title: String, detail: String, bytes: UInt64,
                preselected: Bool, caution: String?, action: CleanupAction,
                group: String? = nil, idleFor: TimeInterval? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.detail = detail; self.bytes = bytes
        self.preselected = preselected; self.caution = caution; self.action = action
        self.group = group; self.idleFor = idleFor
    }
}

/// 清理規則的全部輸入。規則本身是純函式，不碰系統。
public struct Machine: Sendable {
    public var procs: [Int32: Proc]
    public var listeners: [Listener]
    public var sessions: [ClaudeSession]
    public var models: [OllamaModel]
    public var apps: [RunningApp]
    /// 最後一次看到這個程序有連線或在忙的時間
    public var lastActive: [ProcessIdentity: Date]
    /// 系統代管程序（例如虛擬機器）→ 負責它的程序
    public var responsible: [Int32: Int32]
    public var now: Date
    public var selfPID: Int32
    public var uid: UInt32
    public var home: String
    /// 執行中的容器數；查不到是 nil
    public var containers: Int?
    /// 系統正在替它播放或收音的程序
    public var audioPIDs: Set<Int32> = []
    /// launchd 直接管理的程序
    public var services: Set<Int32> = []
    /// 播放狀態或常駐服務查不到：寧可都不預先勾選
    public var unverified = false
    /// lsof 查不到：不是「沒有人佔用 Port」
    public var portsUnknown = false
    /// App 路徑 → 最後一次看到它被使用
    public var lastUsed: [String: Date] = [:]
    /// 監聽程序第一次被看到的時間
    public var firstSeen: [ProcessIdentity: Date] = [:]

    public init(procs: [Proc], listeners: [Listener] = [], sessions: [ClaudeSession] = [],
                models: [OllamaModel] = [], apps: [RunningApp] = [],
                lastActive: [ProcessIdentity: Date] = [:], responsible: [Int32: Int32] = [:],
                now: Date, selfPID: Int32 = 999_999, uid: UInt32 = 501, home: String) {
        self.procs = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        self.listeners = listeners; self.sessions = sessions; self.models = models; self.apps = apps
        self.lastActive = lastActive; self.responsible = responsible
        self.now = now; self.selfPID = selfPID; self.uid = uid; self.home = home
    }
}
