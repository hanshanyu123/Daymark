import SwiftUI

struct FocusRibbonView: View {
    enum Mode: Equatable { case standby, running, paused }

    let state: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var motion = SilkMotion()
    @State private var settling = false

    private struct Playback: Equatable {
        let state: Mode
        let animate: Bool
    }

    static func frameInterval(mode: Mode, lowPowerMode: Bool, reduceMotion: Bool, isActive: Bool) -> TimeInterval? {
        guard isActive, !reduceMotion else { return nil }
        if lowPowerMode { return 1.0 / 12 }
        return mode == .running ? 1.0 / 24 : 1.0 / 15
    }

    var body: some View {
        let interval = Self.frameInterval(mode: state, lowPowerMode: lowPower,
                                          reduceMotion: reduceMotion, isActive: scenePhase == .active)
        let playback = Playback(state: state, animate: interval != nil)
        TimelineView(.animation(minimumInterval: interval,
                                paused: interval == nil || (state != .running && !settling))) { timeline in
            let sample = motion.sample(at: timeline.date)
            Canvas { context, size in
                drawSilk(in: context, size: size, sample: sample)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: playback) {
            let changes = motion.move(to: state, animated: playback.animate, at: .now)
            settling = changes && state != .running
            guard settling else { return }
            do {
                try await Task.sleep(for: .milliseconds(650))
                motion.settle(at: .now)
                settling = false
            } catch {
                // A new playback state takes over the current phase.
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func drawSilk(in context: GraphicsContext, size: CGSize, sample: SilkMotion.Sample) {
        guard size.width > 0, size.height > 0 else { return }
        let time = sample.phase
        let strength = sample.amplitude / 51
        let paper = RoseInkTheme.color(0xFFF9F7)
        let peach = RoseInkTheme.color(0xFFDFD6)
        let blush = RoseInkTheme.color(0xFFB2BC)
        let coral = RoseInkTheme.color(0xFF6E86)
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: x * size.width, y: y * size.height)
        }
        let bounds = Path(CGRect(origin: .zero, size: size))
        let drift = 0.09 * sin(time * 0.31)
        context.fill(bounds, with: .linearGradient(Gradient(colors: [blush, peach, paper, .white, paper, peach, blush]),
                                                   startPoint: point(0.15 + drift, -0.12),
                                                   endPoint: point(0.85 - drift, 1.12)))

        // Each fold is bounded by two Bézier curves. The thin highlights follow
        // the same control points as the fabric, so they never slide off its edge.
        func fold(_ heights: [Double], depth: Double, tint: Color, period: Double,
                  offset: Double, opacity: Double) {
            let phase = time * 2 * .pi / period + offset
            let swing = strength * 0.10
            let x1 = 0.27 + 0.18 * sin(phase)
            let x2 = 0.73 + 0.16 * cos(phase * 0.83)
            let a = heights[0] + swing * sin(phase * 0.84)
            let b = heights[1] + swing * 1.8 * cos(phase)
            let c = heights[2] - swing * 1.6 * sin(phase * 1.12)
            let e = heights[3] - swing * cos(phase * 0.93)
            func edge(_ fraction: Double) -> [CGPoint] {
                let t = depth * fraction
                return [point(-0.1, a + t), point(x1, b - t * 0.76),
                        point(x2, c + t * 1.24), point(1.1, e + t * 0.42)]
            }
            let rim = edge(0)
            let hem = edge(1)
            var fabric = Path()
            fabric.move(to: rim[0])
            fabric.addCurve(to: rim[3], control1: rim[1], control2: rim[2])
            fabric.addLine(to: hem[3])
            fabric.addCurve(to: hem[0], control1: hem[2], control2: hem[1])
            fabric.closeSubpath()
            let sheen = 0.48 + 0.26 * sin(phase)
            let light = Gradient(stops: [
                .init(color: tint.opacity(opacity), location: 0),
                .init(color: .white.opacity(0.55), location: sheen),
                .init(color: tint.opacity(opacity * 0.82), location: 1)
            ])
            context.fill(fabric, with: .linearGradient(light, startPoint: point(0, 0), endPoint: point(1, 0)))
            for index in 0..<10 {
                let f = Double(index) / 10
                let p = edge(f * f)
                var thread = Path()
                thread.move(to: p[0])
                thread.addCurve(to: p[3], control1: p[1], control2: p[2])
                let color = index == 0 ? Color.white.opacity(0.82) : tint.opacity((1 - f) * opacity * 0.65)
                context.stroke(thread, with: .color(color), lineWidth: index == 0 ? 1.2 : 0.55)
            }
        }

        fold([0.23, -0.20, 0.44, 0.02], depth: -0.26, tint: blush, period: 24, offset: 0, opacity: 0.52)
        fold([0.38, -0.06, 0.27, -0.08], depth: -0.22, tint: coral, period: 19, offset: 2, opacity: 0.28)
        fold([-0.09, 0.32, 0.04, 0.46], depth: -0.18, tint: peach, period: 16, offset: 4, opacity: 0.65)
        fold([0.44, 0.93, 0.43, 0.84], depth: 0.31, tint: blush, period: 20, offset: 2, opacity: 0.60)
        fold([0.82, 0.40, 0.98, 0.40], depth: 0.27, tint: coral, period: 17, offset: 0.6, opacity: 0.42)
        fold([0.58, 0.99, 0.57, 0.99], depth: 0.30, tint: RoseInkTheme.accent, period: 22, offset: 4, opacity: 0.35)
        fold([1.03, 0.53, 1.02, 0.59], depth: 0.27, tint: .white, period: 15, offset: 1.1, opacity: 0.54)

        // Reserve quiet, high-contrast areas for the dial and the bottom controls.
        let veil = Gradient(stops: [
            .init(color: paper.opacity(0.24), location: 0),
            .init(color: paper.opacity(0.08), location: 0.22),
            .init(color: paper.opacity(0.70), location: 0.45),
            .init(color: paper.opacity(0.04), location: 0.68),
            .init(color: paper.opacity(0.8), location: 1)
        ])
        context.fill(bounds, with: .linearGradient(veil, startPoint: .zero, endPoint: point(0, 1)))
    }
}

private struct SilkMotion {
    struct Sample {
        var phase: Double
        var speed: Double
        var amplitude: Double
    }

    private let transition = 0.65
    private var anchor: Date?
    private var initial = Sample(phase: 0, speed: 0, amplitude: 28)
    private var speed: Double = 0
    private var amplitude: Double = 28

    func sample(at now: Date) -> Sample {
        guard let anchor else { return initial }
        let elapsed = max(0, now.timeIntervalSince(anchor))
        let t = min(elapsed / transition, 1)
        let ease = t * t * (3 - 2 * t)
        // Integrate smoothstep velocity to avoid phase jumps when pausing or resuming.
        let integratedEase = t * t * t * (1 - t / 2)
        let travel = transition * (initial.speed * t + (speed - initial.speed) * integratedEase)
            + max(0, elapsed - transition) * speed
        return Sample(phase: initial.phase + travel, speed: initial.speed + (speed - initial.speed) * ease,
                      amplitude: initial.amplitude + (amplitude - initial.amplitude) * ease)
    }

    mutating func move(to state: FocusRibbonView.Mode, animated: Bool, at now: Date) -> Bool {
        var current = sample(at: now)
        let nextAmplitude: Double = state == .standby ? 28 : (state == .running ? 51 : max(current.amplitude, 44))
        let nextSpeed: Double = state == .running && animated ? 1 : 0
        if !animated || (anchor == nil && state == .paused) {
            current.speed = 0
            current.amplitude = nextAmplitude
        }
        initial = current
        anchor = now
        speed = nextSpeed
        amplitude = nextAmplitude
        return animated && (current.speed != nextSpeed || current.amplitude != nextAmplitude)
    }

    mutating func settle(at now: Date) {
        initial = sample(at: now)
        anchor = now
    }
}
