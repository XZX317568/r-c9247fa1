# 酒吧对决 · iOS 离线原型

这是已批准的「核心牌桌可玩版」移植原型，代码放在此目录中。它是全新编写的玩法示例，不是从 Steam Windows 成品直接转换的官方 iOS 版本。

## 当前原型功能

- 响应式手机界面、离线单页 UI、本地保存状态
- 开局掷硬币、五种演示酒杯、醉意计量、回合继续与胜负条件
- Three.js 酒吧氛围背景、Capacitor iOS 容器配置
- Vitest 规则测试与 Vite Web 构建

酒杯数值和胜负规则目前是**占位设计**。目前解出的 `.uasset/.uexp/.ubulk` 仍是 Unreal Cooked 资源，不是可直接放进 Three.js 使用的 PNG/音频/模型；原始规则尚未完整解析。因此界面中的人物、道具图形也是原型占位，不代表已实现原版素材或 1:1 玩法。

## 本机验证

```powershell
npm ci
npm test
npm run build
```

## 云端生成未签名 IPA

把此 `app` 目录作为单独 GitHub 仓库的根目录提交（不要把 `.exe`、Windows Pak 或 `ios_port/extracted` 目录一起提交），在仓库的 Actions 中运行 `Build unsigned iOS IPA` 工作流。完成后下载 `PukeyGoddess-unsigned-IPA` Artifact。

该构建是未签名的测试产物，**不能直接安装到 iPhone**。需使用 AltStore / SideStore / Sideloadly 等工具以你自己的 Apple ID 进行签名、侧载；免费签名通常需要定期续签。当前环境没有 Git 仓库/远端，因此我尚未推送代码或触发 GitHub Actions。

## 文件

- `src/game.ts`：对局原型状态机
- `src/main.ts`：Three.js 场景、UI 与交互
- `src/game.test.ts`：对局规则测试
- `src/gameData.ts`：从已导出 Unreal 资源得到的酒杯/技能资产索引；效果数值仍标为临时占位
- `.github/workflows/build-ios.yml`：macOS GitHub Actions 云构建流程
