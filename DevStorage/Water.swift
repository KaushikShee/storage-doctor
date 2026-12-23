import AppKit
import DevStorageCore
import SwiftUI

// Everything that moves by itself is a Core Animation layer: macOS plays it without waking the app.
// It stops while Storage Doctor is in the background and never starts when Reduce Motion is on.

/// A layer-backed view that redraws its layers when the size or appearance changes.
class MotionView: NSView {
    private var tokens: [NSObjectProtocol] = []
    private var drawnSize = CGSize.zero
    /// "-still YES" at launch switches the movement off, like Reduce Motion does.
    var moves: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !UserDefaults.standard.bool(forKey: "still") }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSpeed() }
            })
        }
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.redraw() } })
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        tokens.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        tokens = []
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.size != drawnSize { redraw() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    func redraw() {
        guard let layer, bounds.width > 0, bounds.height > 0 else { return }
        drawnSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        effectiveAppearance.performAsCurrentDrawingAppearance { draw(in: layer) }
        CATransaction.commit()
        updateSpeed()
    }

    /// Adds sublayers. Colours resolve for the current appearance.
    func draw(in layer: CALayer) {}

    /// Freezes the layers where they are, and continues from there later.
    private func updateSpeed() {
        guard let layer else { return }
        if NSApp.isActive, layer.speed == 0 {
            let paused = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else if !NSApp.isActive, layer.speed != 0 {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = now
        }
    }

    static func loop(_ key: String, _ values: [Any], _ duration: CFTimeInterval, offset: CFTimeInterval = 0, linear: Bool = false) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.timeOffset = offset
        if !linear {
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(1, values.count - 1))
        }
        return animation
    }
}

// MARK: Waves

/// A strip of water surface that rolls sideways.
struct WaveStrip: NSViewRepresentable {
    var front: NSColor
    var back: NSColor
    /// Width of one wave.
    var length: CGFloat = 160
    var swing: CGFloat = 6

    final class Strip: MotionView {
        var strip: WaveStrip?

        override func draw(in layer: CALayer) {
            guard let strip else { return }
            let size = bounds.size
            for (color, level, seconds, forward) in [(strip.back, 0.38, 14.0, false), (strip.front, 0.62, 9.0, true)] {
                let wave = CAShapeLayer()
                let path = CGMutablePath()
                let middle = size.height * level, half = strip.length / 2
                path.move(to: CGPoint(x: -strip.length, y: middle))
                var x = -strip.length, up = true
                while x < size.width + strip.length {
                    path.addQuadCurve(to: CGPoint(x: x + half, y: middle), control: CGPoint(x: x + half / 2, y: middle + (up ? -strip.swing : strip.swing) * 2))
                    x += half
                    up.toggle()
                }
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: -strip.length, y: size.height))
                path.closeSubpath()
                wave.path = path
                wave.fillColor = color.cgColor
                layer.addSublayer(wave)
                if moves {
                    let steps = forward ? [0, -strip.length] : [-strip.length, 0]
                    // One wave takes a fixed share of the time the design gives a whole window.
                    wave.add(Self.loop("transform.translation.x", steps, seconds * Double(strip.length) / 400, linear: true), forKey: "roll")
                }
            }
        }
    }

    func makeNSView(context: Context) -> Strip {
        let view = Strip()
        view.strip = self
        return view
    }

    func updateNSView(_ view: Strip, context: Context) {
        let changed = view.strip?.front != front || view.strip?.length != length
        view.strip = self
        if changed { view.redraw() }
    }
}

/// Water standing in something: a rolling surface over a filled body.
struct WaterFill: View {
    let level: Double
    let color: NSColor
    var strip: CGFloat = 22

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: -1) {
                Spacer(minLength: 0)
                WaveStrip(front: color, back: color.withAlphaComponent(0.45), length: max(60, proxy.size.width / 3), swing: strip * 0.2)
                    .frame(height: strip)
                    .opacity(level > 0 ? 1 : 0)
                Rectangle()
                    .fill(LinearGradient(colors: [Color(nsColor: color), Color(nsColor: color).opacity(0.86)], startPoint: .top, endPoint: .bottom))
                    .frame(height: max(0, proxy.size.height * min(1, max(0, level)) - strip / 2))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.spring(duration: 0.9, bounce: 0.2), value: level)
    }
}

