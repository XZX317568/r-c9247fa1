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
