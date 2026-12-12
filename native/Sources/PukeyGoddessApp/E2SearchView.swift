//
//  E2SearchView.swift
//  spec §6.5 探索模式（Search Mode）2D 适配 UI —— 场景页 + 热点 + 导航条。
//
//  构图（占位美术，暗色调酒吧）：
//   - 顶栏：场景导航（吧台区 / 厕所走廊 / 梵房间）+ 探索次数指示
//   - 中央：场景底图（漫画帧 T_EVENT 按场景降级复用，缺失时纯渐变+轮廓 emoji）
//   - 热点网格：可见交互点按钮（收费点次数尽时变灰 —— 用户指定骨架）
//   - 灵魂光点：soulSpots 渲染为发光点（flipbook 图标缺失降级符文 emoji）
//   - 底栏：演出载荷驱动的浮层（item-get / TIPS / 回想 / 兔子 / 灵魂契约 / 凳子胜负）
//
//  素材接入（用户决策）：
//   - 钥匙 item-get 用真实 T_KEY_I_xx 道具图
//   - 回想/剧情漫画帧 T_EVENT_xxx_yyy 直接显示
//   - 祈祷/楼梯 mp4 走 E2CutsceneVideoOverlay（E2VideoPlayer.swift，AVPlayerLayer）。
//     P0 映射已建（video-manifest.json 高置信）：祈祷 083/084/079、楼梯 008/009；
//     绿幕类需 keyed 烘焙版（黑底合成），素材缺失一律静默降级漫画帧/跳过
//

import SwiftUI
import UIKit
import AVKit
import AVFoundation

// MARK: - 视频播放：E2CutsceneVideoOverlay 已迁移至 E2VideoPlayer.swift（P0 演出接入）

/// 演出视频语义（E2MediaLoader.prerenderedMovieURL 可查的真实映射）
enum E2CutsceneVideo {
    /// 祈祷视频（祈祷钥匙魂：crime 银 / punishment 金；普通魂：soul）
    case prayerCrime, prayerPunishment, prayerSoul
    /// 楼梯过场（正常回吧台 / END05 摔死）
    case stairsNormal, stairsDeath

    var semantic: String {
        switch self {
        case .prayerCrime: return "prayer_crime"
        case .prayerPunishment: return "prayer_punishment"
        case .prayerSoul: return "prayer_soul"
        case .stairsNormal: return "stairs_normal"
        case .stairsDeath: return "stairs_death"
        }
    }

    /// 展示标题（覆盖层角落标签）
    var caption: String {
        switch self {
        case .prayerCrime: return "T_PRERENDER_CRIME · 白银祈祷"
        case .prayerPunishment: return "T_PRERENDER_PUNISHMENT · 黄金祈祷"
        case .prayerSoul: return "T_PLAYER_PRAY_SOUL_A · 灵魂祈祷"
        case .stairsNormal: return "T_PRERENDER_TOILET_STAIRS · 回吧台"
        case .stairsDeath: return "T_PRERENDER_TOILET_STAIRS_DEATH · END05"
        }
    }
}

/// 探索模式演出浮层状态（VM 驱动）
enum E2SearchPresentationUI: Equatable {
    case none
    case itemGet(keyItemAsset: String, titleKey: String, textKey: String)
    case tips
    case painting(paintingId: String, memoryEventId: String, tipId: String)
    case rabbit(coins: Int, memoKey: String)
    case flavor(text: String)
    case soulOffer(soulAsset: String)
    case keyAcquire(soulAsset: String)   // 契约演出链进行中（祈祷→钥匙揭示）
    /// 祈祷视频 → 播完进 keyAcquire 演出链（钥匙揭示）
    case keyPrayerVideo(soulAsset: String)
    /// 普通魂祈祷视频 → 播完直接收尾（CS_Search_AcquireSoul）
    case soulPrayerVideo
    /// 楼梯过场 → 播完落定（normal 已入座 / death 已 gameOver）
    case stairsVideo(death: Bool)
}

// MARK: - 主视图

struct E2SearchView: View {
    @ObservedObject var vm: E2GameViewModel

