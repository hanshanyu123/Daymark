import SwiftUI

@available(iOS 26.0, *)
struct TimerBottomAccessoryView: View {
    let snapshot: ActiveTimerSnapshot
    let open: () -> Void
    let toggle: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        TimerAccessoryContent(snapshot: snapshot, inline: placement == .inline, open: open, toggle: toggle)
    }
}

struct TimerAccessoryContent: View {
    let snapshot: ActiveTimerSnapshot
    let inline: Bool
    let open: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: inline ? 2 : 8) {
            Button(action: open) {
                HStack(spacing: 9) {
                    if !inline {
                        Image(systemName: "timer")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(RoseInkTheme.accent)
                        Text(snapshot.title)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(RoseInkTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                    }
                    if snapshot.isPaused {
                        clock(at: snapshot.recordEndedAt ?? snapshot.startedAt)
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) { timeline in
                            clock(at: timeline.date)
                        }
                    }
                }
                .frame(maxWidth: inline ? nil : .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看当前计时，\(snapshot.title)")

            Button(action: toggle) {
                Image(systemName: snapshot.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: inline ? 15 : 18, weight: .semibold))
                    .foregroundStyle(RoseInkTheme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(snapshot.isPaused ? "继续计时" : "暂停计时")
            .sensoryFeedback(.impact(weight: .light), trigger: snapshot.isPaused)
        }
        .padding(.leading, inline ? 7 : 18)
        .padding(.trailing, inline ? 2 : 8)
    }

    private func clock(at date: Date) -> some View {
        Text(LedgerFormat.clock(Int(snapshot.elapsed(at: date))))
            .font(.system(size: inline ? 15 : 18, weight: .medium))
            .foregroundStyle(RoseInkTheme.heroNumber)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}
