import SwiftUI

struct ProgressShimmerOverlay: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.5

    var body: some View {
        GeometryReader { geo in
            if active && !reduceMotion {
                LinearGradient(
                    colors: [.clear, .white.opacity(0.65), RoseInkTheme.accentSoft.opacity(0.8), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: max(40, geo.size.width * 0.45))
                .offset(x: geo.size.width * phase)
                .onAppear {
                    phase = -0.5
                    withAnimation(.easeOut(duration: 0.65)) {
                        phase = 1.25
                    }
                }
            }
        }
        .clipShape(Capsule())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CompletionSparkleBurst: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    private static let dots: [(angle: Double, distance: CGFloat, size: CGFloat, primary: Bool)] = [
        (-165, 22, 3.5, true),
        (-132, 26, 4.0, false),
        (-95, 24, 3.0, true),
        (-58, 25, 4.5, false),
        (-22, 22, 3.5, true),
        (16, 24, 4.0, false),
        (52, 26, 3.0, true),
        (92, 22, 4.0, false),
        (134, 25, 3.5, true),
        (168, 20, 3.0, false)
    ]

    var body: some View {
        ZStack {
            if active && !reduceMotion {
                ForEach(Array(Self.dots.enumerated()), id: \.offset) { _, dot in
                    let radians = dot.angle * .pi / 180
                    let radius = dot.distance * (0.25 + 0.75 * progress)
                    Circle()
                        .fill(dot.primary ? RoseInkTheme.accent : RoseInkTheme.barMuted)
                        .frame(width: dot.size, height: dot.size)
                        .offset(x: cos(radians) * radius, y: sin(radians) * radius)
                        .opacity(progress < 0.2 ? Double(progress / 0.2) * 0.9 : Double(max(0, 1 - (progress - 0.2) / 0.8)) * 0.9)
                        .scaleEffect(0.6 + 0.5 * (1 - progress))
                }
                .onAppear {
                    progress = 0
                    withAnimation(.easeOut(duration: 0.9)) {
                        progress = 1
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
