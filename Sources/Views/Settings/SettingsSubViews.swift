import AppIntents
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ArchivedActionsView: View {
    var weekKey: String = WeekCalculator().key(for: .now)
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\ActionItem.sortOrder), SortDescriptor(\ActionItem.createdAt)]) private var actions: [ActionItem]
    @Query private var sessions: [StudySession]
    @State private var error: String?

    var body: some View {
        let archivedInWeek = actions.filter { $0.isArchived && $0.weekKey == weekKey }
        let facts = LedgerStore.facts(for: sessions, actions: actions)

        List {
            Section {
                if archivedInWeek.isEmpty {
                    Text("本周没有已移出的行动")
                        .font(.subheadline)
                        .foregroundStyle(RoseInkTheme.textSecondary)
                        .listRowBackground(RoseInkTheme.surfaceRaised)
                } else {
                    ForEach(archivedInWeek) { item in
                        let progress = item.progress(with: facts)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(RoseInkTheme.textPrimary)
                                Text("本周进度 \(LedgerFormat.progress(progress, kind: item.trackingKind))")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(RoseInkTheme.textSecondary)
                            }
                            Spacer()
                            Button {
                                restore(item)
                            } label: {
                                Text("恢复")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(RoseInkTheme.accent)
                                    .padding(.horizontal, 14)
                                    .frame(height: 32)
                                    .background(RoseInkTheme.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("恢复\(item.title)")
                        }
                        .listRowBackground(RoseInkTheme.surfaceRaised)
                    }
                }
            } header: {
                Text("本周已移出")
            } footer: {
                Text("恢复后将重新显示在「今天」与「本周」行动列表中，已有时长和打卡记录完整保留。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RoseInkTheme.surface)
        .navigationTitle("已移出的行动与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .ledgerError($error)
    }

    private func restore(_ item: ActionItem) {
        item.isArchived = false
        do { try LedgerStore.save(context) }
        catch { self.error = error.localizedDescription }
    }
}

struct DataBackupSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(FocusPreferences.self) private var focusPreferences
    @Query private var goals: [Goal]
    @Query private var actions: [ActionItem]
    @Query private var sessions: [StudySession]
    @Query private var reviews: [WeeklyReview]
    @Query private var templates: [WeeklyTemplate]
    @Query private var deletions: [PendingCalendarDeletion]
    @State private var showImport = false
    @State private var showRestorePicker = false
    @State private var backupToRestore: LedgerBackup?
    @State private var restoreComplete = false
    @State private var restoreError: String?
    @State private var confirmClear = false
    @State private var export: Export?
    @State private var error: String?

    private struct Export: Identifiable {
        var id: URL { url }
        let url: URL
        let title: String
    }

    private var hasSamples: Bool {
        templates.contains(where: \.isSample) || goals.contains(where: \.isSample) ||
        actions.contains(where: \.isSample) || sessions.contains(where: \.isSample)
    }

    var body: some View {
        List {
            Section("备份与导出") {
                Button("导出 JSON 备份", action: exportBackup)
                Button("从Daymark备份恢复") { showRestorePicker = true }
                Button("导入成长手账 JSON") { showImport = true }
                Button("导出本周 .ics 文件", action: exportCalendar)
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)

            if hasSamples {
                Section("示范数据") {
                    Button("清空示范数据，重新开始", role: .destructive) { confirmClear = true }
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RoseInkTheme.surface)
        .navigationTitle("备份与导入")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showRestorePicker, allowedContentTypes: [.json], onCompletion: readBackup)
        .sheet(item: $backupToRestore) { backup in
            NavigationStack {
                List {
                    LabeledContent("行动", value: "\(backup.actions.count)")
                    LabeledContent("记录", value: "\(backup.sessions.count)")
                    LabeledContent("复盘", value: "\(backup.reviews.count)")
                    LabeledContent("学科与子分类", value: "\(backup.subjects?.count ?? 0)")
                    Section {
                        Text("同标识记录保留本机内容。v4 备份会合并学科并应用专注和自动同步偏好。恢复期间暂不写入日历，目标日历请在本机设置中确认。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("恢复预览")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { backupToRestore = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button("确认恢复") { restore(backup) } }
                }
                .ledgerError($restoreError)
            }
            .presentationDetents([.medium, .large])
        }
        .alert("恢复完成", isPresented: $restoreComplete) {
            Button("好", role: .cancel) {}
        }
        .sheet(isPresented: $showImport) { ChengzhangImportSheet() }
        .confirmationDialog("清空示范数据？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空示范数据", role: .destructive, action: clearSamples)
        } message: {
            Text("将删除预置的模板、目标、行动和记录，以及它们已同步的日历事件。")
        }
        .sheet(item: $export) { file in
            NavigationStack {
                List { ShareLink(item: file.url) { Label(file.title, systemImage: "square.and.arrow.up") } }
                    .listStyle(.insetGrouped)
                    .navigationTitle("分享文件")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { export = nil } }
                    }
            }
            .presentationDetents([.medium])
        }
        .ledgerError($error)
    }

    private func readBackup(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            backupToRestore = try DataBackupService.read(Data(contentsOf: url))
        } catch {
            self.error = error is DecodingError ? "此文件无法解析为Daymark备份。" : error.localizedDescription
        }
    }

    private func restore(_ backup: LedgerBackup) {
        do {
            try DataBackupService.restore(backup, in: context)
            if backup.schemaVersion == 4 {
                subjectStore.load()
                focusPreferences.reload()
                let calendarPreferences = BackupCalendarPreferences(defaults: .standard)
                calendar.autoPlan = calendarPreferences.autoPlan
                calendar.autoRecords = calendarPreferences.autoRecords
            }
            backupToRestore = nil
            restoreComplete = true
        } catch { restoreError = error.localizedDescription }
    }

    private func exportCalendar() {
        let weeks = WeekCalculator()
        let week = weeks.interval(for: .now)
        let key = weeks.key(for: .now)
        let events = actions.compactMap(\.calendarExport).filter { $0.start < week.end && $0.end > week.start }
            + sessions.filter { $0.weekKey == key }.flatMap(\.calendarExports)
        do {
            let url = try ExportFile.write(Data(ICSExporter.render(events).utf8), named: "Daymark-\(key).ics")
            export = Export(url: url, title: "分享日历文件")
        } catch { self.error = error.localizedDescription }
    }

    private func exportBackup() {
        do {
            let url = try DataBackupService.write(goals: goals, actions: actions, sessions: sessions,
                                                  reviews: reviews, deletions: deletions, templates: templates)
            export = Export(url: url, title: "分享 JSON 备份")
        } catch { self.error = error.localizedDescription }
    }

    private func clearSamples() {
        do {
            try TemplateStore.deleteSamples(in: context)
            try LedgerStore.save(context)
            Task { calendar.pushPending(in: context) }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}
