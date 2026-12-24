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
                    DatePicker("开始", selection: $start, in: ...latestTime)
                    DatePicker("结束", selection: $end, in: ...latestTime)
                    LabeledContent("训练时长", value: end > start ? LedgerFormat.workoutDuration(from: start, to: end) : LedgerFormat.duration(0))
                    TextField("备注（选填）", text: $note, axis: .vertical)
                    Toggle("同步到日历", isOn: $sync)
                    Button("放弃本次", role: .destructive) {
                        workout.discard(draft.id)
                        dismiss()
                    }
                }
            }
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
    }

    private func save() {
        do {
            try workout.save(draft, start: start, end: end, note: note, sync: sync, in: context)
            dismiss()
            if sync { calendar.pushPending(in: context) }
        } catch { self.error = error.localizedDescription }
    }
}
