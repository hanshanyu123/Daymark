import SwiftData
import SwiftUI

struct WorkoutRecordSheet: View {
    let draft: WorkoutStore.Draft
    let workout: WorkoutStore
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarSyncService.self) private var calendar
    @State private var latestTime: Date
    @State private var start: Date
    @State private var end: Date
    @State private var note = ""
    @State private var sync: Bool
    @State private var expanded = false
    @State private var detent: PresentationDetent = .height(420)
    @State private var error: String?

    init(draft: WorkoutStore.Draft, workout: WorkoutStore, sync: Bool) {
        self.draft = draft
        self.workout = workout
        let now = Date.now
        _latestTime = State(initialValue: now)
        _start = State(initialValue: draft.start)
        _end = State(initialValue: now)
        _sync = State(initialValue: sync)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        expanded.toggle()
                        detent = expanded ? .large : .height(420)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(LedgerFormat.range(start, end))
                                    .font(.headline)
                                    .foregroundStyle(RoseInkTheme.textPrimary)
                                Spacer()
                                Text(end > start ? LedgerFormat.workoutDuration(from: start, to: end) : "0 分钟")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(RoseInkTheme.accent)
                            }
                            Label(expanded ? "收起时间" : "调整时间", systemImage: expanded ? "chevron.up" : "chevron.down")
                                .font(.footnote)
                                .foregroundStyle(RoseInkTheme.textSecondary)
                        }
                        .monospacedDigit()
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "收起时间" : "调整时间")
                    .accessibilityValue(LedgerFormat.range(start, end))
                    if expanded {
                        DatePicker("开始", selection: $start, in: ...latestTime)
                        DatePicker("结束", selection: $end, in: ...latestTime)
                    }
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)
                Section {
                    TextField("备注（选填）", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                    Toggle("同步到日历", isOn: $sync)
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)
                Section {
                    Button("放弃本次", role: .destructive) {
                        workout.discard(draft.id)
                        dismiss()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(RoseInkTheme.accent)
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(RoseInkTheme.surface)
            .navigationTitle("记录\(draft.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存记录", action: save).disabled(end <= start)
                }
            }
            .ledgerError($error)
        }
        .presentationDetents([.height(420), .large], selection: $detent)
    }

    private func save() {
        do {
            try workout.save(draft, start: start, end: end, note: note, sync: sync, in: context)
            dismiss()
            if sync { calendar.pushPending(in: context) }
        } catch { self.error = error.localizedDescription }
    }
}
