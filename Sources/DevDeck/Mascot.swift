import DevDeckCore
import SwiftUI

/// 黑化的 Claude：長角的星芒，臉跟著心情變。座標以 44×44 設計。
struct Mascot: View {
    let mood: VillainMood

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 44, y: size.height / 44)

            // 角（畫在身體後面）
            for flip in [false, true] {
                var horn = Path()
                horn.move(to: point(12, 15, flip))
                horn.addQuadCurve(to: point(6, 1, flip), control: point(5, 11, flip))
                horn.addQuadCurve(to: point(19, 10, flip), control: point(15, 3, flip))
                context.fill(horn, with: .linearGradient(
                    Gradient(colors: [Color(hex: 0x8A3B2E), Color(hex: 0x4A1F1C), Color(hex: 0x2A1210)]),
                    startPoint: CGPoint(x: 22, y: 0), endPoint: CGPoint(x: 22, y: 16)))
            }

            // 不等長的星芒身體
            var body = Path()
            let radii: [CGFloat] = [17, 19.5, 18, 20, 17.5, 19, 18.5, 20.5, 17, 19.5, 18]
            for i in 0..<radii.count * 2 {
                let angle = CGFloat(i) / CGFloat(radii.count * 2) * 2 * .pi - .pi / 2
                let r = i.isMultiple(of: 2) ? radii[i / 2] : 13.5
                let p = CGPoint(x: 22 + cos(angle) * r, y: 24 + sin(angle) * r)
                if i == 0 { body.move(to: p) } else { body.addLine(to: p) }
            }
            body.closeSubpath()
            let skin = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(hex: 0xEE9268), Theme.brand, Color(hex: 0xB9553A)]),
                startPoint: CGPoint(x: 12, y: 6), endPoint: CGPoint(x: 32, y: 44))
            context.fill(body, with: skin)
            context.stroke(body, with: skin, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))

            // 反光
            context.fill(Path(ellipseIn: CGRect(x: 13, y: 11, width: 9, height: 3)),
                         with: .color(.white.opacity(0.22)))

            face(context)
        }
        .accessibilityHidden(true)
    }

    private func point(_ x: CGFloat, _ y: CGFloat, _ flip: Bool) -> CGPoint {
        CGPoint(x: flip ? 44 - x : x, y: y)
    }

    private func face(_ context: GraphicsContext) {
        let ink = Color(hex: 0x1A0610)
        let squint: CGFloat = mood == .furious || mood == .starved ? 1.6 : mood == .cramped ? 1 : 0

        // 斜眼：內側壓低
        for flip in [false, true] {
            var eye = Path()
            eye.move(to: point(11.5, 19 - squint, flip))
            eye.addLine(to: point(20, 22.5 + squint * 0.4, flip))
            eye.addQuadCurve(to: point(11.5, 19 - squint, flip), control: point(13, 27 - squint, flip))
            context.fill(eye, with: .color(ink))
            // 眼睛是臉上最亮的點
            let glow = mood == .furious || mood == .starved ? Theme.critical : Color(hex: 0xFFF2A8)
            let x = point(15.4, 0, flip).x
            context.fill(Path(ellipseIn: CGRect(x: x - 2.8, y: 19.9, width: 5.6, height: 5.6)), with: .color(glow.opacity(0.35)))
            context.fill(Path(ellipseIn: CGRect(x: x - 1.7, y: 21, width: 3.4, height: 3.4)), with: .color(glow))
        }

        var mouth = Path()
        switch mood {
        case .calm: // 歪嘴竊笑
            mouth.move(to: CGPoint(x: 15, y: 31))
            mouth.addQuadCurve(to: CGPoint(x: 31, y: 28), control: CGPoint(x: 24, y: 35))
            mouth.addQuadCurve(to: CGPoint(x: 15, y: 31), control: CGPoint(x: 24, y: 39))
        case .hasty, .greedy, .furious, .starved: // 張大嘴
            mouth.move(to: CGPoint(x: 12.5, y: 28.5))
            mouth.addQuadCurve(to: CGPoint(x: 31.5, y: 28.5), control: CGPoint(x: 22, y: 32))
            mouth.addQuadCurve(to: CGPoint(x: 12.5, y: 28.5), control: CGPoint(x: 22, y: 43))
        case .cramped: // 咬牙
            mouth.addRoundedRect(in: CGRect(x: 14, y: 29.5, width: 16, height: 6), cornerSize: CGSize(width: 3, height: 3))
        }
        context.fill(mouth, with: .color(ink))

        // 尖牙
        let top: CGFloat = mood == .calm ? 32.2 : mood == .cramped ? 29.5 : 30.2
        for x: CGFloat in [17.5, 26.5] {
            var fang = Path()
            fang.move(to: CGPoint(x: x - 2, y: top))
            fang.addLine(to: CGPoint(x: x + 2, y: top))
            fang.addLine(to: CGPoint(x: x, y: top + 3.8))
            fang.closeSubpath()
            context.fill(fang, with: .color(.white))
        }
    }
}