    var body: some View {
        VStack(spacing: 8) {
            navBar
            sceneCanvas
            hotspotPanel
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 顶栏：导航 + 次数

    private var navBar: some View {
        HStack(spacing: 8) {
            sceneNavButton(.bar, label: "吧台区", icon: "wineglass")
            sceneNavButton(.toilet, label: "厕所", icon: "door.left.hand.open")
            sceneNavButton(.famRoom, label: "梵房间", icon: "bed.double")
            Spacer()
            // 探索次数指示（MaxSearchAvailableCount=4 数据已证实）
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                Text("\(vm.state.search?.actionsLeft ?? 0)/4")
                    .font(.caption.monospacedDigit().bold())
            }
            .foregroundStyle((vm.state.search?.actionsLeft ?? 0) == 0 ? .red.opacity(0.8) : .teal)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(0.08), in: Capsule())
        }
    }

    private func sceneNavButton(_ scene: E2SearchScene, label: String, icon: String) -> some View {
        let current = vm.state.search?.scene == scene
        return Button {
            vm.searchMoveTo(scene)
        } label: {
            Label(label, systemImage: icon)
                .font(.caption.bold())
                .frame(minHeight: 30)
        }
        .buttonStyle(.bordered)
        .tint(current ? .teal : .gray.opacity(0.6))
        .disabled(current)
        .accessibilityIdentifier("searchNav-\(scene.rawValue)")
    }

    // MARK: 中央：场景底图（暗色调酒吧构图；漫画帧按场景降级复用，缺失纯渐变）

    /// 场景氛围漫画帧（推断·低置信占位映射：原作无场景底图资产命名证据，
    /// 复用事件漫画帧做氛围底图 —— 素材缺失时纯渐变）
    private func sceneBackdropName(_ scene: E2SearchScene) -> String {
        switch scene {
        case .bar: return "T_EVENT_000_020"
        case .toilet: return "T_EVENT_010_050"
        case .famRoom: return "T_EVENT_040_010"
        }
    }