/// A glass ball with water in it.
struct WaterOrb<Label: View>: View {
    let level: Double
    let color: NSColor
    @ViewBuilder var label: Label

    var body: some View {
        ZStack {
            WaterFill(level: level, color: color, strip: 34).clipShape(.circle).padding(5)
            BallShine()
            label.multilineTextAlignment(.center)
        }
        .aspectRatio(1, contentMode: .fit)
        .glass(.circle)
        .shadow(color: Color(hex: 0x28425F).opacity(0.28), radius: 28, y: 26)
    }
}

/// The light on a ball: bright towards the top left, shaded towards the bottom right.
struct BallShine: View {
    var shade = 0.24

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().fill(RadialGradient(
                    stops: [.init(color: .clear, location: 0.58), .init(color: Color(hex: 0x1E5496).opacity(shade), location: 1)],
                    center: .init(x: 0.40, y: 0.34), startRadius: 0, endRadius: size * 0.70
                ))
                Circle().stroke(
                    LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.15), .white.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1.5
                ).padding(0.75)
                glint(size * 0.30, size * 0.17, 0.85).rotationEffect(.degrees(-32)).position(x: size * 0.32, y: size * 0.18)
                glint(size * 0.22, size * 0.09, 0.7).rotationEffect(.degrees(-36)).position(x: size * 0.74, y: size * 0.835)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glint(_ width: CGFloat, _ height: CGFloat, _ strength: Double) -> some View {
        Ellipse()
            .fill(EllipticalGradient(colors: [.white.opacity(strength), .white.opacity(0)], center: .center))
            .frame(width: width, height: height)
    }
}

// MARK: Bubbles

/// A tinted glass ball that drifts a little and wobbles under the pointer.
struct Bubble<Label: View>: View {
    let safety: Safety
    let diameter: CGFloat
    /// Sets bubbles apart, so they don't move in step.
    var order = 0
    let action: () -> Void
    @ViewBuilder var label: Label

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RadialGradient(
                    stops: zip(safety.body, [0.3, 0.68, 1]).map { .init(color: $0, location: $1) },
                    center: .init(x: 0.45, y: 0.40), startRadius: 0, endRadius: diameter * 0.62
                ))
                BallShine(shade: safety == .rebuilds ? 0.36 : 0.18)
                label
                    .multilineTextAlignment(.center)
                    .padding(diameter * 0.10)
                    .scaleEffect(hovered && !still ? 1.06 : 1)
            }
            .frame(width: diameter, height: diameter)
            .glass(.circle, interactive: true)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .shadow(color: Color(hex: 0x28425F).opacity(0.24), radius: diameter * 0.09, y: diameter * 0.09)
        .scaleEffect(x: hovered && !still ? 1.05 : 1, y: hovered && !still ? 1.05 : 1)
        .animation(.spring(duration: 0.55, bounce: 0.6), value: hovered)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Name, number and unit, sized to the bubble they sit in.
struct BubbleLabel: View {
    let title: String
    let bytes: Int64
    let diameter: CGFloat

    var body: some View {
        let parts = Format.parts(bytes)
        VStack(spacing: diameter > 150 ? 4 : 1) {
            Text(title)
                .font(.system(size: min(17, max(10.5, diameter * 0.078)), weight: .bold))
                .lineLimit(diameter > 110 ? 2 : 1)
                .minimumScaleFactor(0.75)
            Text(parts.number)
                .font(Theme.display(max(13, diameter * 0.185)))
                .tracking(-diameter * 0.004)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(parts.unit).font(.system(size: diameter > 100 ? 12 : 10, weight: .semibold))
        }
        .foregroundStyle(Theme.ink)
        .monospacedDigit()
    }
}

// MARK: Backdrops

