import EventKit
import SwiftData
import SwiftUI
import UserNotifications

struct RootTabView: View {
    private struct FocusPresentation: Identifiable {
        let id = UUID()
        var action: ActionItem?
        var subject: String?
        var note = ""
    }

    @State private var focusPresentation: FocusPresentation?
    @State private var occupiedTitle: String?
    @State private var error: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(TimerManager.self) private var timer
    @Environment(FocusPreferences.self) private var preferences

    var body: some View {
        tabs
        .fullScreenCover(item: $focusPresentation) { presentation in
            FocusSessionView(standbyAction: presentation.action, standbySubject: presentation.subject,
                             standbyNote: presentation.note)
        }
        .alert("已有计时", isPresented: Binding(get: { occupiedTitle != nil },
                                             set: { if !$0 { occupiedTitle = nil } })) {
            Button("查看当前计时", action: showTimer)
            Button("取消", role: .cancel) {}
        } message: {
            Text("正在为『\(occupiedTitle ?? "")』计时，请先结束或放弃当前计时。")
        }
        .onChange(of: timer.snapshot?.id) { _, id in
            if id == nil { focusPresentation = nil }
        }
        .task {
            // Remove a notification scheduled by v1 before it can fire after an upgrade.
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["studyledger.pomodoro"])
            do {
                if let id = timer.snapshot?.id,
                   try context.fetchCount(FetchDescriptor<StudySession>(predicate: #Predicate { $0.id == id })) > 0 {
                    timer.clear()
                }
                activate()
                timer.syncActivity()
            } catch { self.error = error.localizedDescription }
        }
        .onChange(of: preferences.liveActivityEnabled) {
            timer.syncActivity()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                activate()
                timer.syncActivity()
            }
        }
        .onOpenURL { url in
            if url.scheme == "studyledger", url.host == "focus" {
                showTimer()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in activate() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            Task { @MainActor in calendar.refresh() }
        }
        .ledgerError($error)
    }

    @ViewBuilder private var tabs: some View {
        if #available(iOS 26.1, *) {
            TabView {
                Tab("计划", systemImage: "checklist") {
                    NavigationStack { PlanView(startFocus: startFocus) }
                }
                Tab("总览", systemImage: "chart.bar.xaxis") {
                    NavigationStack { GrowthView() }
                }
                Tab("设置", systemImage: "gearshape") {
                    NavigationStack { SettingsView() }
                }
            }
            .tabBarMinimizeBehavior(timer.snapshot == nil ? .never : .onScrollDown)
            .tabViewBottomAccessory(isEnabled: timer.snapshot != nil) {
                if let snapshot = timer.snapshot {
                    TimerBottomAccessoryView(snapshot: snapshot, open: showTimer, toggle: { timer.togglePause() })
                }
            }
        } else {
            TabView {
                withLegacyAccessory(NavigationStack { PlanView(startFocus: startFocus) })
                    .tabItem { Label("计划", systemImage: "checklist") }
                withLegacyAccessory(NavigationStack { GrowthView() })
                    .tabItem { Label("总览", systemImage: "chart.bar.xaxis") }
                withLegacyAccessory(NavigationStack { SettingsView() })
                    .tabItem { Label("设置", systemImage: "gearshape") }
            }
        }
    }

    private func withLegacyAccessory<Content: View>(_ content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 4) {
            if let snapshot = timer.snapshot {
                TimerAccessoryContent(snapshot: snapshot, inline: false, open: showTimer, toggle: { timer.togglePause() })
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(RoseInkTheme.separator, lineWidth: 0.5).allowsHitTesting(false) }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 4)
            }
        }
    }

    private func showTimer() {
        if focusPresentation == nil { focusPresentation = FocusPresentation() }
    }

    private func startFocus(_ action: ActionItem?, _ subject: String?, _ note: String) {
        switch timer.opening(for: action) {
        case .standby:
            focusPresentation = FocusPresentation(action: action, subject: subject, note: note)
        case .current:
            showTimer()
        case .occupied(let title):
            occupiedTitle = title
        }
    }

    private func activate() {
        do {
            try SampleDataSeeder.seedIfNeeded(in: context)
            try TemplateStore.materialize(weekKey: WeekCalculator().key(for: .now), in: context)
            try SampleDataSeeder.relinkUnlinkedSessionsIfNeeded(in: context)
            calendar.pushPending(in: context)
        } catch { self.error = error.localizedDescription }
    }
}