    private var sceneCanvas: some View {
        ZStack(alignment: .bottom) {
            // 底图：漫画帧氛围背景，缺失降级暗色渐变+构图轮廓
            if let search = vm.state.search,
               let img = E2MediaLoader.shared.comicFrame(named: sceneBackdropName(search.scene)) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .overlay(Color.black.opacity(0.35)) // 压暗保证热点可读
            } else {
                placeholderBackdrop
            }

            // 灵魂光点层
            soulGlowLayer
        }
        .frame(maxWidth: .infinity)
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12), lineWidth: 1))
    }

    /// 暗色调酒吧构图占位（素材缺失降级路径：吧台轮廓 + 门的位置感）
    private var placeholderBackdrop: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.05, blue: 0.08), Color(red: 0.04, green: 0.02, blue: 0.04)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(spacing: 0) {
                Spacer()
                // 吧台轮廓（吧台区）/ 走廊纵深（厕所）/ 家具剪影（梵房间）
                HStack(spacing: 0) {
                    if vm.state.search?.scene == .toilet {
                        Text("🚽").font(.system(size: 44)).opacity(0.6).padding(.leading, 18)
                        Spacer()
                        Text("🪞").font(.system(size: 40)).opacity(0.7).padding(.trailing, 18)
                    } else if vm.state.search?.scene == .famRoom {
                        Text("🛏️").font(.system(size: 44)).opacity(0.6).padding(.leading, 18)
                        Spacer()
                        Text("📜").font(.system(size: 38)).opacity(0.7).padding(.trailing, 18)
                    } else {
                        Text("🍷").font(.system(size: 40)).opacity(0.6).padding(.leading, 18)
                        Spacer()
                        Text("🚪").font(.system(size: 46)).opacity(0.6).padding(.trailing, 18)
                    }
                }
                .padding(.bottom, 6)
                // 台面条
                Rectangle()
                    .fill(Color(red: 0.24, green: 0.12, blue: 0.10))
                    .frame(height: 26)
            }
        }
    }

    /// 灵魂光点层：soulSpots 当前场景渲染为可点发光点
    private var soulGlowLayer: some View {
        let search = vm.state.search
        let spots = E2SearchEngine.soulsInScene(vm.state, scene: search?.scene ?? .bar)
        return HStack(spacing: 14) {
            Spacer()
            ForEach(spots, id: \.soulAsset) { spot in
                Button {
                    vm.searchInteractSoul(spot.soulAsset)
                } label: {
                    soulGlowView(spot)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("searchSoul-\(spot.soulAsset)")
            }
            Spacer()
        }
        .padding(.bottom, 12)
    }

    private func soulGlowView(_ spot: E2SoulSpot) -> some View {
        let soul = vm.soul(spot.soulAsset)
        let icon = soul.flatMap { s -> UIImage? in
            if let menuName = s.menuIconFlipbook { return E2MediaLoader.shared.ghostIcon(flipbookName: menuName) }
            if let iconName = s.iconFlipbook { return E2MediaLoader.shared.ghostIcon(flipbookName: iconName) }
            return nil
        }
        return VStack(spacing: 2) {
            Group {
                if let icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text("👻")
                        .font(.system(size: 30))
                }
            }
            .frame(width: 40, height: 40)
            .shadow(color: .cyan.opacity(0.9), radius: 8)
            Text(soul?.name ?? spot.soulAsset.replacingOccurrences(of: "DA_Soul_", with: ""))
                .font(.system(size: 9))
                .foregroundStyle(.cyan.opacity(0.9))
                .lineLimit(1)
        }
    }

    // MARK: 热点面板：当前场景可见交互点（收费点次数尽变灰 —— 用户指定）

    private var hotspotPanel: some View {
        let scene = vm.state.search?.scene ?? .bar
        let points = E2SearchEngine.interactPoints.filter { $0.scene == scene && E2SearchEngine.pointVisible($0, state: vm.state) }
        return VStack(spacing: 8) {
            if vm.state.search?.stool.seated == true {
                stoolChoicePanel
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(points, id: \.id) { point in
                        hotspotButton(point)
                    }
                }
            }
        }
    }

    private func hotspotButton(_ point: E2InteractPointDef) -> some View {
        let enabled = E2SearchEngine.pointEnabled(point, state: vm.state)
        let cost = point.cost > 0 ? 1 : 0 // 展示用：effectiveCost 仅在 asm.searchCostFreePoints 覆盖时不同，UI 简化取默认
        return Button {
            vm.searchInspectPoint(point.id)
        } label: {
            HStack(spacing: 6) {
                Text(pointEmoji(point.kind))
                    .font(.system(size: 16))
                Text(point.label)
                    .font(.caption.bold())
                    .lineLimit(1)
                if cost > 0 {
                    Text("\(cost)")
                        .font(.system(size: 9).bold())
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.teal.opacity(0.2), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(enabled ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(enabled ? .white.opacity(0.18) : .white.opacity(0.06), lineWidth: 1))
            .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("searchPoint-\(point.id)")
    }

    private func pointEmoji(_ kind: E2InteractPointKind) -> String {
        switch kind {
        case .door: return "🚪"
        case .soulMirror: return "🪞"
        case .keyDisplay: return "🗝️"
        case .bookshelf: return "📚"
        case .painting: return "🖼️"
        case .rabbit: return "🐰"
        case .stool: return "🪑"
        case .famroom: return "📜"
        case .flavor: return "🔍"
        }
    }

    // MARK: 凳子胜负选择（CS_Serach_ConfirmFinishSearch → FamTalk_Normal 两键适配）

    private var stoolChoicePanel: some View {
        VStack(spacing: 8) {
            Text("梵擦着杯子看过来：「要走了吗？」")
                .font(.caption)
                .foregroundStyle(.secondary)
            E2PrimaryButton(
                title: vm.state.search?.outcome == .lose ? "勝負する —— 再战" : "勝負する —— 下一场战斗",
                systemImage: "bolt.fill", tint: .orange,
                accessibilityId: "btnStoolBattle"
            ) {
                vm.searchStoolBattle()
            }
            Button {
                vm.searchStoolContinue()
            } label: {
                Text("再转转（继续探索）")
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 34)
            }
            .buttonStyle(.bordered)
            .tint(.gray.opacity(0.7))
            .accessibilityIdentifier("btnStoolContinue")
        }
        .padding(10)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - 演出浮层（item-get / TIPS / 回想 / 兔子 / 灵魂契约 / 钥匙演出链）

struct E2SearchPresentationOverlay: View {
    @ObservedObject var vm: E2GameViewModel

    var body: some View {
        switch vm.searchPresentation {
        case .none:
            EmptyView()
        case .itemGet(let keyItemAsset, _, let textKey):
            itemGetOverlay(keyItemAsset: keyItemAsset, textKey: textKey)
        case .tips:
            tipsOverlay
        case .painting(let paintingId, let memoryEventId, _):
            paintingOverlay(paintingId: paintingId, memoryEventId: memoryEventId)
        case .rabbit(let coins, _):
            rabbitOverlay(coins: coins)
        case .flavor(let text):
            flavorOverlay(text)
        case .soulOffer(let soulAsset):
            soulOfferOverlay(soulAsset)
        case .keyAcquire(let soulAsset):
            keyAcquireOverlay(soulAsset)
        case .keyPrayerVideo(let soulAsset):
            cutsceneOverlay(prayerVideoForKeySoul(soulAsset), captionKey: "祈祷仪式 —— 银与罪，金与罚") {
                vm.searchFinishPrayerVideo(soulAsset: soulAsset)
            }
        case .soulPrayerVideo:
            cutsceneOverlay(.prayerSoul, captionKey: "祈祷 —— 灵魂回应了你") {
                vm.searchDismissPresentation()
            }
        case .stairsVideo:
            cutsceneOverlay(stairsVideoKind(), captionKey: "") {
                vm.searchDismissPresentation()
            }
        }
    }

    /// 钥匙魂对应的祈祷视频种类（CS_Search_GetKey_Silver/Gold）
    private func prayerVideoForKeySoul(_ soulAsset: String) -> E2CutsceneVideo {
        let soul = vm.soul(soulAsset)
        let script = soul?.acquireScript ?? ""
        if script.contains("Gold") { return .prayerPunishment }
        if script.contains("Silver") { return .prayerCrime }
        // 未知钥匙魂（女神碎片等）：crime 是通用祈祷相框，降级选它
        return .prayerCrime
    }

    private func stairsVideoKind() -> E2CutsceneVideo {
        if case .stairsVideo(let death) = vm.searchPresentation {
            return death ? .stairsDeath : .stairsNormal
        }
        return .stairsNormal
    }

    /// 演出视频覆盖层：loader 解析失败（素材缺失）时立即回调跳过——绝不空屏卡住
    private func cutsceneOverlay(_ kind: E2CutsceneVideo, captionKey: String,
                                 onFinish: @escaping () -> Void) -> some View {
        Group {
            if let url = E2MediaLoader.shared.prerenderedMovieURL(semantic: kind.semantic) {
                ZStack(alignment: .bottom) {
                    E2CutsceneVideoOverlay(url: url, onFinish: onFinish)
                    if !captionKey.isEmpty {
                        Text(captionKey)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(.bottom, 20)
                    }
                }
            } else {
                // 素材缺失静默降级：展示占位一瞬由 VM 时序接管（见 searchDismissPresentation）
                Color.black.opacity(0.001)
                    .onAppear { onFinish() }
            }
        }
    }

    // MARK: 钥匙 item-get（CS_Search_KeyItem_* + GetKey 台本；真实 T_KEY 图 —— 用户决策）

    /// 道具图映射（数据可证实 T_KEY_I_00/02 命名规律；黄金 T_KEY_I_01 素材存在）
    private func keyPropImageName(_ asset: String) -> String {
        switch asset {
        case "DA_KeyItem_Silver": return "T_KEY_I_00_SilverKey"
        case "DA_KeyItem_Gold": return "T_KEY_I_01_GoldKey"
        case "DA_KeyItem_GoddessFragment": return "T_KEY_I_02_GoddessKey"
        default: return "T_KEY_I_00_SilverKey"
        }
    }

    /// 中文展示文案（SYS_00KEY 文本键原作日语，移植 UI 直译——台词内容遵从用户规则不抄原文，取语义直译）
    private func keyItemText(_ asset: String) -> (title: String, body: String) {
        switch asset {
        case "DA_KeyItem_Silver":
            return ("白银钥匙", "泛着冷光的白银钥匙。梵的私物柜……不，通向更深处的东西。银之魂把它交给了你。")
        case "DA_KeyItem_Gold":
            return ("黄金钥匙", "沉甸甸的黄金钥匙。金之魂的谢礼，能打开「约定」的锁。")
        case "DA_KeyItem_GoddessFragment":
            return ("女神碎片", "从沉睡的记忆里剥落的碎片。映着不属于任何人的回忆。")
        default:
            return ("钥匙", "一把钥匙。")
        }
    }

    private func itemGetOverlay(keyItemAsset: String, textKey: String) -> some View {
        let info = keyItemText(keyItemAsset)
        return baseOverlay {
            VStack(spacing: 12) {
                Text("🎁 调查结果")
                    .font(.caption.bold())
                    .foregroundStyle(.yellow)
                // 真实道具图（用户决策），素材缺失降级 emoji
                if let img = E2MediaLoader.shared.propImage(named: keyPropImageName(keyItemAsset)) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 120)
                        .shadow(color: .yellow.opacity(0.5), radius: 10)
                } else {
                    Text("🗝️")
                        .font(.system(size: 72))
                }
                Text(info.title)
                    .font(.headline.bold())
                    .foregroundStyle(.yellow)
                Text(info.body)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Text("(\(textKey))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.3))
                E2PrimaryButton(title: "OK", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchDismissPresentation()
                }
            }
        }
    }

    // MARK: TIPS（书堆 —— CS_Search_Tips）

    private var tipsOverlay: some View {
        baseOverlay {
            VStack(spacing: 10) {
                Text("📚 TIPS —— 吧台教程")
                    .font(.headline.bold())
                    .foregroundStyle(.orange)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        tipRow("酒杯", "每回合三杯上桌。你不知道里面是什么——除非你查验或喝掉它。")
                        tipRow("醉意上限", "梵醉倒你就赢。你醉倒就输。平局没有胜者。")
                        tipRow("技能卡", "喝酒会拿到技能卡。打牌可以改变战局。")
                        tipRow("探索", "战斗之后可以在酒吧里走走。次数有限，花在值得的地方。")
                        tipRow("灵魂", "酒吧里徘徊的灵魂可以契约——付出硬币，得到祝福。")
                    }
                }
                .frame(maxHeight: 220)
                E2PrimaryButton(title: "合上书本", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchDismissPresentation()
                }
            }
        }
    }

    // MARK: 挂画回想（三联画链；漫画帧显示 —— 用户决策）

    /// 回想漫画帧（推断·低置信映射：PAST_000/010/020 对应已转换的 T_EVENT 帧族；
    /// 原作回忆是事件演出，此处用氛围帧降级复用）
    private func paintingComicFrames(_ memoryEventId: String) -> [String] {
        switch memoryEventId {
        case "PAST_000": return ["T_EVENT_000_020", "T_EVENT_000_040", "T_EVENT_000_050"]
        case "PAST_010": return ["T_EVENT_010_050"]
        case "PAST_020": return ["T_EVENT_000_060_Wave"]
        default: return []
        }
    }

    private func paintingOverlay(paintingId: String, memoryEventId: String) -> some View {
        let frames = paintingComicFrames(memoryEventId)
        let img = frames.compactMap { E2MediaLoader.shared.comicFrame(named: $0) }.first
        return baseOverlay {
            VStack(spacing: 10) {
                Text("🖼️ 凝视挂画……")
                    .font(.caption.bold())
                    .foregroundStyle(.purple)
                if let img {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Text("🖼️")
                        .font(.system(size: 72))
                }
                Text("画中的景象模糊又熟悉——像是很久以前，某个阳光还暖的下午。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Text("(\(memoryEventId) · 回想 BGM bgm160 未转换，静音降级)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.3))
                E2PrimaryButton(title: "回过神来", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchDismissPresentation()
                }
            }
        }
    }

    // MARK: 兔子彩蛋

    private func rabbitOverlay(coins: Int) -> some View {
        baseOverlay {
            VStack(spacing: 10) {
                Text("🐰")
                    .font(.system(size: 64))
                Text("发现兔子！")
                    .font(.headline.bold())
                    .foregroundStyle(.mint)
                Text("角落里有只兔子玩偶。底下压着 +\(coins) 硬币……是谁藏的？")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                E2PrimaryButton(title: "收下", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchDismissPresentation()
                }
            }
        }
    }

    // MARK: 氛围调查文本

    private func flavorOverlay(_ text: String) -> some View {
        baseOverlay {
            VStack(spacing: 12) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                E2PrimaryButton(title: "OK", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchDismissPresentation()
                }
            }
        }
    }

    // MARK: 灵魂契约选择（CS_Search_InteractSoul 两键「契約する / やめる」）

    private func soulOfferOverlay(_ soulAsset: String) -> some View {
        let soul = vm.soul(soulAsset)
        let affordable = vm.state.coins >= (soul?.requiredCoin ?? Int.max)
        return baseOverlay {
            VStack(spacing: 10) {
                Text("👻 灵魂靠近了")
                    .font(.caption.bold())
                    .foregroundStyle(.cyan)
                if let soul {
                    Text(soul.name)
                        .font(.headline.bold())
                        .foregroundStyle(.cyan)
                    Text(soulSummary(soul))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 10) {
                    Button {
                        vm.searchDismissPresentation()
                    } label: {
                        Text("やめる（离开）")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.gray.opacity(0.7))
                    .accessibilityIdentifier("btnSoulDecline")

                    Button {
                        vm.searchContractSoul(soulAsset)
                    } label: {
                        Text("契約する \(soul?.requiredCoin ?? 0)🪙")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                    .disabled(!affordable)
                    .accessibilityIdentifier("btnSoulContract")
                }
                if !affordable {
                    Text("硬币不足")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func soulSummary(_ soul: E2SoulDef) -> String {
        // 与 soulBarPanel 的 soulSummary 对齐的最简摘要（AcquireEffect 键 + NextRound 计数）
        var parts: [String] = []
        if !soul.acquireEffect.grantKeyItems.isEmpty { parts.append("即得钥匙道具") }
        if !soul.acquireEffect.unlockDrinks.isEmpty { parts.append("解锁酒 \(soul.acquireEffect.unlockDrinks.count) 种") }
        if soul.nextRoundEffect.alcoholMaxBonus ?? 0 != 0 { parts.append("下一轮醉意上限+\(Int(soul.nextRoundEffect.alcoholMaxBonus ?? 0))") }
        if parts.isEmpty { parts.append("常驻祝福") }
        return parts.joined(separator: "・")
    }

    // MARK: 钥匙魂契约演出链（CS_Search_GetKey_* 台本适配：
    //  祈祷 → 饮酒 → 吐血 → 钥匙揭示。mp4 走接口（映射未建降级漫画帧——用户决策允许）

    private func keyAcquireOverlay(_ soulAsset: String) -> some View {
        // 祈祷视频已在 keyPrayerVideo 阶段播放（素材缺失时跳过直接到这里）。
        // 此浮层是钥匙揭示前的定格——漫画帧 T_EVENT_030 族（祈祷/钥匙情节帧）+ 饮酒文案。
        let prayerImg = E2MediaLoader.shared.comicFrame(named: "T_EVENT_030_010")
        return baseOverlay {
            VStack(spacing: 10) {
                Text("⛩️ 契约仪式")
                    .font(.caption.bold())
                    .foregroundStyle(.pink)
                if let prayerImg {
                    Image(uiImage: prayerImg)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Text("🙏🍷🗝️")
                        .font(.system(size: 56))
                }
                Text("祈祷、举杯、一饮而尽——喉间一阵腥甜。\n掌心里多了一枚冰冷的钥匙。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Text("(祈祷 mp4：video_083/084，无声——真音频 binka 未解码，标注)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.3))
                E2PrimaryButton(title: "收下钥匙", accessibilityId: "btnSearchOverlayOk") {
                    vm.searchFinishKeyAcquire()
                }
            }
        }
    }

    private func tipRow(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.orange)
            Text(body)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 通用浮层容器

    private func baseOverlay<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.65)
                .ignoresSafeArea()
                .onTapGesture { /* 点击空白不关闭 —— 原作 item-get 必须显式 OK */ }
            VStack {
                content()
                    .padding(16)
                    .frame(maxWidth: 340)
                    .background(Color(red: 0.09, green: 0.05, blue: 0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15), lineWidth: 1))
                    .shadow(radius: 20)
            }
            .padding()
        }
    }
}
