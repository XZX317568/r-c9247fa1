# 本地 Swift 验证（Windows）

GitHub Actions 计费额度耗尽期间的 CI 替代方案：在 Windows 本机用官方 Swift 工具链
编译并测试引擎层代码。**2026-12-12 实测：194/194 测试通过（0 失败）**。

## 一键使用（Git Bash）

```bash
# 快速：引擎层整模块 typecheck（约 5 秒）
tools/swift-local-test.sh typecheck

# 完整：同步源码 → swift test（增量编译后约 15-30 秒）
tools/swift-local-test.sh test

# 只同步不编译（调试用）
tools/swift-local-test.sh sync
```

`test` 模式完整输出在 `tools/spm-harness/last-test-output.txt`。

## 能验证什么 / 不能验证什么

| 层 | 本地验证 | 说明 |
|---|---|---|
| `Sources/GameCore2/`（Engine2，纯 Foundation） | ✅ typecheck + 单元测试 | 零修改通过，完整等价于 CI |
| `Sources/GameCore/`（v1 引擎，纯 Foundation） | ✅ typecheck + 单元测试 | 零修改通过，含 `UserDefaults` 存档 round-trip |
| `E2DialoguePlayer` 触发构建与队列逻辑 | ⚠️ 测试通过 shim | shim 去掉 AVAudioPlayer，固定走「无音频降级纯字幕」路径——**这正是 CI（无素材环境）的默认路径**，测试断言的就是该路径语义（`voiced == false`），与 CI 等价 |
| `E2MediaLoader` 图像解码 | ❌ 排除 | UIKit/ImageIO 不存在于 Windows；`E2MediaLoaderTests.swift`（17 个测试）只能等 CI 恢复 |
| `E2AudioManager` 播放 | ❌ 空操作 shim | 只保留 muted 状态（测试唯一用到的接口） |
| `Sources/PukeyGoddessApp/`（SwiftUI） | ❌ 不做 | SwiftUI 依赖 iOS SDK，Windows 无解，只能等 CI |

测试覆盖：181/198 个测试本地可跑（6 个测试类全绿）；排除的 17 个全部是
MediaLoader 图像解码测试。

## 一次性安装

```powershell
winget install --id Swift.Toolchain -e --source winget
```

- 需要 VS2022 BuildTools（MSVC v143）+ Windows SDK——本机已具备（14.44 + 10.0.26100）。
- 安装会弹 UAC 一次（约 2GB 下载 + 解压，几分钟）。
- 装到 `%LOCALAPPDATA%\Programs\Swift\`（per-user，无需管理员持续权限）。
- 脚本会自动定位工具链，不需要手动配 PATH。

## 实测踩过的三个坑（脚本已自动处理，勿绕过）

1. **runtime DLL 不在 PATH**：winget 静默安装不会把
   `Runtimes/6.4.3/usr/bin`（swiftCore.dll 等）加进 PATH。任何编译产物
   （包括 SPM 自己的 manifest.exe）启动即 `0xC0000135` 静默死亡，表现为
   莫名其妙的 "Missing or empty JSON output from manifest compilation"。
   脚本已自动注入 PATH。
2. **SDKROOT**：安装器写入用户级环境变量，但已打开的 shell 继承不到。
   脚本自动探测并 export。
3. **非 ASCII 路径链接失败**：仓库在 `E:\游戏移植\...` 下，SwiftPM/lld-link
   链接测试 bundle 时在中文路径下静默失败（已实测验证的 Swift 6.4.3 bug）。
   解法：`swift test --scratch-path E:\swift-build-cache` 把构建产物重定向到
   ASCII 目录，源码原地不动。脚本默认用 `E:\swift-build-cache`，可用
   `SWIFT_SCRATCH` 环境变量覆盖。（注：编译/typecheck 不受此 bug 影响，只有链接。）

## 工作原理

- `app/native/` 是 XcodeGen 单 target 结构（project.yml），SPM 需要 Package.swift，
  所以 harness 在 `tools/spm-harness/`：每次跑测试时从 `app/native/` **复制**源码
  （绝不修改原件），打两个机械补丁：
  1. `Bundle(for: XxxLookup.self)` → `Bundle.module`（corelibs-foundation 在 Windows
     上不支持类锚定 bundle 查找；SPM 资源走 Bundle.module，语义等价）
  2. 测试文件注入 `@testable import GameCoreAll`（SPM 测试是独立 module；Xcode 单
     target 不需要 import）
- `tools/mediacore-shim/` 三个文件替换 MediaCore 原件（原件只在 iOS 编译）：
  - `E2DialoguePlayer.swift`：触发构建/队列/字幕计时逻辑与原版逐行一致，仅删除
    AVAudioPlayer 播放与 Combine（@Published/ObservableObject）
  - `E2AudioManager.swift`：只保留 muted 状态
  - `E2MediaLoader.swift`：保留目录探测与 audioURL，删除 UIImage 解码
- XCTest 用 swift-corelibs-xctest，SPM 自动发现测试（Swift 5.9+ 无需 LinuxMain）。

## 与 CI 的对齐度

- GameCore/GameCore2 逻辑测试（Engine2Tests、E2EventTests、E2SearchTests、
  GameCoreTests、E2UISmokeTests）：与 CI **完全等价**——纯逻辑 + JSON 数据解码 +
  `UserDefaults` 存档（Windows corelibs 实测通过），无平台分叉。
- E2DialogueTests：cue 构建/队列语义等价；播放路径 shim 固定走 CI 的无音频降级分支。
  语音实际播放 CI 也验证不了（无素材），只有真机能测。
- 数据资源（semanticsCatalog/dialogueData/eventsData/gameRules.json）走的是同一份
  JSON，数据管道测试（700+ 条对话、200 条 bartalk 等断言）完全等价。

## 限制与未解决项

- `E2MediaLoaderTests.swift`（17 个）图像解码路径本地无法验证。
- SwiftUI/App 层任何改动本地完全无法验证，仍需 CI 或 macOS。
- `wchar_t`/`_Builtin_stddef` modularization 警告是 Swift 6.4.3 Windows 工具链的
  已知噪音，不影响编译与测试结果。
- 构建产物目录 `E:\swift-build-cache`（约 200MB）可随时删除，下次全量重建约 30 秒。
