# native/ — 原生 iOS 重写（第一阶段骨架）

这是「酒吧对决」iOS 移植的**原生重写第一阶段**：SwiftUI 界面 + 纯 Swift 游戏引擎，
目标是**可真实游玩的核心闭环**，而非完整美术还原。它与仓库根的 Capacitor web 原型
（`src/`）并存，互不影响；`.github/workflows/build-ios.yml` 仍然构建 web 原型，
本目录由 `.github/workflows/build-native-ios.yml` 单独构建。

## 当前边界（什么是完成的、什么还不是）

已实现：

- 纯 Swift `GameCore` 引擎，从 app bundle 内的 `gameRules.json` 解码真实解析数据集
  （12 种酒 / 5 关 / 18 种玩家技能 / 54 种灵魂，源自 UE5.8 Cooked DataAsset 解析）
- 与 `src/game.ts` 1:1 对齐的核心规则：
  - deck pattern 加权抽牌、transformRules、Fisher-Yates shuffle
  - 掷硬币先后手（奇数玩家先手）、女神先手锁定酒杯、不可选被锁杯
  - 选杯/确认/揭晓/连回合、醉意累计、耐受护盾吸收、女神 fam skill 30% 触发（额外 +1 醉意）
  - 胜负/平手判定与结局解锁语义（T_ENDING_000/010/020/100）
  - 灵魂商店：加权抽 3 个 offer、购买灵魂、解锁新酒或酒量上限 +1、进入下一关/下一轮
  - 技能：查杯、酒精翻倍、上限 +2、护盾、硬币醒酒、默认醒酒+揭示
- `SaveStore`：UserDefaults 本机存档/读档 + 跨局结局记录
- SwiftUI 最小可玩 UI：开始界面、掷硬币提示、酒杯列表、技能手牌、选择/确认/揭晓/
  下一回合、醉意条、灵魂商店、胜负/通关界面 —— 全部原生控件，无 webview
- XCTest 单元测试覆盖 `src/game.test.ts` 全部关键场景，并额外覆盖平手、护盾吸收、
  灵魂购买双路径、抽牌构成、存档 round-trip、选择切换、确认守卫、附牌手牌上限

刻意未实现 / 近似项：

- 美术均为 emoji/渐变色占位；不含任何原作纹理、音频（`activeBgm` 只是状态字段）
- 技能效果沿用 TS 原型的简化语义：按 effect 类名子串匹配（`CheckGlassAlcohol` 等），
  未还原原作技能的完整效果链（例如 `DA_SkillItemV2_0002` 真实效果是 ReduceAlcoholRandom +
  SelectGlassTwice，原型里按占位逻辑当「翻倍」用 —— 此处忠实保持与 TS 一致的近似，
  而不是与原作一致的真实行为）
- 女神 AI 只是「随机选一杯」，与 TS 原型相同
- 灵魂系统只实现了原型语义（解锁酒 / 上限+1），未实现原作灵魂的复杂词条效果
- 单手牌上限 4、酒鬼卡 TP、table level 等字段已解码但尚未参与玩法

## 本机/CI 构建

前置要求：macOS + Xcode 16+ + XcodeGen（`brew install xcodegen`）。
**Windows 本机无法编译 Swift**，这是本仓库开发机的已知限制 —— 本地只能做代码结构与
数据校验，真正的编译与测试验证走 CI（见下）。

