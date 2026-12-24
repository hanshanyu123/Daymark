import AppIntents
import Foundation
#if !STUDY_LEDGER_WIDGET
import SwiftData
#endif

struct ToggleStudyTimerPauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "暂停或继续计时"
    static var description = IntentDescription("从灵动岛或锁屏控制当前学习计时。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "计时 ID") var sessionID: String
    @Parameter(title: "暂停") var targetPaused: Bool

    init() {}
    init(sessionID: UUID, targetPaused: Bool) {
        self.sessionID = sessionID.uuidString
        self.targetPaused = targetPaused
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
#if STUDY_LEDGER_WIDGET
        // LiveActivityIntent is hosted by the app process.
        return .result(dialog: "请在Daymark中查看当前计时。")
#else
        guard let id = UUID(uuidString: sessionID) else { return .result(dialog: "本次计时已结束。") }
        let timer = TimerManager.shared
        let liveActivity = LiveActivityService.shared
        if timer.snapshot?.id == id, case .success(let container) = LedgerModelContainer.result,
           (try? container.mainContext.fetchCount(FetchDescriptor<StudySession>(predicate: #Predicate { $0.id == id }))) ?? 0 > 0 {
            timer.clear()
        }
        let result = await timer.handleExternalPause(targetPaused, sessionID: id,
                                                     awaitSync: { await liveActivity.waitForSync() },
                                                     endExpired: { await liveActivity.endExpired(sessionID: $0) })
        switch result {
        case .expired: return .result(dialog: "本次计时已结束。")
        case .confirmingSave: return .result(dialog: "请先在Daymark中保存或取消本次记录。")
        case .applied, .unchanged: return .result(dialog: targetPaused ? "已暂停" : "计时中")
        }
#endif
    }
}
