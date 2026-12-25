import SwiftUI
import UIKit

struct WeeklyReportImageView: View {
    let period: String
    let seconds: Int
    let done: Int
    let total: Int
    let goals: [WeeklyGoal]
    let categories: [LedgerStatistics.Category]
    let outputs: [String]
    let highlights: String
    let blockers: String
    let nextWeekFocus: String

    var body: some View {
        VStack(alignment: .leading, spacing: 23) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Daymark · 周复盘").font(.largeTitle.bold())
                Text(period).font(.subheadline).foregroundStyle(RoseInkTheme.textSecondary)
            }
            Rectangle().fill(RoseInkTheme.separator).frame(height: 0.5)
            HStack(alignment: .top, spacing: 28) {
                metric("学习时长", LedgerFormat.hoursOrMinutes(seconds))
                metric("完成行动", "\(done)/\(total)")
                Spacer(minLength: 0)
            }
            if !goals.isEmpty {
                reportSection("本周目标达成") {
                    ForEach(goals) { WeeklyGoalRow(goal: $0) }
                }
                .padding(16)
                .background(RoseInkTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 16))
            }
            if !categories.isEmpty {
                reportSection("科目投入") {
                    ForEach(categories.prefix(12)) { category in
                        LabeledContent(category.name, value: LedgerFormat.hoursOrMinutes(category.seconds))
                    }
                }
            }
            if !outputs.isEmpty {
                reportSection("主要产出") {
                    ForEach(Array(outputs.enumerated()), id: \.offset) { Text($0.element).lineLimit(3) }
                }
            }
            ForEach(Array([("本周收获", highlights), ("阻碍与原因", blockers),
                           ("下周调整", nextWeekFocus)].enumerated()), id: \.offset) { entry in
                if !entry.element.1.ledgerTrimmed.isEmpty {
                    reportSection(entry.element.0) { Text(entry.element.1).lineLimit(10) }
                }
            }
        }
        .monospacedDigit()
        .foregroundStyle(RoseInkTheme.textPrimary)
        .padding(30)
        .frame(width: 460, alignment: .leading)
        .background(RoseInkTheme.surface)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(RoseInkTheme.textSecondary)
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(RoseInkTheme.accent)
        }
    }

    private func reportSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            content().font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReportImage: Identifiable {
    let id = UUID()
    let image: UIImage
    let url: URL
}

@MainActor
private final class PhotoSaver: NSObject {
    var completion: ((Error?) -> Void)?

    func save(_ image: UIImage, completion: @escaping (Error?) -> Void) {
        self.completion = completion
        UIImageWriteToSavedPhotosAlbum(image, self, #selector(didSave(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func didSave(_ image: UIImage, didFinishSavingWithError error: NSError?,
                               contextInfo: UnsafeMutableRawPointer?) {
        completion?(error)
        completion = nil
    }
}

struct WeeklyReportPreview: View {
    let report: ReportImage
    @Environment(\.dismiss) private var dismiss
    @State private var photoSaver = PhotoSaver()
    @State private var saving = false
    @State private var saved = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                Image(uiImage: report.image).resizable().scaledToFit().padding()
                    .accessibilityLabel("周报图预览")
            }
            .background(RoseInkTheme.surface)
            .navigationTitle("周报预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        saving = true
                        photoSaver.save(report.image) { result in
                            saving = false
                            if let result { error = result.localizedDescription } else { saved = true }
                        }
                    } label: { Image(systemName: "square.and.arrow.down") }
                        .accessibilityLabel("保存到照片")
                        .disabled(saving)
                    ShareLink(item: report.url, preview: SharePreview("Daymark周报", image: Image(uiImage: report.image)))
                }
            }
            .alert("已保存到照片", isPresented: $saved) { Button("好", role: .cancel) {} }
        }
        .ledgerError($error)
    }
}
