import SwiftData
import SwiftUI

struct BackfillCheckInSheet: View {
    let item: ActionItem
    let dates: ClosedRange<Date>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var date: Date
    @State private var note = ""
    @State private var duplicate = false
    @State private var error: String?

    init(item: ActionItem, dates: ClosedRange<Date>) {
        self.item = item
        self.dates = dates
        _date = State(initialValue: dates.upperBound)
    }

    var body: some View {
        NavigationStack {
            Form {
                if dates.lowerBound == dates.upperBound {
                    LabeledContent("日期", value: LedgerFormat.day(date))
                } else {
                    DatePicker("日期", selection: $date, in: dates, displayedComponents: .date)
                }
                TextField("备注（选填）", text: $note, axis: .vertical).lineLimit(2...4)
            }
            .navigationTitle("补记打卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("补记", action: save) }
            }
            .alert("这一天已打卡", isPresented: $duplicate) {
                Button("好", role: .cancel) {}
            } message: {
                Text("同一任务每天计一次，可以改选其他日期。")
            }
        }
        .ledgerError($error)
    }

    private func save() {
        do {
            let now = Date.now
            let recorded = Calendar.current.isDate(date, inSameDayAs: now) ? now : date
            if try DailyCheckInStore.set(true, for: item, on: recorded, note: note, in: context) {
                dismiss()
            } else {
                duplicate = true
            }
        } catch { self.error = error.localizedDescription }
    }
}
