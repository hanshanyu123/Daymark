import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChengzhangImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendar
    @State private var input = ""
    @State private var picker = false
    @State private var confirm = false
    @State private var pending: ChengzhangImporter.Export?
    @State private var preview: ChengzhangImporter.Result?
    @State private var checking = false
    @State private var result: ChengzhangImporter.Result?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { picker = true } label: { Label("选择 JSON 文件", systemImage: "doc") }
                        .disabled(checking)
                    if checking { ProgressView("正在检查导入内容") }
                }
                Section("粘贴 JSON 文本") {
                    Button {
                        if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                            input = pasted
                        } else {
                            error = "剪贴板里没有文本。"
                        }
                    } label: {
                        Label("从剪贴板读取", systemImage: "clipboard")
                    }
                    .font(.footnote)
                    .disabled(checking)
                    TextEditor(text: $input)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 190)
                        .accessibilityLabel("JSON 文本")
                    Button("检查并导入") {
                        let text = input
                        prepare { Data(text.utf8) }
                    }
                    .disabled(input.isEmpty || checking)
                }
            }
            .navigationTitle("导入成长手账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .fileImporter(isPresented: $picker, allowedContentTypes: [.json]) { selection in
                do {
                    let url = try selection.get()
                    prepare {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url)
                    }
                } catch { self.error = error.localizedDescription }
            }
            .confirmationDialog("导入并替换示范数据？", isPresented: $confirm, titleVisibility: .visible) {
                Button("导入并替换示范数据", action: importData)
                Button("取消", role: .cancel) { pending = nil; preview = nil }
            } message: {
                if let preview {
                    Text("将更新 \(preview.weeks) 周，新增 \(preview.records) 条记录、\(preview.templates) 个模板任务。重复记录会跳过，个人数据会保留。")
                }
            }
            .alert("导入完成", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("好", role: .cancel) { dismiss() }
            } message: {
                if let result { Text("更新 \(result.weeks) 周，新增 \(result.records) 条记录、\(result.templates) 个模板任务。") }
            }
        }
        .ledgerError($error)
    }

    private func prepare(_ load: @escaping @Sendable () throws -> Data) {
        checking = true
        Task {
            defer { checking = false }
            do {
                let payload = try await Task.detached(priority: .userInitiated) {
                    try ChengzhangImporter.decode(load())
                }.value
                preview = try ChengzhangImporter.preview(payload, in: context.container)
                pending = payload
                confirm = true
            } catch { self.error = error.localizedDescription }
        }
    }

    private func importData() {
        guard let pending else { return }
        do {
            result = try ChengzhangImporter.apply(pending, in: context)
            do {
                try TemplateStore.materialize(weekKey: WeekCalculator().key(for: .now), in: context)
            } catch { self.error = error.localizedDescription }
            calendar.pushPending(in: context)
        } catch { self.error = error.localizedDescription }
        self.pending = nil
    }
}
