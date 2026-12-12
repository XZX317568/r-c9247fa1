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
    case painting(paintingId: String, memoryEventId: String, tipId: String, confirmEventId: String?, triggersPandora: Bool)
    /// FEMMEART 确认对话（CS_Search_Painting_* ShowTutorial —— END_060 未達なら毎回）
    case paintingConfirm(confirmEventId: String, triggersPandora: Bool)
    /// 梵的资料「読む / やめる」两键（CS_Search_FamRoomDocuments WaitChoice 实证）
    case documentsChoice
    /// 读资料后的回想（CS_EVENT_END07_00：PAST_020 文本 + 回想演出）
    case documentsRecall(memoryEventId: String)
    /// 梵房间内扉「バーに戻る / まだここにいる」两键（CS_Search_FamRoomExit WaitChoice 实证）
    case famRoomExitChoice
    /// 梵房间门三择「出来た / まだ / 部屋に入る」（CS_Search_FamRoomDoor WaitChoice 实证）
    case famRoomDoorChoice
    /// 翌晨书き置き（CS_EVENT_090_00 实证：SYS_MEMO_130 目覚め自动播 —— 1 回だけ）
    case famRoomMemo(titleKey: String, textKey: String)
    /// 色欲之魂解放提示（CS_EVENT_090_00 实证：SYS_MEMO_150 @ShowTutorial —— 初夜のみ）
    case lustSoulMemo(titleKey: String, textKey: String)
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
    /// 「一杯つきあってよ」演出序列（CS_Search_BarDrink 实证：乾杯→飲む→闲谈→回探索）
    case barDrink(cheersKeys: [String], drinkKeys: [String], talkKeys: [String], talkGroup: String)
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
        // 一夜情线 memo 链（2026-12-12）：存档恢复落在翌晨态时，探索画面出现即补播书き置き
        // （CS_EVENT_090_00 实证「目覚めたら自動で出す」—— 幂等在引擎/VM 层，重复调用无副作用）
        .onAppear { vm.checkOneNightMemos() }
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
        case .famroomDocuments: return "📜"
        case .famroomExit: return "🚪"
        case .famroomDoor: return "🚪" // 梵房间门（吧台侧 —— 闭门期三择入口）
        case .flavor: return "🔍"
        }
    }

    // MARK: 凳子胜负选择（CS_Serach_ConfirmFinishSearch → FamTalk_Normal 两键适配）

    private var stoolChoicePanel: some View {
        VStack(spacing: 8) {
            Text("梵擦着杯子看过来：「要走了吗？」")
                .font(.caption)
                .foregroundStyle(.secondary)
            // 「一杯つきあってよ」第三键（CS_Search_FamTalk_Normal 实证：探索 1 回に 1 度，已用则不出现）
            if vm.state.search?.stool.barDrinkUsed == false {
                E2PrimaryButton(
                    title: "一杯つきあってよ —— 陪喝一杯",
                    systemImage: "wineglass.fill", tint: .pink,
                    accessibilityId: "btnBarDrink"
                ) {
                    vm.searchBarDrink()
                }
            }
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
        case .painting(_, let memoryEventId, _, _, _):
            recallOverlay(title: "🖼️ 凝视挂画……", memoryEventId: memoryEventId) {
                vm.searchDismissPresentation()
            }
        case .paintingConfirm(let confirmEventId, _):
            paintingConfirmOverlay(confirmEventId: confirmEventId)
        case .documentsChoice:
            documentsChoiceOverlay
        case .documentsRecall(let memoryEventId):
            recallOverlay(title: "📜 翻开梵的资料……", memoryEventId: memoryEventId) {
                vm.searchDismissPresentation()
            }
        case .famRoomExitChoice:
            famRoomExitChoiceOverlay
        case .famRoomDoorChoice:
            famRoomDoorChoiceOverlay
        case .famRoomMemo(let titleKey, let textKey):
            memoOverlay(icon: "💌", tint: .pink, titleKey: titleKey, textKey: textKey, caption: "梵的书き置き —— SYS_MEMO_130（CS_EVENT_090_00 实证自动播）")
        case .lustSoulMemo(let titleKey, let textKey):
            memoOverlay(icon: "🔥", tint: .purple, titleKey: titleKey, textKey: textKey, caption: "色欲之魂解放 —— SYS_MEMO_150（CS_EVENT_090_00 实证初夜のみ）")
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
        case .barDrink(let cheersKeys, let drinkKeys, let talkKeys, let talkGroup):
            barDrinkOverlay(cheersKeys: cheersKeys, drinkKeys: drinkKeys, talkKeys: talkKeys, talkGroup: talkGroup)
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

    /// 挂画/资料回想（CS_Search_Painting_* / CS_EVENT_END07_00 实证流：
    /// 漫画額縁内で T_SPECIALART 動画を繰り返しながら PAST 文本逐句 ——
    /// 2D 近似：漫画帧背景 + PAST 纯字幕逐句点进（SpecialArt 视频资产未转换 —— 标注·近似）。
    /// 原作 BGM bgm160/语音 Abyss 加工依赖音频管线未接入（标注）。
    private func recallOverlay(title: String, memoryEventId: String, onClose: @escaping () -> Void) -> some View {
        let lines = E2DialogueData.shared.groupEntries(memoryEventId).map { $0.zh }
        let frames = paintingComicFrames(memoryEventId)
        let img = frames.compactMap { E2MediaLoader.shared.comicFrame(named: $0) }.first
        // 探索氛围曲名（VM 注入 searchBgm；bgm160 回想结束后恢复 —— Redmine #881 实证流）
        let ambient = vm.currentLevelSearchBgm
        return E2RecallPlaybackOverlay(
            title: title,
            lines: lines,
            image: img,
            memoryEventId: memoryEventId,
            ambientBgmName: ambient,
            onClose: {
                // 回想结束恢复探索氛围曲（CS 实证「音量を下げずに曲を替える」）；
                // ambient 缺失时停 BGM 静默降级，下一次 VM 状态变化重建
                if let ambient {
                    E2AudioManager.shared.playBgm(named: ambient)
                } else {
                    E2AudioManager.shared.stopBgm()
                }
                onClose()
            }
        )
    }

    /// FEMMEART 确认对话（CS_Search_Painting_* ShowTutorial 实证：
    /// 三連作の印 + ダイアログ —— END_060 未達なら毎回。原文未登録シート（PAF-287 同様 MISSING），
    /// 键名沿用 + 中文近似文案标注·推断）。
    private func paintingConfirmOverlay(confirmEventId: String) -> some View {
        let copy: (title: String, text: String) = {
            switch confirmEventId {
            case "SYS_DIALOGUE_FEMMEART_01":
                return ("画中的少女", "TIPS 里添上了这幅画的备忘。\n画中的景象似曾相识——其余的画，还在某处等着你。\n（SYS_DIALOGUE_FEMMEART_01 · 原文未登记，近似文案标注）")
            case "SYS_DIALOGUE_FEMMEART_02":
                return ("第二幅画", "TIPS 里添上了这幅画的备忘。\n连锁的记忆又接上了一段。最后一幅，在吧台。\n（SYS_DIALOGUE_FEMMEART_02 · 原文未登记，近似文案标注）")
            default:
                return ("最后的画", "三联画齐聚了。\nTIPS 里添上了这幅画的备忘——但指尖离不开画框。\n有什么东西，正从画的另一端看过来。\n（SYS_DIALOGUE_FEMMEART_03 · 原文未登记，近似文案标注）")
            }
        }()
        return baseOverlay {
            VStack(spacing: 10) {
                Text(copy.title)
                    .font(.headline.bold())
                    .foregroundStyle(.purple)
                Text(copy.text)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                E2PrimaryButton(title: "OK", accessibilityId: "btnPaintingConfirmOk") {
                    vm.searchConfirmPaintingDialog()
                }
            }
        }
    }

    /// 梵的资料「読む / やめる」（CS_Search_FamRoomDocuments WaitChoice 实证：
    /// 「ファムの過去について書かれた資料がある。」の黒帯は出さない —— 只出选择支。
    /// 仮キー SYS_BAR_FAMROOM_DOCUMENTS_READ/CANCEL 原文未登记（PAF-287），中文近似标注）
    private var documentsChoiceOverlay: some View {
        baseOverlay {
            VStack(spacing: 12) {
                Text("📜 梵的资料")
                    .font(.headline.bold())
                    .foregroundStyle(.orange)
                Text("桌上摊着与梵的过去有关的资料。\n翻开它，也许就再也回不到现在的关系了。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button {
                        vm.searchFamRoomDocumentsChoice(read: false)
                    } label: {
                        Text("やめる（放下）")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.gray.opacity(0.7))
                    .accessibilityIdentifier("btnDocumentsCancel")

                    Button {
                        vm.searchFamRoomDocumentsChoice(read: true)
                    } label: {
                        Text("読む（翻开）")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .accessibilityIdentifier("btnDocumentsRead")
                }
            }
        }
    }

    /// 梵房间内扉「バーに戻る / まだここにいる」（CS_Search_FamRoomExit WaitChoice 实证，
    /// EVE_090_033/036 译文已在管道。「まだここにいる」なら何もしない —— 留在房间可再调查）
    private var famRoomExitChoiceOverlay: some View {
        baseOverlay {
            VStack(spacing: 12) {
                Text("🚪 房间的内扉")
                    .font(.headline.bold())
                    .foregroundStyle(.teal)
                HStack(spacing: 10) {
                    Button {
                        vm.searchFamRoomExitChoice(backToBar: false)
                    } label: {
                        Text("继续留在这里")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.gray.opacity(0.7))
                    .accessibilityIdentifier("btnFamRoomStay")

                    Button {
                        vm.searchFamRoomExitChoice(backToBar: true)
                    } label: {
                        Text("返回酒吧")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .accessibilityIdentifier("btnFamRoomBackToBar")
                }
            }
        }
    }

    /// 梵房间门三择「出来た / まだ / 部屋に入る」（CS_Search_FamRoomDoor WaitChoice 实证：
    /// 扉越しのセリフ BAR_F_NEXTBATTLE_PHASE000_110 + 選択肢 115/125/135。
    /// 出来た = 梵出房间不开战（PAF-654）；まだ = 无事；部屋に入る = 一夜情（3 回目 END_010）。
    /// 「135 の文言は現状『出来た』のまま。企画が『部屋に入る』へ直す予定」—— CS 注释实证的
    /// 原文错字按企画意图呈现「部屋に入る」（标注：采用注释预告的修正文案而非现行错字）。）
    private var famRoomDoorChoiceOverlay: some View {
        baseOverlay {
            VStack(spacing: 12) {
                Text("🚪 梵房间的门")
                    .font(.headline.bold())
                    .foregroundStyle(.pink)
                Text(doorVoiceText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    Button {
                        vm.searchFamRoomDoorChoice(.comeOut)
                    } label: {
                        Text(doorChoiceText("BAR_F_NEXTBATTLE_PHASE000_115", fallback: "好了"))
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .accessibilityIdentifier("btnFamRoomDoorComeOut")

                    Button {
                        vm.searchFamRoomDoorChoice(.notYet)
                    } label: {
                        Text(doorChoiceText("BAR_F_NEXTBATTLE_PHASE000_125", fallback: "还没"))
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.gray.opacity(0.7))
                    .accessibilityIdentifier("btnFamRoomDoorNotYet")

                    Button {
                        vm.searchFamRoomDoorChoice(.enterRoom)
                    } label: {
                        Text(doorChoiceText("BAR_F_NEXTBATTLE_PHASE000_135", fallback: "进入房间"))
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(.pink)
                    .accessibilityIdentifier("btnFamRoomDoorEnter")
                }
            }
        }
    }

    /// 扉越しの声（BAR_F_NEXTBATTLE_PHASE000_110 —— CS_Search_FamRoomDoor 实证引用）
    private var doorVoiceText: String {
        E2DialogueData.shared.entry("BAR_F_NEXTBATTLE_PHASE000_110")?.zh
            ?? "门后传来含糊的声音……（台词键缺失降级）"
    }

    /// 三择文案（CS 实证引用键；键缺失时回退中文近似并标注）
    private func doorChoiceText(_ key: String, fallback: String) -> String {
        E2DialogueData.shared.entry(key)?.zh ?? fallback
    }

    /// memo 浮层（书き置き/解放提示共用 —— 官方中文表键直读，缺失降级键名标注）
    private func memoOverlay(icon: String, tint: Color, titleKey: String, textKey: String, caption: String) -> some View {
        let title = E2DialogueData.shared.entry(titleKey)?.zh ?? titleKey
        let body = E2DialogueData.shared.entry(textKey)?.zh ?? textKey
        return baseOverlay {
            VStack(spacing: 12) {
                Text(icon)
                    .font(.system(size: 56))
                Text(title)
                    .font(.headline.bold())
                    .foregroundStyle(tint)
                Text(body)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.3))
                E2PrimaryButton(title: "OK", accessibilityId: "btnSearchMemoOk") {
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

    // MARK: 「一杯つきあってよ」演出（CS_Search_BarDrink 实证时序：
    //  乾杯（cheersKeys 语音+干杯表情视频）→ 飲む（Strong 喝表情+drinkKeys 语音）
    //  → ボード両者醉意 0→1 演出（简化文本呈现）→ BarDrinkTalk 闲谈 2 句 → 暗転回探索。
    //  时序简化标注：原作相机/暗转/グラス落下为 3D 场景演出，2D 适配保留「表情视频+语音+文本」主序列。
    //  素材缺失（keyed 未烘焙）时跳过视频段，语音/文本不受影响 —— 降级标注。）

    private func barDrinkOverlay(cheersKeys: [String], drinkKeys: [String],
                                 talkKeys: [String], talkGroup: String) -> some View {
        E2BarDrinkOverlayView(cheersKeys: cheersKeys, drinkKeys: drinkKeys,
                              talkKeys: talkKeys, talkGroup: talkGroup) {
            vm.searchDismissPresentation()
        }
    }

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

// MARK: - 「一杯つきあってよ」演出序列视图（CS_Search_BarDrink + CheersVoice/DrinkVoice + BarDrinkTalk 实证）
//
//  步骤机（原作 CS 时序的 2D 适配，简化标注）：
//   1. cheers：干杯表情视频（fam-emotion-mapping battle_cheer_normal，中置信）+ cheersKeys 语音同步起
//   2. drink ：喝强酒表情视频（battle_drink_strong，高置信）+ drinkKeys 语音（原作 0.22s SE+2.2s 语音时序简化同时起）
//   3. board ：ボード両者醉意 0→1・提案ゲージ+1 的文本演出（原作 BoardDrinkPreview —— 数值仅演出，引擎预约已写）
//   4. talk  ：BarDrinkTalk 闲谈 2 句（语音+字幕，dialogueData zh 文本）
//   5. 完成   ：回探索（引擎已 seated=false —— 不回選択肢，Redmine #704 リテイク实证）
//  视频素材缺失（keyed 未烘焙）时该步立即跳过（降级标注）；语音缺失自动静音字幕（DialoguePlayer 既有降级）。

private struct E2BarDrinkOverlayView: View {
    let cheersKeys: [String]
    let drinkKeys: [String]
    let talkKeys: [String]
    let talkGroup: String
    let onDone: () -> Void

    private enum Step { case cheers, drink, board, talk, done }
    @State private var step: Step = .cheers
    @State private var talkIndex = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 12) {
                Text(stepTitle)
                    .font(.caption.bold())
                    .foregroundStyle(.pink)
                emotionStage
                Text(stepCaption)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if step == .board || step == .talk || allMediaMissing {
                    E2PrimaryButton(title: step == .talk ? "（回到探索）" : "继续", accessibilityId: "btnBarDrinkNext") {
                        advance()
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 340)
            .background(Color(red: 0.09, green: 0.05, blue: 0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15), lineWidth: 1))
            .shadow(radius: 20)
            .padding()
        }
        .onAppear { startStep() }
    }

    /// 视频素材是否全缺（此时退化为纯文本点击序列）
    private var allMediaMissing: Bool {
        E2MediaLoader.shared.famEmotionMovieURL(semantic: "cheer") == nil
            && E2MediaLoader.shared.famEmotionMovieURL(semantic: "drink_strong") == nil
    }

    private var stepTitle: String {
        switch step {
        case .cheers: return "🍻 一杯つきあってよ —— 乾杯"
        case .drink: return "🍸 一饮而尽"
        case .board: return "🍶 醉意微升"
        case .talk: return "💬 吧台闲谈"
        case .done: return ""
        }
    }

    private var stepCaption: String {
        switch step {
        case .cheers:
            return captionForKeys(cheersKeys) ?? "梵把杯子推了过来：「就一杯哦」"
        case .drink:
            return captionForKeys(drinkKeys) ?? "度数只有 1。梵陪你一口喝干——脸上却泛起了红晕。"
        case .board:
            return "玻璃杯底见底。牌桌上的数字轻轻跳动：醉意 0 → 1，提案ゲージ 0 → 1。（下一场战斗双方以醉意 1 开局 —— CS_Search_BarDrink 实证）"
        case .talk:
            return talkIndex < talkKeys.count ? (captionForKeys([talkKeys[talkIndex]]) ?? "……") : "……"
        case .done:
            return ""
        }
    }

    @ViewBuilder
    private var emotionStage: some View {
        let semantic: String? = {
            switch step {
            case .cheers: return "cheer"
            case .drink: return "drink_strong"
            default: return nil
            }
        }()
        if let semantic, let url = E2MediaLoader.shared.famEmotionMovieURL(semantic: semantic) {
            E2EmotionLayerView(urls: [url], mode: .once) {
                advance()
            }
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if step == .cheers || step == .drink {
            // 素材缺失降级：emoji 一瞬 + 可点击推进（语音照播）
            Text(step == .cheers ? "🍻" : "🍸")
                .font(.system(size: 64))
                .frame(height: 180)
        }
    }

    private func captionForKeys(_ keys: [String]) -> String? {
        keys.compactMap { E2DialogueData.shared.entry($0)?.zh }.first
    }

    private func startStep() {
        // 原作：乾杯/喝后语音由独立台本流触发（CS_Search_BarDrink_CheersVoice/DrinkVoice）
        switch step {
        case .cheers:
            enqueueVoice(cheersKeys, source: "bardrink_cheers")
        case .drink:
            enqueueVoice(drinkKeys, source: "bardrink_drink")
        case .talk:
            if talkIndex < talkKeys.count {
                enqueueVoice([talkKeys[talkIndex]], source: "bardrink_talk:\(talkGroup)")
            }
        default:
            break
        }
        // 无视频可播的步骤（或视频缺失）依赖按钮推进；有视频的由 onFinish 推进 ——
        // 但 cheers/drink 素材缺失时 emoji 不出按钮推进会卡死，此处用延时兜底（降级标注）：
        if (step == .cheers || step == .drink) && !allMediaMissing {
            let semantic = step == .cheers ? "cheer" : "drink_strong"
            if E2MediaLoader.shared.famEmotionMovieURL(semantic: semantic) == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { advance() }
            }
        }
    }

    private func enqueueVoice(_ keys: [String], source: String) {
        guard !keys.isEmpty else { return }
        E2DialoguePlayer.shared.enqueue(E2DialogueCue(source: source, keys: keys))
    }

    private func advance() {
        switch step {
        case .cheers:
            step = .drink
            startStep()
        case .drink:
            step = .board
        case .board:
            if talkKeys.isEmpty {
                step = .done
                onDone()
            } else {
                step = .talk
                talkIndex = 0
                startStep()
            }
        case .talk:
            if talkIndex + 1 < talkKeys.count {
                talkIndex += 1
                startStep()
            } else {
                step = .done
                onDone()
            }
        case .done:
            onDone()
        }
    }
}

// MARK: - 回想播放浮层（END07 回想链 —— CS_EVENT_END07_00 / CS_Search_Painting_* 实证流）

/// PAST 回想逐句播放（原作：額縁の中で T_SPECIALART 動画を繰り返しながら PAST 文本 —— 画面概要資料 P74/75）。
/// 2D 适配近似（标注）：
///  - T_SPECIALART_000/010/020 循环视频资产未转换 → 漫画帧静格 + 呼吸动效替代
///  - 「回想のセリフ（PAST_）はボイスを鳴らさない」（Redmine #819 实证）→ 纯字幕即为正统呈现
///  - 原作位置指定（文の上下真ん中 47.x —— 3D 額縁坐标系）在 2D 弹层中简化为底部居中
///  - bgm160/Abyss 语音加工依赖音频管线（未接入 —— 沿用探索 BGM，标注）
struct E2RecallPlaybackOverlay: View {
    let title: String
    let lines: [String]
    let image: UIImage?
    let memoryEventId: String
    /// 回想中恢复用的探索氛围曲名（调用方注入 VM.currentLevelSearchBgm；
    /// 恢复逻辑在构造处 onClose 包装内 —— 本字段仅供呈现层诊断/未来扩展。
    /// 成员顺序注：必须位于 onClose 之前 —— memberwise init 参数顺序与声明一致（CI 编译实证）。
    var ambientBgmName: String? = nil
    let onClose: () -> Void

    @State private var lineIndex = 0
    @State private var breathing = false

    /// bgm160 回想曲接入（CS_Search_Painting_* 实证「絵画の回想はすべて bgm160」Redmine #881 / PAF-673）。
    /// 素材缺失（未放入 Documents/media/bgm）时 playBgm 内部静默降级 —— 沿用探索氛围曲。
    private func startRecallBgm() {
        E2AudioManager.shared.playBgm(named: "bgm160")
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(.purple.opacity(0.9))
                // 額縁近似：漫画帧 + 缓慢呼吸缩放（循环视频降级 —— 标注）
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .scaleEffect(breathing ? 1.03 : 1.0)
                            .animation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: breathing)
                            .onAppear { breathing = true; startRecallBgm() }
                    } else {
                        Text("🖼️")
                            .font(.system(size: 72))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.yellow.opacity(0.35), lineWidth: 3))

                // PAST 逐句（点击推进；文の位置は上下真ん中 —— 原作坐标系简化为居中，标注）
                Group {
                    if lineIndex < lines.count {
                        Text(lines[lineIndex])
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.95))
                            .multilineTextAlignment(.center)
                            .frame(minHeight: 60)
                            .id(lineIndex) // 句切换重排
                            .transition(.opacity)
                    } else {
                        Text("——回想散去。")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(minHeight: 60)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: lineIndex)

                if lineIndex < lines.count {
                    Text("轻触继续（\(lineIndex + 1)/\(lines.count)）")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.35))
                } else {
                    E2PrimaryButton(title: "回过神来", accessibilityId: "btnRecallClose") {
                        onClose()
                    }
                }
                Text("(\(memoryEventId) · T_SPECIALART 视频资产未转换，漫画帧近似)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.2))
            }
            .padding(16)
            .frame(maxWidth: 340)
            .contentShape(Rectangle())
            .onTapGesture {
                // 逐句推进（原作 DialogueNoVoice 点击次へ —— 同语义）
                if lineIndex < lines.count {
                    lineIndex += 1
                }
            }
        }
    }
}
