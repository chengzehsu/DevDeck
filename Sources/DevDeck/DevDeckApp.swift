import AppKit
import DevDeckCore
import SwiftUI

@main
struct DevDeckApp: App {
    @StateObject private var store: Store

    init() {
        let args = CommandLine.arguments
        // DevDeck --snapshot <資料夾> [--live]：把畫面存成 PNG；--live 用這台機器的即時資料
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            if args.contains("--live") && RepositoryGuard.contains(args[i + 1]) {
                FileHandle.standardError.write(Data("--live 是真實資料，不能存進版本庫，請改用其他資料夾\n".utf8))
                exit(1)
            }
            MainActor.assumeIsolated { Preview.snapshot(to: args[i + 1], live: args.contains("--live")) }
            exit(0)
        }
        // build.sh 用：產生 App 圖示
        if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count {
            MainActor.assumeIsolated { Preview.iconset(to: args[i + 1]) }
            exit(0)
        }
        // DevDeck --probe：印出實際量到的數字和清理清單，不動任何東西
        if args.contains("--probe") {
            Preview.probe()
            exit(0)
        }
        let store = Store()
        _store = StateObject(wrappedValue: store)
        if LaunchMode.opensWindow(args) {
            if let tab = Tab.allCases.first(where: { "\($0)" == LaunchMode.tab(args) }) { store.tab = tab }
            DispatchQueue.main.async { MainActor.assumeIsolated { VerificationWindow.open(store) } }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store)
                .background(WindowVisibility { store.setPanelVisible($0) })
        } label: {
            Image(nsImage: MenuIcon.draw(claude: store.quota?.fiveHour.flatMap { $0.resetsAt > store.now ? $0.used : nil },
                                         memory: store.host.memFraction * 100))
        }
        .menuBarExtraStyle(.window)
    }
}

/// 選單列圖示：左邊記憶體、右邊 Claude 5 小時額度，兩根小量表加一個數字。
/// 有瀏海的機器選單列很擠，寬度壓在最小。
enum MenuIcon {
    static func draw(claude: Double?, memory: Double) -> NSImage {
        let text = (claude.map { "\(Int($0.rounded()))%" } ?? "—") as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textSize = text.size(withAttributes: attributes)
        let image = NSImage(size: NSSize(width: 13 + textSize.width, height: 16), flipped: false) { rect in
            // 左記憶體、右 Claude：數字緊貼它代表的那根；角只長在 Claude 那根
            NSColor.black.setFill()
            let horn = NSBezierPath()
            horn.move(to: NSPoint(x: 6, y: 13))
            horn.line(to: NSPoint(x: 10, y: 16))
            horn.line(to: NSPoint(x: 10, y: 13))
            horn.close()
            horn.fill()
            for (i, value) in [memory, claude ?? 0].enumerated() {
                let track = NSRect(x: CGFloat(i) * 6, y: 1, width: 4, height: 11)
                NSColor.black.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
                NSColor.black.setFill()
                let fill = NSRect(x: track.minX, y: track.minY, width: track.width,
                                  height: max(2, (track.height * min(100, value) / 100).rounded()))
                NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
            }
            text.draw(at: NSPoint(x: 13, y: (rect.height - textSize.height) / 2), withAttributes: attributes)
            return true
        }
        // 樣板圖：跟著選單列深淺色自動反白
        image.isTemplate = true
        image.accessibilityDescription = "DevDeck：Claude \(text)，記憶體 \(Int(memory.rounded()))%"
        return image
    }
}

/// MenuBarExtra 的視窗沒有可靠的出現／消失事件，改看視窗遮蔽狀態
struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    final class Tracker: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                guard let window else { return }
                self?.onChange?(window.occlusionState.contains(.visible))
            }
            DispatchQueue.main.async { [weak self] in self?.onChange?(window.occlusionState.contains(.visible)) }
        }
    }

    func makeNSView(context: Context) -> Tracker {
        let view = Tracker()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: Tracker, context: Context) { view.onChange = onChange }
}

/// 核對數字用的一般視窗：同一個面板、同一套更新迴圈。浮在最上層，被蓋住時才不會停止取樣。
@MainActor enum VerificationWindow {
    private static var window: NSWindow?

    static func open(_ store: Store) {
        let view = PanelView(store: store).background(WindowVisibility { store.setPanelVisible($0) })
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "DevDeck 核對"
        w.styleMask = [.titled, .closable]
        w.level = .floating
        w.center()
        window = w
        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
    }
}
