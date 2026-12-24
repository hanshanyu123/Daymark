import SwiftData
import SwiftUI

@main @MainActor
struct StudyLedgerApp: App {
    @State private var calendar = CalendarSyncService()
    @State private var timer = TimerManager.shared
    @State private var subjects = SubjectStore()
    @State private var preferences = FocusPreferences()
    @State private var database = LedgerModelContainer.result

    var body: some Scene {
        WindowGroup {
            Group {
                switch database {
                case .success(let container):
                    RootTabView()
                        .modelContainer(container)
                        .environment(calendar)
                        .environment(timer)
                        .environment(subjects)
                        .environment(preferences)
                case .failure(let error):
                    ContentUnavailableView {
                        Label("无法打开学习数据", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("原数据库仍保留，Daymark没有删除数据。\n错误代码：\(LedgerModelContainer.diagnostic(for: error))")
                    } actions: {
                        Button("重试打开") { database = LedgerModelContainer.retry() }
                            .buttonStyle(.borderedProminent)
                    }
                    .background(RoseInkTheme.surface.ignoresSafeArea())
                }
            }
            .tint(RoseInkTheme.accent)
            .monospacedDigit()
            .preferredColorScheme(.light)
            .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }
}
