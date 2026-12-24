<div align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="Daymark App Icon" />
  <h1>Daymark</h1>
  <p><strong>专注计时、手动补录与训练记录，直接写入 Apple 日历的纯原生 iOS 工具。</strong></p>
  <p><em>A calm, zero-dependency iOS stopwatch &amp; study ledger that writes every focus session, backfill, and workout straight to Apple Calendar.</em></p>

  <p>
    <img src="https://img.shields.io/badge/Platform-iOS%2017%2B-FF2D55?style=flat-square&logo=apple&logoColor=white" alt="iOS 17+" />
    <img src="https://img.shields.io/badge/SwiftUI-%26%20SwiftData-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI & SwiftData" />
    <img src="https://img.shields.io/badge/Apple%20Calendar-EventKit-1C1C1E?style=flat-square&logo=apple&logoColor=white" alt="Apple Calendar Sync" />
    <img src="https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
  </p>

  <p>
    <a href="#界面预览">界面预览</a> ·
    <a href="#为什么做-daymark">对比常见计时 App</a> ·
    <a href="#核心特性">核心特性</a> ·
    <a href="#项目结构">项目结构</a> ·
    <a href="#快速运行">快速运行</a>
  </p>
</div>

---

## 界面预览

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/plan.png" width="190" alt="今日计划与原地训练开关" /><br />
      <sub><b>今日计划</b><br />日目标进度与训练原地起止</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/focus.png" width="190" alt="纯正计时专注页" /><br />
      <sub><b>纯正计时</b><br />5:5 操作栏与中途切科拆分</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/calendar-sync.png" width="190" alt="一键同步到 Apple 日历" /><br />
      <sub><b>直写 Apple 日历</b><br />记录、补录与训练一键同步</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/lock-screen.png" width="190" alt="通透液态玻璃锁屏实时活动" /><br />
      <sub><b>锁屏与灵动岛</b><br />通透玻璃与锁屏直控暂停</sub>
    </td>
  </tr>
</table>

---

## 为什么做 Daymark

市面上大多数番茄钟和打卡 App 要么把记录锁在封闭的 App 里，要么强绑定 25 分钟倒计时打断深度思考，或者把日历同步藏在 Pro 订阅后面。**Daymark 把 Apple 系统日历当作你的长期时间账本**——每一段学习、补录或健身结束后，直接变成全设备可见的真实时间块。

| 对比维度 | Forest | Structured | Session | Toggl Track | **Daymark** |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **专注计时模式** | 番茄倒计时 | 计划时间轴 + 番茄 | 番茄倒计时 | 工时计时 + 番茄 | **纯正计时（不打断心流）** |
| **计时完直写 Apple 日历** | ❌ | ❌（仅单向导入） | ✅（Pro 订阅） | 需付费 iCal 订阅 | **✅ 原生 EventKit 免费直写** |
| **手动补录 & 训练写日历** | ❌ | ❌ | 部分支持 | 需付费配置 | **✅ 一键写入并联动编辑/删除** |
| **暂停自动拆段写入日历** | ❌ | ❌ | ❌ | ❌ | **✅ 超阈值自动拆真实时间块** |
| **价格与隐私** | 买断 + 内购 | 订阅制 | 订阅制 | 订阅制 | **开源免费 · 零依赖 · 本地优先** |

---

## 核心特性

### 1. 计时、补录、训练直写 Apple 日历（核心卖点）
- **记完即上日历**：专注计时结束、中途切换学科拆分、手动补录历史时段，以及原地记录健身后，均可通过 EventKit 直接写入 Apple 系统日历，借助 iCloud 自动同步到 iPhone、iPad 与 Mac。
- **暂停智能拆段**：学习中途去吃饭或休息、暂停超过设定阈值时，写入 Apple 日历会自动拆成多段真实时间块（不把休息时间糊成一整块），同时在 Daymark 内仍保持一条干净的净学习记录。
- **分日历与联动维护**：可分别为「计划」「学习记录」「健身」指定独立的系统日历；后续在 App 内修改时段、备注或删除记录时，自动联动更新或清理对应日历事件，也支持导出本周 `.ics`。

