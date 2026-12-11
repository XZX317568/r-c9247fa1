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
  `btnSkipSelect` 跳过选杯、`btnConfirmGlasses` 确认 2 杯、`btnNext` 继续 ▶、
  `btnAcceptRules`/`btnRejectRules` 规则提案、`btnContinueBattle`/`btnLeave` 连战/收兵、
  `btnLeaveSoulBar` 离开酒吧、`btnRestart`/`btnWipeSave` 结算画面
- `glass0`..`glass5` 六个酒杯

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

## 引擎 v2 原生界面（2026-12 新增）

`PukeyGoddessApp` 的 @main 入口已切换到 **v2 界面**（`E2RootView` + `E2GameViewModel`），
由 `GameCore2`（Engine2 纯函数引擎，移植自 `src/engine2/`）驱动，严格按 `docs/engine-v2-spec.md`
的阶段语义呈现。v1 文件（`RootView`/`GameViewModel`/`GameEngine`）全部保留未删，仅不再作为入口。

### v2 UI 与引擎阶段的映射

- `playDrinkToBoard`：6 杯牌桌（全部背面朝上——杯内容只有 查验/喝掉/碎杯 后揭晓），
  重掷按钮（费用 = `Engine2.rerollCost` × magnitude，免费更换次数优先），「接受牌桌」。
- `shuffleDrinks`：引擎内瞬时态（`acceptBoard` 直接落到 `selectTrickCard`），UI 无独立画面，
  仅保留防御性兜底文案。
- `selectTrickCard`：横滑手牌列表。每卡显示名称/当前 rank（`Engine2.skillRank` 按实时醉意判定）/
  rank 效果描述；不可用卡置灰并显示 `trickUseError` 的中文原因；被动卡（恶魔之肝/烂醉）标注
  剩余回合数；障眼洗牌背面朝上；禁止/限制/sealed 全部来自引擎判定；诡计税生效时显示每卡硬币
  消耗。出牌后引擎不保证自动流转（`forceMoveToSelectGlass` 仅部分卡），因此查验/恶魔的祝福/
  天堂地狱/碎杯破局这类带目标效果的卡在 UI 层先进入「点一杯作为目标」的待决状态，
  点杯后以 `targetGlassId` 调 `playTrick`。「不出卡」调 `passTrick`。
- `selectGlassPlayer`：点选酒杯。双杯双饮需 2 杯——引擎在凑满数量时立即锁定且不可撤销，
  故双杯在 VM 层本地暂存（可点第二次取消、可重选），「确认 2 杯」才提交。碎杯破局生效时
  显示「跳过选杯」（`confirmSkipSelect`）。梵先手锁定的杯不可点（与原作一致）。
- `selectedGlassBoth`/`cheer`：引擎一次性结算（选杯锁定 → Cheer → 爆杯分支），UI 永不
  观察到这两个阶段的停留。Cheer 的结算数字与日志在随后的 `drawCard`/`continueOrLeave`
  画面以「🍻 Cheer」揭晓面板 + 最新日志呈现，醉意条用动画过渡。
- `drawCard`：抽卡结果 + 当前手牌一览，「继续」调 `advanceAfterDraw`。
- `ruleProposal`：女神规则提案卡片（名称 + 数据内中文描述 + changeCost），接受/拒绝。
- `soulBar`：3 个候选灵魂卡片（名称/效果摘要/价格），不够钱置灰；「离开酒吧」推进关卡。
- `continueOrLeave`：胜利后「继续连战」/「收兵离开（前往灵魂酒吧）」。
- `gameOver`/`victory`：解锁结局标题（沿用 v1 结局表）、本局统计、再来一局/清除存档。
- 顶部常驻 HUD：玩家醉意条（含灵魂加成的 `Engine2.playerLimit`）、梵醉意条、硬币、
  关卡/轮次（L5 显示「无尽 第 N 层」）、激活规则修饰中文名胶囊条。

### 设备适配

- iPhone 竖屏：6 杯 2行×3列；iPhone 横屏（vertical compact）：1行×6列紧凑排。
- iPad / regular width：左栏牌桌一行+操作面板，右栏手牌与日志，最大内容宽度 ~900pt 居中。
- `Info.plist`：iPhone 支持竖屏+双向横屏，iPad 四方向；`TARGETED_DEVICE_FAMILY` 改为 `1,2`。
- 触控目标 ≥44pt；字号全部用相对字体（`.body/.headline/.caption` 等），支持 Dynamic Type。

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
