# Daymark

一款纯原生 iOS 个人学习与日常记录 App（iOS 17+，零第三方依赖），使用 SwiftUI、SwiftData、Swift Charts、EventKit、ActivityKit 与 App Intents 构建。

设计面向安静、克制的日常使用场景（例如图书馆长时自习与规律健身）：纯浅色暖白与苹果系统粉视觉、纯正计时无打扰、全 App 时长按「小时 + 分钟」展示、支持将计划与记录同步至 iOS 系统日历与锁屏/灵动岛实时活动。

## 主要功能

- **今日与本周计划**：支持每日学习目标、每周习惯模板与单日待办；各行动独立维护学科/子分类且互不串台；支持长按拖动排序与已移出行动恢复；纯周计次目标（如每周健身 3 次）在休息日不拉低今日完成率。
- **纯正计时专注**：打开计时器先进入待机态，手动开始，图书馆静默无整点弹窗打扰；底部 50% : 50% 对半双按钮（左「暂停 / 继续」，右「结束」）；净计时满 1 分钟切换学科可自动保存上一段并无缝继续新学科；支持底部 Dock 胶囊与全屏丝绸动效。
- **锁屏实时活动与灵动岛**：锁屏采用通透液态玻璃排版，灵动岛采用浅樱花粉图标与纯白等宽时间，支持在锁屏与灵动岛直接暂停或继续计时（无需 App Groups 付费权限）。
- **原地训练计时与打卡**：计次行动在首页行内同时支持「开始 / 结束」轻开关与 `+1 / ✓` 快捷打卡；结束时弹出轻确认卡可微调起止时间、填写备注并选择是否同步系统日历；训练时长单独记录，不计入学习总时长。
- **数据总览与周复盘**：提供 7/28 天每日柱状图、52 周 GitHub 风格热力图、分类占比、连续打卡天数与历史记录列表（支持删除二次确认）；周复盘支持行动顺延与导出 PNG 长图。
- **系统日历与完整备份恢复**：支持分别指定计划、学习记录与健身记录写入的系统日历（由 iCloud 自动同步），暂停超过设定阈值自动拆分为多段日历事件；支持导出 JSON v4 完整备份（含自定义学科与偏好）并安全按 UUID 合并恢复，以及导出本周 `.ics`。
- **数据安全兜底**：SwiftData 打开失败时展示独立诊断与重试救援页，绝不静默删库重建。

## 技术栈

- **UI & 图表**：SwiftUI、Swift Charts
- **持久化**：SwiftData（支持轻量迁移）
- **系统集成**：EventKit、ActivityKit / WidgetKit、App Intents
- **工程生成**：XcodeGen（[project.yml](project.yml)），零第三方依赖，支持免费个人 Apple ID 签名

## 运行与构建

### 1. 使用 Xcode 运行
1. 开发环境建议使用 Xcode 26.1 或更新版本（最低运行系统为 iOS 17.0）；打开 `StudyLedger.xcodeproj`，选择 `StudyLedger` scheme。
2. 如需在真机运行，请在 Xcode 的 **Signing & Capabilities** 中为 `StudyLedger` 和 `StudyLedgerWidgets` 分别选择你自己的 Apple ID Team，并将 Bundle Identifier 改为你自己的唯一标识（免费个人账号即可，无需 App Groups 或付费开发者权限）。
3. 首次启动会加载 [Resources/InitialHistory.json](Resources/InitialHistory.json) 中的虚构示例模板与示范记录，方便快速预览图表与热力图。
4. 如修改了 `project.yml` 或增删源码文件，可在项目根目录运行 `xcodegen generate` 重新生成工程。

### 2. 命令行构建与测试

```bash
# 无签名真机目标构建（含主 App 与灵动岛扩展）
xcodebuild -project StudyLedger.xcodeproj -scheme StudyLedger \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO clean build

# 查看可用模拟器并运行全量单元测试
xcrun simctl list devices available
xcodebuild -project StudyLedger.xcodeproj -scheme StudyLedger \
  -destination 'platform=iOS Simulator,id=<模拟器 UUID>' CODE_SIGNING_ALLOWED=NO test
```

## 开源协议

基于 [MIT License](LICENSE) 开源。
