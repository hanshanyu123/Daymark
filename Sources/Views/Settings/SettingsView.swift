import EventKit
import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(FocusPreferences.self) private var preferences
    @Query(sort: \WeeklyTemplate.sortOrder) private var templates: [WeeklyTemplate]
    @Query private var actions: [ActionItem]
    @Query private var sessions: [StudySession]
    @State private var requestInFlight = false
    @State private var error: String?

    var body: some View {
        @Bindable var sync = calendar
        @Bindable var prefs = preferences
        Form {
            Section("专注与灵动岛") {
                Toggle("灵动岛与锁屏实时计时", isOn: $prefs.liveActivityEnabled)
                Picker("暂停拆分日历", selection: $prefs.calendarSplitThresholdMinutes) {
                    Text("5 分钟").tag(5)
                    Text("10 分钟").tag(10)
                    Text("15 分钟").tag(15)
                    Text("不拆分").tag(0)
                }
                Picker("自由计时默认归属", selection: $prefs.defaultFreeTimerTarget) {
                    Text("自动（优先「学习」）").tag("")
                    ForEach(durationHabitTitles, id: \.self) { title in
                        Text(title).tag(title)
                    }
                    Text("不自动归属").tag(FocusPreferences.noAutoAttributionToken)
                }
                Toggle("达成目标反馈", isOn: $prefs.goalCompletionFeedback)
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)

            Section {
                LabeledContent("日历访问", value: calendarAccessLabel)
                if !calendar.hasAccess {
                    if calendar.authorization == .notDetermined || calendar.authorization == .writeOnly {
                        Button("授予完整日历访问权限", action: requestCalendarAccess).disabled(requestInFlight)
                    } else if calendar.authorization == .denied {
                        Button("打开系统设置", action: openSettings)
                    }
                }
                Toggle("新建或修改排期时推送", isOn: $sync.autoPlan)
                Toggle("结束计时时默认推送记录", isOn: $sync.autoRecords)
                if calendar.hasAccess {
                    calendarPicker("计划日程", emptyLabel: "系统默认日历", selection: $sync.planCalendarId)
                    calendarPicker("学习记录", emptyLabel: "系统默认日历", selection: $sync.recordsCalendarId)
                    calendarPicker("健身记录", emptyLabel: "跟随学习记录", selection: $sync.fitnessCalendarId)
                    if calendar.planCalendarId.isEmpty {
                        Button("创建「\(CalendarDestination.plan.calendarName)」") {
                            createCalendar(.plan)
                        }
                    }
                    if calendar.recordsCalendarId.isEmpty {
                        Button("创建「\(CalendarDestination.records.calendarName)」") {
                            createCalendar(.records)
                        }
                    }
                }
                if failedCount > 0 {
                    Button("重试同步（\(failedCount) 项失败）") {
                        calendar.pushPending(in: context, includeFailed: true)
                    }
                    .disabled(!calendar.hasAccess)
                }
            } header: {
                Text("iOS 日历同步")
            } footer: {
                Text("写入 iCloud 日历时，由系统同步到同一 Apple 账户的设备。")
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)

            Section {
                NavigationLink("已移出的行动与恢复") {
                    ArchivedActionsView()
                }
                NavigationLink("备份与导入") {
                    DataBackupSettingsView()
                }
            } header: {
                Text("数据与恢复")
            } footer: {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Daymark v\(version)")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 12)
                }
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)
        }
        .scrollContentBackground(.hidden)
        .background(RoseInkTheme.surface.ignoresSafeArea())
        .toolbarBackground(RoseInkTheme.surface, for: .navigationBar, .tabBar)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .task { calendar.refresh() }
        .ledgerError($error)
    }

    private var durationHabitTitles: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for template in templates where !template.isSample && template.trackingKind == .duration {
            let cleaned = template.title.ledgerTrimmed
            if !cleaned.isEmpty && seen.insert(cleaned).inserted {
                result.append(cleaned)
            }
        }
        let saved = preferences.defaultFreeTimerTarget.ledgerTrimmed
        if !saved.isEmpty, saved != FocusPreferences.noAutoAttributionToken, !seen.contains(saved) {
            result.append(saved)
        }
        return result
    }

    private var failedCount: Int {
        actions.filter { $0.calendarSyncStatusRaw == "failed" }.count +
        sessions.filter { $0.calendarSyncStatusRaw == "failed" }.count
    }

    private var calendarAccessLabel: String {
        if calendar.hasAccess { return "完整访问" }
        switch calendar.authorization {
        case .notDetermined: return "尚未申请"
        case .restricted: return "受系统限制"
        case .denied: return "未允许"
        case .writeOnly: return "仅添加"
        default: return "未知"
        }
    }

    private func calendarPicker(_ title: String, emptyLabel: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text(emptyLabel).tag("")
            if !selection.wrappedValue.isEmpty &&
                !calendar.calendars.contains(where: { $0.calendarIdentifier == selection.wrappedValue }) {
                Text("原日历不可用").tag(selection.wrappedValue)
            }
            ForEach(calendar.calendars, id: \.calendarIdentifier) { entry in
                Label {
                    Text("\(entry.title) · \(entry.source.title)")
                } icon: {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(entry.cgColor.map { Color(cgColor: $0) } ?? .accentColor)
                }
                .tag(entry.calendarIdentifier)
            }
        }
        .pickerStyle(.navigationLink)
    }

    private func createCalendar(_ destination: CalendarDestination) {
        do { try calendar.createCalendar(for: destination) }
        catch { self.error = error.localizedDescription }
    }

    private func requestCalendarAccess() {
        requestInFlight = true
        Task {
            defer { requestInFlight = false }
            do {
                try await calendar.requestAccess()
                calendar.pushPending(in: context, includeFailed: true)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
