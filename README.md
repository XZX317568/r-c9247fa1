# 酒吧对决 · iOS 离线原型

这是为 iPhone 离线运行而重建的核心牌桌玩法原型，采用 Capacitor、TypeScript 和 Three.js。它不是 Steam Windows 成品的直接转换，也不是原作的 1:1 复刻。

## 当前功能

- 离线单页牌桌界面；不依赖在线字体或运行时网络请求
- 掷硬币决定先手；先手方预选酒杯，另一方不能重复选择
- 选择、确认、揭晓、连续回合、胜负与平手流程
- 玩家与对手的醉意计量；状态保存在本机浏览器存储
- Three.js 酒吧氛围背景；不支持 WebGL 时仍保留可玩的界面
- 适配 iPhone 安全区域、触控目标、键盘焦点和减少动态效果偏好

## 重要限制

酒杯烈度、特效、醉意上限和胜负规则目前均为**原型占位规则**，尚未从原作 Cooked Unreal 资源验证。虽然已确认部分 `DA_Drink_*` / `DA_SkillItemV2_*` 资产标识存在于游戏包中，但本地没有原始 `.uproject` 工程或所需 `.usmap` 映射文件，因此不能宣称原作规则、美术或完整玩法已经还原。人物、酒杯图形也仍是新绘的占位 UI。

## 本机验证

在此目录运行：

```powershell
npm ci
npm test
npm run build
```

## 生成未签名 IPA

私有仓库：`XZX317568/pukey-goddess-ios`。推送 `src/**` 等工作流监视的文件后，GitHub Actions 会在 macOS runner 上运行测试、构建 Web 资源并打包 iOS 应用。也可以在仓库 Actions 页面手动运行 `Build unsigned iOS IPA`。

产物是**未签名 IPA**，不能直接安装到 iPhone。安装前必须使用自己的 Apple 开发者凭证，通过 Xcode 或侧载工具完成签名；本仓库不包含证书、私钥或签名凭证。

## 主要文件

- `src/game.ts`：回合状态机与原型规则
- `src/main.ts`：牌桌 UI、Three.js 场景和本地存档
- `src/game.test.ts`：规则单元测试
- `src/gameData.ts`：已识别资产标识及明确标为临时的演示效果
- `.github/workflows/build-ios.yml`：macOS 云构建工作流

## 原生重写（native/）

`native/` 是**原生 iOS 重写的第一阶段骨架**：SwiftUI 界面 + 纯 Swift 游戏引擎，
规则与 `src/game.ts` 保持 1:1 parity（掷硬币、加权抽牌、醉意/护盾、灵魂商店、结局解锁），
数据直接解码 `src/generated/gameRules.json` 的同步拷贝。它与本 web 原型并存，
由独立的 `.github/workflows/build-native-ios.yml` 在 macos-15 上构建 unsigned IPA
并跑 XCTest（best effort）。Windows 本机无法编译 Swift，详见 `native/README.md`。
