import AppKit
import SwiftUI

/// 系統毛玻璃（behind-window）。同時把承載它的視窗設成透明，玻璃才看得到後面的桌面。
struct GlassBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = TransparentHostingVisualEffect()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.isEmphasized = false
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

private final class TransparentHostingVisualEffect: NSVisualEffectView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let w = window else { return }
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        DispatchQueue.main.async { [weak w] in
            w?.contentView?.superview?.wantsLayer = true
        }
    }
}

/// 面板外殼：系統毛玻璃、中性深灰、一道很淡的上緣反光
struct GlassPanel: ViewModifier {
    var live = true

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    if live { GlassBackground() } else { Theme.abyss }
                    Theme.glassTint
                    LinearGradient(colors: [.white.opacity(0.05), .clear],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.14))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.07)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false))
    }
}

extension View {
    func glassPanel(live: Bool = true) -> some View { modifier(GlassPanel(live: live)) }

    /// 卡片：扁平的深色嵌入面，不描亮邊
    func card() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.inset))
    }
}