/// Sky, a low sun, and the sea from `line` down.
struct SurfaceBackdrop: View {
    /// Where the water starts, as a share of the height.
    let line: Double
    var sunAt = 0.76

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, surface = size.height * line
            ZStack(alignment: .topLeading) {
                LinearGradient(stops: [
                    .init(color: Theme.sky[0], location: 0), .init(color: Theme.sky[1], location: 0.6), .init(color: Theme.sky[2], location: 1),
                ], startPoint: .top, endPoint: .bottom).frame(height: surface + 20)
                Circle()
                    .fill(Theme.sun)
                    .frame(width: 500, height: 500)
                    .blur(radius: 30)
                    .opacity(0.85)
                    .position(x: size.width * sunAt, y: 60)
                VStack(spacing: -1) {
                    WaveStrip(front: Theme.waterLine, back: Theme.waterFar, length: 320, swing: 6).frame(height: 56)
                    LinearGradient(colors: Theme.sea, startPoint: .top, endPoint: .bottom)
                }
                .frame(height: size.height - surface + 34)
                .offset(y: surface - 34)
                Fizz(top: surface)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Pale water with large soft shapes drifting through it.
struct LagoonBackdrop: View {
    var fizz = false

    var body: some View {
        ZStack {
            LinearGradient(colors: Theme.lagoon, startPoint: .topLeading, endPoint: .bottomTrailing)
            Drift()
            if fizz { Fizz(top: 200) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Small bubbles rising to `top`.
private struct Fizz: NSViewRepresentable {
    let top: CGFloat

    final class Bubbles: MotionView {
        var top: CGFloat = 0
        private static let bubbles: [(x: CGFloat, size: CGFloat, seconds: Double)] = [
            (0.07, 14, 9), (0.26, 9, 11), (0.42, 13, 13), (0.50, 18, 10), (0.62, 10, 8), (0.85, 13, 12), (0.965, 9, 9),
        ]

        override func draw(in layer: CALayer) {
            guard moves else { return }
            let climb = max(60, bounds.height - top)
            for (index, bubble) in Self.bubbles.enumerated() {
                let ring = CALayer()
                ring.frame = CGRect(x: bounds.width * bubble.x, y: bounds.height, width: bubble.size, height: bubble.size)
                ring.cornerRadius = bubble.size / 2
                ring.borderWidth = 1.5
                ring.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
                ring.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
                layer.addSublayer(ring)
                let offset = Double(index) * 1.7
                ring.add(Self.loop("transform.translation.y", [0, -climb], bubble.seconds, offset: offset, linear: true), forKey: "rise")
                ring.add(Self.loop("transform.translation.x", [0, 14, -6], bubble.seconds, offset: offset), forKey: "sway")
                ring.add(Self.loop("opacity", [1, 1, 0], bubble.seconds, offset: offset), forKey: "fade")
            }
        }
    }

    func makeNSView(context: Context) -> Bubbles {
        let view = Bubbles()
        view.top = top
        return view
    }

    func updateNSView(_ view: Bubbles, context: Context) {
        guard view.top != top else { return }
        view.top = top
        view.redraw()
    }
}

private struct Drift: NSViewRepresentable {
    final class Shapes: MotionView {
        override func draw(in layer: CALayer) {
            let size = bounds.size
            let places: [(CGPoint, CGFloat, Double)] = [
                (CGPoint(x: size.width * 0.04, y: size.height * 0.86), 450, 18), (CGPoint(x: size.width * 0.66, y: size.height * 0.02), 440, 21),
                (CGPoint(x: size.width * 0.90, y: size.height * 0.78), 450, 17),
            ]
            for (index, (center, width, seconds)) in places.enumerated() {
                let color = Theme.drifts[index]
                let shape = CAGradientLayer()
                shape.type = .radial
                shape.colors = [color.blended(withFraction: 0.12, of: .white) ?? color, color, color.blended(withFraction: 0.10, of: NSColor(hex: 0x547AA2)) ?? color].map(\.cgColor)
                shape.locations = [0, 0.62, 1]
                shape.startPoint = CGPoint(x: 0.42, y: 0.40)
                shape.endPoint = CGPoint(x: 1, y: 1)
                shape.bounds = CGRect(x: 0, y: 0, width: width, height: width * 0.93)
                shape.position = center
                let mask = CAShapeLayer()
                mask.path = Self.blob(shape.bounds, [0.58, 0.42, 0.46, 0.54, 0.52, 0.60, 0.40, 0.48])
                shape.mask = mask
                layer.addSublayer(shape)
                guard moves else { continue }
                let other = Self.blob(shape.bounds, [0.42, 0.58, 0.60, 0.40, 0.46, 0.42, 0.58, 0.54])
                mask.add(Self.loop("path", [mask.path!, other, mask.path!], seconds), forKey: "morph")
                shape.add(Self.loop("transform.rotation.z", [0, 0.49, 0], seconds), forKey: "turn")
                shape.add(Self.loop("transform.translation.x", [0, 46, 0], seconds), forKey: "drift")
                shape.add(Self.loop("transform.translation.y", [0, -30, 0], seconds), forKey: "float")
            }
        }

        /// An egg with a different radius at each corner, as in the design.
        private static func blob(_ box: CGRect, _ r: [CGFloat]) -> CGPath {
            let path = CGMutablePath(), w = box.width, h = box.height, k: CGFloat = 0.5523
            // Horizontal radii: top left, top right, bottom right, bottom left. Then the vertical ones.
            let (tl, tr, br, bl) = (r[0] * w, r[1] * w, r[2] * w, r[3] * w), (vtl, vtr, vbr, vbl) = (r[4] * h, r[5] * h, r[6] * h, r[7] * h)
            path.move(to: CGPoint(x: tl, y: 0))
            path.addLine(to: CGPoint(x: w - tr, y: 0))
            path.addCurve(to: CGPoint(x: w, y: vtr), control1: CGPoint(x: w - tr * (1 - k), y: 0), control2: CGPoint(x: w, y: vtr * (1 - k)))
            path.addLine(to: CGPoint(x: w, y: h - vbr))
            path.addCurve(to: CGPoint(x: w - br, y: h), control1: CGPoint(x: w, y: h - vbr * (1 - k)), control2: CGPoint(x: w - br * (1 - k), y: h))
            path.addLine(to: CGPoint(x: bl, y: h))
            path.addCurve(to: CGPoint(x: 0, y: h - vbl), control1: CGPoint(x: bl * (1 - k), y: h), control2: CGPoint(x: 0, y: h - vbl * (1 - k)))
            path.addLine(to: CGPoint(x: 0, y: vtl))
            path.addCurve(to: CGPoint(x: tl, y: 0), control1: CGPoint(x: 0, y: vtl * (1 - k)), control2: CGPoint(x: tl * (1 - k), y: 0))
            path.closeSubpath()
            return path
        }
    }

    func makeNSView(context: Context) -> Shapes { Shapes() }
    func updateNSView(_ view: Shapes, context: Context) {}
}

/// Rings spreading from something that is listening.
struct SonarRings: View {
    let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if !still {
            Rings().frame(width: diameter * 2.1, height: diameter * 2.1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct Rings: NSViewRepresentable {
        final class View: MotionView {
            override func draw(in layer: CALayer) {
                let size = bounds.width / 2.1
                for index in 0..<3 {
                    let ring = CALayer()
                    ring.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                    ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
                    ring.cornerRadius = size / 2
                    ring.borderWidth = 2.5
                    ring.borderColor = NSColor(hex: 0x7CB2E8).withAlphaComponent(0.85).cgColor
                    layer.addSublayer(ring)
                    let offset = Double(index) * 1.3
                    ring.add(Self.loop("transform.scale", [0.95, 2.08], 3.9, offset: offset, linear: true), forKey: "spread")
                    ring.add(Self.loop("opacity", [0.95, 0], 3.9, offset: offset, linear: true), forKey: "fade")
                }
            }
        }
        func makeNSView(context: Context) -> View { View() }
        func updateNSView(_ view: View, context: Context) {}
    }
}
