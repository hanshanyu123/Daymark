import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct StudyTimerLiveActivity: Widget {
    private static let accent = Color(.sRGB, red: 1.0, green: 133.0 / 255.0, blue: 161.0 / 255.0)
    private static let focusURL = URL(string: "studyledger://focus")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StudyTimerAttributes.self) { context in
            lockScreenView(context: context)
                .widgetURL(Self.focusURL)
                .activityBackgroundTint(.clear)
                .activitySystemActionForegroundColor(Self.accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.trailing) {
                    pauseControl(context, size: 34)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 12) {
                        heading(context.state)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(1)
                        clockView(state: context.state, font: .system(size: 32, weight: .light), width: 144)
                            .foregroundStyle(context.state.isPaused ? .white.opacity(0.55) : .white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 5)
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Self.accent)
            } compactTrailing: {
                clockView(state: context.state, font: .caption2.weight(.semibold), width: 52)
                    .foregroundStyle(context.state.isPaused ? .white.opacity(0.55) : .white)
                    .multilineTextAlignment(.trailing)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "timer")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Self.accent)
            }
            .widgetURL(Self.focusURL)
            .keylineTint(Self.accent)
        }
    }

    private func lockScreenView(context: ActivityViewContext<StudyTimerAttributes>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "timer")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Self.accent)
                .accessibilityHidden(true)

            heading(context.state)
                .layoutPriority(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            clockView(state: context.state, font: .system(size: 27, weight: .light), width: 120)
                .foregroundStyle(.white)

            pauseControl(context, size: 38)
        }
        .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func heading(_ state: StudyTimerAttributes.ContentState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(state.title ?? "学习计时")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let subject = state.subject, !subject.isEmpty {
                Text(subject)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
            }
            Text(state.confirmingSave == true ? "待保存" : state.isPaused ? "已暂停" : "计时中")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    @ViewBuilder
    private func pauseControl(_ context: ActivityViewContext<StudyTimerAttributes>, size: CGFloat) -> some View {
        if context.state.confirmingSave != true {
            Button(intent: ToggleStudyTimerPauseIntent(sessionID: context.attributes.sessionID,
                                                       targetPaused: !context.state.isPaused)) {
                Image(systemName: context.state.isPaused ? "play.fill" : "pause.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Self.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(context.state.isPaused ? "继续" : "暂停")
        }
    }

    private func clockView(state: StudyTimerAttributes.ContentState, font: Font, width: CGFloat) -> some View {
        Group {
            if state.isPaused {
                Text(state.pausedClockText)
            } else {
                Text(state.timerStartDate, style: .timer)
            }
        }
        .font(font)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: width)
        .fixedSize()
    }
}