### 2. 安静、克制的纯正计时体验
- **反番茄钟，零打扰**：打开计时器先进入待机态由你手动开始；图书馆自习全程无整点响铃、无弹窗打扰；底部 50% : 50% 对半双按钮（左「暂停 / 继续」，右「结束」），高频暂停更顺手。
- **中途切学科自动拆记录**：净计时不足 1 分钟切换学科直接修正；满 1 分钟切换学科时可一键「保存上一段并切换」，自动保存前段并同步日历，再无缝开启下一门课。
- **通透锁屏与灵动岛**：锁屏实时活动采用通透液态玻璃与大号等宽时间，灵动岛采用柔和浅樱花粉图标与纯白时间；进程内直接响应锁屏暂停与继续，**无需付费 App Groups 权限**。

### 3. 贴合真实日常的计划、健身与复盘
- **今日与本周计划**：支持每日学习目标、每周习惯模板与单日待办；各行动独立维护学科/子分类且互不串台；纯周计次目标（如每周健身 3 次）在休息日不拉低今日完成率。
- **原地训练计时**：计次行动在首页同时支持「开始 / 结束」轻开关与 `+1 / ✓` 快捷打卡；训练时长独立记录并可同步日历，不混入学习总时长。
- **可视化总览与周复盘**：提供 7/28 天每日柱状图、52 周 GitHub 风格热力图、分类占比、连续打卡天数与周复盘长图导出；全 App 时长统一以「小时 + 分钟」展示，零小数。
- **完整备份与数据救援**：支持导出 JSON v4 完整备份（含自定义学科与偏好）并安全按 UUID 合并恢复；SwiftData 打开失败时提供独立诊断与重试救援页，绝不静默删库。

---

## 项目结构

```text
Daymark/
├── Sources/
│   ├── App/           # 应用入口、Tab 容器与初始示范数据加载
│   ├── Models/        # SwiftData 数据模型（ActionItem / StudySession / WeeklyTemplate 等）
│   ├── Services/      # EventKit 日历同步、分段拆分、计时管理、备份恢复、统计计算
│   ├── Shared/        # 主 App 与 Widget 共享的 Live Activity 状态与 App Intents
│   ├── Views/         # 计划（Plan）、专注（Focus）、总览与周报（Growth）、设置（Settings）
│   ├── Components/    # 热力图、达成微反馈与通用原生组件
│   └── Theme/         # 暖白画布 + 苹果系统粉 (#FF2D55) 浅色设计系统
├── Widgets/           # 锁屏实时活动与灵动岛扩展（StudyLedgerWidgets）
├── Resources/         # App Icon、Info.plist 与虚构示例数据（InitialHistory.json）
├── Tests/             # 77 项单元测试（覆盖日历同步、切科拆分、备份恢复与迁移）
└── project.yml        # XcodeGen 工程描述文件（零第三方依赖）
```

---

## 快速运行

### 环境要求
- **Xcode 26.1+**（使用 iOS 26.1+ 原生 Dock 计时栏 API，并已兼容低版本回退）
- **最低运行系统**：iOS 17.0+
- **真机签名**：普通免费个人 Apple ID（Personal Team）即可，**无需付费 \$99 开发者账号**

### 使用 Xcode 运行
1. 克隆仓库并打开工程：
   ```bash
   git clone https://github.com/hanshanyu123/Daymark.git
   cd Daymark
   open StudyLedger.xcodeproj
   ```
2. 如需装到真机，在 **Signing & Capabilities** 中为 `StudyLedger` 和 `StudyLedgerWidgets` 分别选择你自己的 Apple ID Team，并将 Bundle Identifier 改为你自己的唯一标识。
3. 选择 `StudyLedger` scheme，按 `⌘R` 运行（`⌘U` 运行全部 77 项单元测试）。如修改了 `project.yml` 或增删文件，可运行 `xcodegen generate` 重新生成工程。

### 命令行构建与测试
```bash
# 无签名真机目标 Clean Build（主 App + 灵动岛扩展）
xcodebuild -project StudyLedger.xcodeproj -scheme StudyLedger \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO clean build

# 查看可用模拟器并运行全量单元测试
xcrun simctl list devices available
xcodebuild -project StudyLedger.xcodeproj -scheme StudyLedger \
  -destination 'platform=iOS Simulator,id=<模拟器 UUID>' CODE_SIGNING_ALLOWED=NO test
```

---

## 开源协议

基于 [MIT License](LICENSE) 开源，欢迎 Fork、提 Issue 或根据自己的学习节奏二次定制。