```sh
cd native
# 同步最新的规则数据（web 原型重新生成 gameRules.json 后必须执行）
cp ../src/generated/gameRules.json Resources/gameRules.json

brew install xcodegen   # 一次性
xcodegen generate       # 生成 PukeyGoddessNative.xcodeproj
xcodebuild -project PukeyGoddessNative.xcodeproj -scheme PukeyGoddessNative \
  -destination 'platform=iOS Simulator,name=iPhone 16' build

# 单元测试
xcodebuild test -project PukeyGoddessNative.xcodeproj -scheme PukeyGoddessNative \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

CI：推送 `native/**` 或在 Actions 页面手动触发 `Build native iOS app`。
流水线在 macos-15 上：同步 `src/generated/gameRules.json` → xcodegen 生成工程 →
unsigned Release 构建 → 模拟器跑单元测试（best effort，`continue-on-error`）→
打包 unsigned IPA artifact。**unsigned IPA 不能直接装机**，需要自行签名。

## 数据同步策略

`native/Resources/gameRules.json` 是仓库中维护的一份拷贝，与
`src/generated/gameRules.json` 保持同步：

- **CI 每次构建都会先复制** `src/generated/gameRules.json` 覆盖它，因此 CI 产物永远使用最新数据；
- 本地 macOS 开发时同样先执行上面的 `cp` 命令；
- 修改源数据的正确路径是重新运行 web 侧的解析生成脚本，再同步拷贝，**不要手改两份**。

## 工程结构

```
native/
  project.yml                  XcodeGen 工程定义（app + 单元测试两个 target）
  Info.plist                   app 的 Info.plist（手写，避免与资源拷贝冲突）
  Resources/gameRules.json     规则数据（同步拷贝，见上）
  Sources/GameCore/            纯 Swift 引擎，无 UI 依赖
    GameData.swift             数据模型 + bundle 解码（对应 src/gameData.ts）
    GameEngine.swift           回合状态机（对应 src/game.ts）
    SaveStore.swift            UserDefaults 存档
  Sources/PukeyGoddessApp/     SwiftUI 层
    PukeyGoddessApp.swift      @main 入口
    GameViewModel.swift        ObservableObject 桥接
    RootView.swift             全部界面
  Tests/GameCoreTests/         XCTest（对应 src/game.test.ts 场景 + 扩展）
```

注意：XcodeGen 把 `Sources/GameCore` 直接编进 app 和 test 两个 target（不产生独立
framework），这是为了 unsigned 构建尽量简单 —— 因此引擎类型虽然在逻辑上属于
“GameCore”，实际与 app 同模块，源码里不需要也不应该 `import GameCore`。

## 随机数与 parity 说明

TS 引擎通过 `random` 回调注入随机性，测试传 `() => 0` / `() => 0.9`。
Swift 版同样注入 `() -> Double` 闭包，单元测试用 `{ 0 }` / `{ 0.9 }` 达到完全相同的
确定性路径（加权抽牌、transform、洗牌顺序都与 TS 用同一序列时逐点一致）。
运行时使用 `Double.random(in: 0..<1)`。`Double.ulpOfOne` 对应 TS 的
`Number.EPSILON`，保证 `clampRoll` 边界语义一致。

当前尚未在真机上运行验证过 —— 所有验证路径为 CI 构建 + 模拟器测试。

## 截图验证管线（CI）

`build-native-ios.yml` 里除主构建外还有一个 **`screenshots` job**（macos-15，
`continue-on-error: true`，失败不阻塞主构建）：

1. 用 `xcrun simctl list` 探测 iPhone 16 / iPad Pro 11-inch (M4) 模拟器，不存在则用
   最新可用 iOS runtime 现场创建；预热 boot 一次再关机。
2. `xcodebuild test -only-testing:ScreenshotTests -resultBundlePath …xcresult`
   跑 XCUITest：真实启动 v2 app（带 `PG_WIPE_SAVE=1` 环境变量冷启动、忽略旧存档），
   按引擎阶段推进一个回合 —— 开局牌桌 → 接受牌桌 → 不出卡 → 选杯揭晓 → 继续，
   每个阶段 `XCUIScreen.main.screenshot()` 截全屏。
3. 截图以 `XCTAttachment(lifetime: .keepAlways)` 存进 xcresult（**这是唯一传输通道**，
   不往 app 容器或磁盘写文件），再用 `Scripts/extract-xcresult-screenshots.py`
   （`xcresulttool --legacy`，无第三方依赖）导出 PNG。

### 在哪看截图

Actions 运行页的 Artifacts 区：

- `screenshots-iphone` / `screenshots-ipad` —— PNG：`01-board`（开局牌桌）、
  `02-trick-phase`（出卡阶段）、`03-reveal`（Cheer 揭晓+抽卡）、
  `04-next-phase`（下一回合/规则提案）、`05-final`（收尾）。
- `screenshots-*-logs` —— xcodebuild 与提取脚本的完整日志，排障用。

### UI 标识约定

截图测试按 accessibilityIdentifier 找按钮（`E2RootView`/`E2Components` 里已加）：

- `btnAcceptBoard` 接受牌桌、`btnReroll` 重掷、`btnPassTrick` 不出卡、
  `btnConfirmGlasses` 确认 2 杯、`btnConfirmDiscard` 确认弃牌、
  `btnAcceptRules`/`btnChangeRule` 规则提案接受/付费更换、`tpCard0..2` TP 3 选 1、
  `btnContinueBattle`/`btnLeave` 连战/收兵、`btnRetry` 失败再战、
  `btnLeaveSoulBar` 离开酒吧、`btnRestart`/`btnWipeSave` 结算画面
- `glass0`..`glass2` 三个酒杯（v2.1 3 杯制；旧 id `btnSkipSelect`/`btnNext`/`btnRejectRules` 已随 v2.1 移除）

改动 UI 时**不要复用/删除这些 id**，否则截图管线会退化（宽松序列下不会全挂，
但会丢截图）。`E2PrimaryButton` 新增可选参数 `accessibilityId:`，默认 nil 不影响
现有调用。

### 本机 macOS 复现

```sh
cd native && xcodegen generate
xcodebuild test -project PukeyGoddessNative.xcodeproj -scheme PukeyGoddessNative \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -only-testing:ScreenshotTests \
  -resultBundlePath /tmp/shots.xcresult CODE_SIGNING_ALLOWED=NO
python3 Scripts/extract-xcresult-screenshots.py /tmp/shots.xcresult /tmp/shots-png
```

已知坑（macos runner 通用）：首次启动模拟器可能遇到 "Unable to boot" / 权限弹窗，
预热 boot 步骤就是为缓解这个；若仍失败，job 标 continue-on-error，日志 artifact
里有 xcodebuild 全量输出可查。xcresulttool 在 Xcode 16 起弃用旧参数需要 `--legacy`，
若未来 Xcode 大改 schema 导致提取为空，退化表现为 PNG artifact 缺失而 job 仍绿。

## 引擎 v2.1 原生界面（2026-12 字节码裁决矫正版）

`PukeyGoddessApp` 的 @main 入口为 **v2 界面**（`E2RootView` + `E2GameViewModel`），
由 `GameCore2`（Engine2 纯函数引擎，1:1 移植自 `src/engine2/` **v2.1 字节码裁决版**）驱动，
严格按 `docs/engine-v2-spec.md` v2.1 的阶段语义呈现。v1 文件（`RootView`/`GameViewModel`/`GameEngine`）
全部保留未删，仅不再作为入口。

v2.1 相对旧 v2 的引擎矫正（逐条对齐 TS，注释均标 spec 小节号）：

- **桌面 3 杯制**（§2.2/§2.5）：开局 3 杯、空位从有序牌堆顶补、喝掉的酒 `addDrinkToDeckRandom`
  随机插回牌堆 —— 推翻旧版 6 杯发满；重掷 = 洗牌+取顶**换掉随机一杯**（费用 base×(rerollCount+1) 递增占位）。
- **骰子先手**（§2.1，A6 证伪掷硬币）：开局掷一次 1-6，≥4 玩家先手整场不变；
  1stCheers 首杯玩家固定先选，之后 ping-pong 交替选杯（`waitingOn` 驱动）。
- **Cheer 顺序结算**（§2.4，A3 证伪同时结算）：先梵后玩家，每杯 `trunc(度数×倍率)` 逐杯累加；
  呕吐之吻转移可在玩家结算时补判梵爆杯（OR bBusted 语义）；双倒嵌套在最内层。
- **被动收集技能卡**（§2.6）：喝掉的酒按 `AdditionalSkills` 权重被动抽卡（仅玩家杯产卡），
  允许超限加入；超限进 `discardMode` 强制弃牌到上限内（弃牌后回 `ruleProposal`/`continueOrLeave`）。
- **规则提案两键**（§2.7，A5 证伪免费拒绝）：只有 Accept（修饰下轮生效）与付费 Change
  （`famRuleChangeCostBase × (count+1)` 递增，钱不够禁按），重抽提案。
- **多卡连出**（§2.3）：非 force 卡用后停留 `selectTrickCard`，可继续出或 pass；
  `forceMoveToSelectGlass` 卡直进选杯。
- **TP 3 选 1**（§2.8）：喝酒按酒 tp 累加 `tpTrack`，胜利结算满 3 → 清零 + `tpCardChoice` 免费 3 选 1。
- **跨场醉意**（§2.9）：玩家每场清零；失败再战 `retryAfterDefeat` 梵保留 `trunc(×0.1)` 醉意。
- 上桌奖励 `calcDrinkDeckBonus`（§2.2，§11-4 占位）：特殊酒数量×5 + 同度数对×3。

### v2.1 UI 与引擎阶段的映射

- `playDrinkToBoard`：3 杯牌桌（背面朝上）+ 骰子横幅（`🎲 骰子 N · 先手方`，1stCheers 显示
  「揭幕战：你先选」）+ 重掷按钮（显示递增费用，免费次数优先）+「接受牌桌」。
- `selectTrickCard`：横滑手牌列表，可连出多张；带目标效果的卡在 UI 层先进「点一杯作为目标」
  待决态；「不出卡」调 `passTrick` 进 ping-pong 选杯。
- `selectGlass`：ping-pong 选杯，`waitingOn` 驱动 —— 轮到玩家可点杯（梵已选紫标/你已选橙标）；
  轮到梵时引擎自动推进（防御性兜底显示「梵在挑选…」）。双杯双饮在 VM 层本地暂存 2 杯可撤销，
  「确认 2 杯」逐杯提交（梵的中间穿插选择由引擎自动处理）。
- `discardMode`：手牌超限强制弃牌 —— 点选手牌加入弃牌选择集（红框标记），「确认弃牌」
  调 `discardCards`；弃到上限内自动回到原流程。
- `ruleProposal`：女神规则提案卡片 + **Accept / 付费 Change 两键**（无免费拒绝）：
  Change 按钮显示当前费用 `famRuleChangeCost`，钱不够置灰。
- `tpCardChoice`：TP 满 3 的三张候选技能卡横向展示，点选一张 `chooseTpCard`（`tpCard0..2`）。
- Cheer 顺序结算（先梵后玩家）以日志面板按序呈现；醉意条动画过渡。
- `continueOrLeave`：胜利后「继续连战」（双方醒酒重掷骰子）/「收兵离开（灵魂酒吧）」。
- `gameOver`：失败时「再战」（`retryAfterDefeat`，梵保留 10% 醉意，`btnRetry`）与
  「重开」（`newBattle`，`btnRestart`）分开；平手只有「重开」。
- `soulBar`/`victory`：同旧版。
- 顶部常驻 HUD：玩家醉意条（含灵魂加成）、梵醉意条、硬币、TP 轨道、关卡/轮次、激活规则胶囊条。

### 设备适配（v2.1 修正 iPad 顶天留底）

- iPhone 竖屏：3 杯一行，上下堆叠；iPhone 横屏（vertical compact）：一行紧凑排。
- iPad / regular width（含竖屏）：**内容垂直居中分布**——Spacer 上下弹性撑开，
  左牌桌+操作区、右手牌栏（330pt）、底部日志，最大内容宽度 ~980pt 居中；
  **醉意条限宽 560pt** 居中，不再铺满整行/挤在顶部。
- `Info.plist`：iPhone 支持竖屏+双向横屏，iPad 四方向；`TARGETED_DEVICE_FAMILY` 为 `1,2`。
- 触控目标 ≥44pt；字号全部用相对字体，支持 Dynamic Type。

### 部署目标提升到 iOS 17

醉意条/硬币数字使用 `.contentTransition(.numericText())`（iOS 17 API），
因此 deployment target 从 16.0 **提升到 17.0**（iPhone XS/XR 及以后全部支持）。
若需要降回 16，删掉这两处 `contentTransition` 即可。

### v2 存档

`E2SaveStore`（`pukey.native.gamestate.v2` / `pukey.native.unlockedEndings.v2`）：
`E2EngineState` 整棵树补了 `Codable`（合成实现，存进 `Engine2Types.swift` 的类型声明），
每次引擎状态变更后自动保存，启动时恢复，结局解锁记录跨局持久化并与存档内记录合并。

### 已知取舍

- `E2GameViewModel` 位于 app target，unit-test bundle 不引用它（避免把 @main/SwiftUI
  并入测试 target）。UI smoke 测试以引擎侧等价物实现（`E2UISmokeTests`）：
  存档 round-trip 无损断言 + 400 步自动对局复刻 VM 驱动链，验证主流转链全覆盖、无死锁。
- 出牌目标选择是 UI 层编排（引擎 `playTrick` 的 `targetGlassId` 本就是可选参数，
  缺省时引擎自选第一杯）。对原作而言玩家本应总能指定目标，因此对所有主动卡开放点杯，
  不影响无目标卡的效果语义。
