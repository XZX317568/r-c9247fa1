//
//  Engine2Search.swift
//  GameCore2 — spec §6.5 探索模式（Search Mode）2D 适配，与 TS search.ts 1:1 镜像。
//
//  证据链（凡推断必标注）：
//   - 灵魂出现：AppearCondition + FixedSpotCandidates（数据已证实：
//     白银/黄金钥匙魂固定 WallMirror，Ice01 固定 ToiletMirror，Lose 出现）
//   - 楼梯摔死 END05：CS_Search_DoorToBar 注释（超醉败北后回吧台抽选，
//     未到达 50%/到达后 5%——游戏规则数据资产中未检索到数值字段，按注释实现·低置信）
//   - 探索次数：MaxSearchAvailableCount=4（数据已证实）；消耗点除明文「使わない」外均为推断
//   - 钥匙展示：「持っていて置き場所に見えているときだけ調べられる」（CS 明文）
//

import Foundation

// MARK: - 交互点目录

public enum E2InteractPointKind: String, Equatable, Codable {
    case door       // 场景切换/回吧台（触发战斗）
    case soulMirror // 镜子：固定灵魂出现点
    case keyDisplay // 已持有钥匙的展示台（调查显示 item-get 信息，不消耗次数 —— CS 明文）
    case bookshelf  // 书堆：TIPS 教程列表
    case painting   // 挂画收集（三联画顺序解锁 —— CS_Search_Painting_* 明文）
    case rabbit     // 兔子彩蛋（+50 硬币+memo，TROPHY_32 —— CS_Search_Rabbit 明文）
    case stool      // 凳子：坐下面谈（胜负选择）
    case famroomDocuments // 梵房间资料：「読む / やめる」→ END07_00 回想（CS_Search_FamRoomDocuments 实证）
    case famroomExit      // 梵房间内扉：「バーに戻る / まだここにいる」（CS_Search_FamRoomExit 实证）
    case famroomDoor      // 梵房间门（吧台侧）：闭门时三择「出来た / まだ / 部屋に入る」（CS_Search_FamRoomDoor 实证）
    case flavor     // 氛围调查点
}

public struct E2InteractPointDef: Equatable, Identifiable {
    public let id: String
    public let scene: E2SearchScene
    public let kind: E2InteractPointKind
    public let label: String
    /// 探索次数消耗（0/1；asm.searchCostFreePoints 覆盖为 0）
    public let cost: Int
    /// 画收集：三联画 id（数据可证实 RefreshPaintingDisplays 顺序解锁）
    public let paintingId: String?
    /// 钥匙展示点对应的钥匙资产（DA_KeyItem_*）
    public let keyItemAsset: String?

    public init(id: String, scene: E2SearchScene, kind: E2InteractPointKind, label: String,
                cost: Int, paintingId: String? = nil, keyItemAsset: String? = nil) {
        self.id = id
        self.scene = scene
        self.kind = kind
        self.label = label
        self.cost = cost
        self.paintingId = paintingId
        self.keyItemAsset = keyItemAsset
    }
}

/// 交互演出载荷（UI 层消费；引擎状态之外的呈现数据）—— 与 TS InteractResult.presentation 对齐
public enum E2InteractPresentation: Equatable {
    case none
    case itemGet(keyItemAsset: String, titleKey: String, textKey: String)
    case tips
    case painting(paintingId: String, memoryEventId: String, tipId: String, confirmEventId: String?, triggersPandora: Bool)
    case rabbit(coins: Int, memoKey: String)
    case flavor(text: String)
    case soulOffer(soulAsset: String)
    case documentsChoice   // CS_Search_FamRoomDocuments WaitChoice「読む / やめる」
    case famRoomExitChoice // CS_Search_FamRoomExit WaitChoice（EVE_090_033/036）
    /// 梵房间门三择（CS_Search_FamRoomDoor 实证：BAR_F_NEXTBATTLE_PHASE000_115/125/135「出来た / まだ / 部屋に入る」）
    case famRoomDoorChoice
    /// 翌晨书き置き（CS_EVENT_090_00 实证：目覚めたら自動で SYS_MEMO_130 ——「読めるのは目覚めたときの 1 回だけ」）
    case famRoomMemo(titleKey: String, textKey: String)
    /// 色欲之魂解放提示（CS_EVENT_090_00 实证：SYS_MEMO_150 ダイアログ + @MarkTipAcquired LustSoul）
    case lustSoulMemo(titleKey: String, textKey: String)
    case stoolChoice
    /// 「一杯つきあってよ」演出载荷（CS_Search_BarDrink 实证链；UI 按 CS 时序播放）
    case barDrink(cheersKeys: [String], drinkKeys: [String], talkKeys: [String], talkGroup: String)
}

public struct E2InteractResult: Equatable {
    public let state: E2EngineState
    public let presentation: E2InteractPresentation

    public init(state: E2EngineState, presentation: E2InteractPresentation) {
        self.state = state
        self.presentation = presentation
    }
}

/// 梵房间门三择枚举（CS_Search_FamRoomDoor SWITCH 实证：ResultIndex 1/2/3）
public enum E2FamRoomDoorChoice: Equatable {
    case comeOut   // 出来た —— 梵出房间回吧台（PAF-654：不开战）
    case notYet    // まだ —— 无事继续探索
    case enterRoom // 部屋に入る —— 一夜情（CS_EVENT_090_00；3 回目 END_010）
}

public enum E2SearchEngine {

    /// 原作 14 交互点的 2D 适配目录（场景归属按原命名推断·高置信）—— 与 TS interactPoints 逐项对齐
    public static let interactPoints: [E2InteractPointDef] = [
        // --- 吧台区 ---
        .init(id: "Stool", scene: .bar, kind: .stool, label: "吧台凳", cost: 0),
        .init(id: "Bookshelf", scene: .bar, kind: .bookshelf, label: "桌上的书堆", cost: 1),
        .init(id: "PaintingBar", scene: .bar, kind: .painting, label: "铠甲旁的挂画", cost: 0, paintingId: "BarPainting"),
        .init(id: "KeyItemSilver", scene: .bar, kind: .keyDisplay, label: "桌上的白银钥匙", cost: 0, keyItemAsset: "DA_KeyItem_Silver"),
        .init(id: "KeyItemGold", scene: .bar, kind: .keyDisplay, label: "桌上的黄金钥匙", cost: 0, keyItemAsset: "DA_KeyItem_Gold"),
        .init(id: "KeyItemGoddessFragment", scene: .bar, kind: .keyDisplay, label: "台座上的女神碎片", cost: 0, keyItemAsset: "DA_KeyItem_GoddessFragment"),
        .init(id: "WallMirror", scene: .bar, kind: .soulMirror, label: "墙上的镜子", cost: 1),
        .init(id: "BackDoor", scene: .bar, kind: .flavor, label: "后门", cost: 1),
        .init(id: "BarCounterDoor", scene: .bar, kind: .flavor, label: "吧台内侧的门", cost: 1),
        .init(id: "DoorToToilet", scene: .bar, kind: .door, label: "去厕所", cost: 0),
        // 梵房间门（吧台侧 —— CS_Search_FamRoomDoor 实证：探索点 ID BackRoomDoor）。
        // 仅 famInRoom（闭门）期间可见可用；开门即三择「出来た / まだ / 部屋に入る」。
        .init(id: "FamRoomDoor", scene: .bar, kind: .famroomDoor, label: "梵房间的门", cost: 0),
        // --- 厕所走廊 ---
        .init(id: "PaintingToilet", scene: .toilet, kind: .painting, label: "厕所的挂画", cost: 0, paintingId: "ToiletPainting"),
        .init(id: "ToiletMirror", scene: .toilet, kind: .soulMirror, label: "厕所的镜子", cost: 1),
        .init(id: "ToiletDoor", scene: .toilet, kind: .flavor, label: "厕所隔间门", cost: 1),
        .init(id: "Rabbit", scene: .toilet, kind: .rabbit, label: "角落的兔子", cost: 0),
        .init(id: "DoorToBar", scene: .toilet, kind: .door, label: "回吧台", cost: 0),
        // --- 梵房间 ---
        .init(id: "FamRoomDocuments", scene: .famRoom, kind: .famroomDocuments, label: "梵的资料", cost: 1),
        // FamRoomMemo 不收录：原作 2026-11-26 決定从探索点移除（只在一夜情翌晨自动播一次 ——
        // CS_Search_FamRoomMemo 注释实证；EVE_090 纵贯线外），按 CS 证据删除非漏实现。
        .init(id: "PaintingFamRoom", scene: .famRoom, kind: .painting, label: "梵房间的挂画", cost: 0, paintingId: "FamRoomPainting"),
        .init(id: "FamRoomExit", scene: .famRoom, kind: .famroomExit, label: "离开梵房间", cost: 0),
    ]

    public static func point(_ id: String) -> E2InteractPointDef? {
        interactPoints.first { $0.id == id }
    }

    // MARK: - 可见性 / 可用性

    /// 钥匙展示点的可见性（CS 明文：「持っていて置き場所に見えているときだけ調べられる」）
    private static func keyDisplayVisible(_ point: E2InteractPointDef, state: E2EngineState) -> Bool {
        guard let asset = point.keyItemAsset else { return false }
        return state.keyItems.contains(asset)
    }

    /// 三联画顺序解锁（CS_Search_Painting_* 明文）
    public static func paintingVisible(_ point: E2InteractPointDef, state: E2EngineState) -> Bool {
        guard let paintingId = point.paintingId else { return false }
        let seen = state.searchMeta.paintingsSeen
        if paintingId == "FamRoomPainting" { return true }
        if paintingId == "ToiletPainting" { return seen.contains("FamRoomPainting") }
        return seen.contains("ToiletPainting") // BarPainting
    }

    /// 交互点当前可见性
    public static func pointVisible(_ point: E2InteractPointDef, state: E2EngineState) -> Bool {
        guard let search = state.search, point.scene == search.scene else { return false }
        if point.kind == .keyDisplay { return keyDisplayVisible(point, state: state) }
        if point.kind == .painting { return paintingVisible(point, state: state) }
        // CS_EVENT_080_00 实证：梵闭门期间「次の探索ではスツールで話せない」——吧台凳隐藏
        if point.kind == .stool && state.famInRoom { return false }
        // CS_Search_FamRoomDoor 实证：「扉が開くのはファムが部屋にこもっている間だけ」——仅闭门期间出现
        if point.kind == .famroomDoor { return state.famInRoom }
        return true
    }

    static func effectiveCost(_ point: E2InteractPointDef, asm: E2Assumptions) -> Int {
        if asm.searchCostFreePoints.contains(point.id) { return 0 }
        return point.cost > 0 ? asm.searchCostInspect : 0
    }

    /// 探索次数是否足够消费该点（cost 0 永远可用；次数尽时收费点变灰）
    public static func pointEnabled(_ point: E2InteractPointDef, state: E2EngineState, asm: E2Assumptions = .standard) -> Bool {
        guard let search = state.search else { return false }
        let cost = effectiveCost(point, asm: asm)
        return cost == 0 || search.actionsLeft >= cost
    }

    // MARK: - 灵魂出现（spec §6 AppearCondition + FixedSpotCandidates）

    /// 氛围随机点（2D 适配决策）
    private static let ambientSpots: [(spotId: String, scene: E2SearchScene)] = [
        ("BarCounter", .bar),
        ("BarShelf", .bar),
        ("BarCorner", .bar),
        ("ToiletSink", .toilet),
        ("ToiletStall", .toilet),
        ("FamRoomDesk", .famRoom),
    ]

    /// 固定点场景归属（WallMirror 在吧台；ToiletMirror 在厕所。枚举名直推·高置信）
    private static let fixedSpotScene: [String: E2SearchScene] = [
        "WallMirror": .bar,
        "ToiletMirror": .toilet,
    ]

    /// 生成本次探索的灵魂落点（规则推断·中置信 —— 出现机制本体在 native SearchModeSubsystem）。
    /// 与 TS rollSoulSpots 逐项对齐。
    public static func rollSoulSpots(data: E2GameData, state: E2EngineState, outcome: E2SearchOutcome,
                                     random: E2Random, asm: E2Assumptions = .standard) -> [E2SoulSpot] {
        let outcomeString = outcome == .win ? "Win" : "Lose"
        let eligible = data.souls.filter { soul in
            Engine2.soulAvailable(data: data, soulAsset: soul.asset, state: state)
                && (soul.appearOn == nil || soul.appearOn == outcomeString)
        }
        var spots: [E2SoulSpot] = []

        // 固定点优先（白银/黄金钥匙魂 WallMirror，Ice01 ToiletMirror —— 数据已证实）
        for soul in eligible where !soul.fixedSpotCandidates.isEmpty {
            guard let spotId = soul.fixedSpotCandidates.first else { continue }
            spots.append(E2SoulSpot(
                soulAsset: soul.asset,
                spotId: spotId,
                scene: fixedSpotScene[spotId] ?? (outcome == .win ? .bar : .toilet),
                fixed: true
            ))
        }

        // 随机氛围点（去重落点，数量上限 asm.searchRandomSoulCount —— 推断·低置信）
        var rest = eligible.filter { $0.fixedSpotCandidates.isEmpty }
            .map { (item: $0.asset, weight: max(1, $0.drawWeight ?? asm.a15_soulDefaultWeight)) }
        var freeAmbient = ambientSpots
        while spots.filter({ !$0.fixed }).count < asm.searchRandomSoulCount, !rest.isEmpty, !freeAmbient.isEmpty {
            let picked = Engine2.pickWeighted(rest, random: random)
            rest.removeAll { $0.item == picked }
            let spotIndex = min(Int(Engine2.clampRoll(random) * Double(freeAmbient.count)), freeAmbient.count - 1)
            let spot = freeAmbient.remove(at: spotIndex)
            spots.append(E2SoulSpot(soulAsset: picked, spotId: spot.spotId, scene: spot.scene, fixed: false))
        }
        return spots
    }

    // MARK: - 进入探索

    /// 进入探索模式（CS_Search_StartFromWin/Lose 对应）。
    /// 胜利：吧台出生；败北：厕所侧出生（WarpPlayer Point=Lose 数据可证实）。
    /// 次数重置为 MaxSearchAvailableCount=4（恢复语义推断·中置信，见 assumptions）。
    public static func enterSearch(data: E2GameData, state: E2EngineState, outcome: E2SearchOutcome,
                                   random: E2Random = e2SystemRandom, asm: E2Assumptions = .standard) -> E2EngineState {
        let spots = rollSoulSpots(data: data, state: state, outcome: outcome, random: random, asm: asm)
        var next = state
        next.phase = .exploring
        next.search = E2SearchState(
            scene: outcome == .win ? .bar : .toilet,
            outcome: outcome,
            actionsLeft: asm.searchMaxActions,
            soulSpots: spots
        )
        next.searchMeta.searchSessions += 1
        next.log.append(outcome == .win ? "胜利后探索开始（吧台区）" : "败北后探索开始（厕所侧）")
        return next
    }

    // MARK: - 场景导航（自由移动，门不消耗次数 —— 推断）
    //
    // 梵房间门禁（2026-12-12 一夜情线接通裁决 —— CS_EVENT_090_00 实证：
    // 「部屋の中を歩けるのはこの翌朝だけ（2026-11-06 ユーザー決定）」）：
    //  - 只有一夜情翌晨才身处梵房间 —— 自由导航不可进入（入房走 famRoomDoorChoice('enterRoom') 专属通道）；
    //  - 翌晨态下不能自由导航出房间 —— 内扉 FamRoomExit 是唯一出口（CS_Search_FamRoomExit 实证）。
    //  ⚠️ 行为变更如实标注：END07 回想链此前可自由进出梵房间，本裁决后回到原作正统路径
    //  （须经超醉胜利 → 闭门 → 入房一夜情 → 翌晨）—— 非功能回退：结局可达性由一夜情线补足。

    public static func moveToScene(_ state: E2EngineState, scene: E2SearchScene) -> E2EngineState {
        guard state.phase == .exploring, var search = state.search else { return state }
        let morning = search.morningAfterOneNight
        if scene == .famRoom && !morning {
            var denied = state
            denied.log.append("梵房间的门锁着——现在进不去（原作实证：只有一夜情的翌晨能在房间里走动）")
            return denied
        }
        if search.scene == .famRoom && morning && scene != .famRoom {
            var denied = state
            denied.log.append("要离开梵房间，得从内侧的门走（FamRoomExit —— CS_Search_FamRoomExit 实证）")
            return denied
        }
        var next = state
        search.scene = scene
        search.stool.seated = false
        next.search = search
        next.log.append("移动：\(scene == .bar ? "吧台区" : scene == .toilet ? "厕所走廊" : "梵房间")")
        return next
    }

    // MARK: - 消费探索次数

    private static func consumeActions(_ state: E2EngineState, count: Int) -> E2EngineState {
        guard count > 0, var search = state.search else { return state }
        var next = state
        search.actionsLeft = max(0, search.actionsLeft - count)
        next.search = search
        return next
    }

    // MARK: - 梵房间回想链（END07 —— CS_Search_FamRoomDocuments/Exit + CS_EVENT_END07_00/01 实证）
    //
    // 正统链证据（docs/剧情事件侦察.md §6 详录，全部 CS SourceText/企画注释实证）：
    //  1. FamRoomDocuments「読む」→ CS_EVENT_END07_00：PAST_020 文本 + T_SPECIALART_000 动画回想
    //     → @SetFamRoomDocumentsRead（会话旗标）→ 回到房间内。「やめる」什么都不发生（防呆两键 —— 2026-11-04 決定）。
    //  2. FamRoomPainting → PAST_000（三联画 1/3）→ FEMMEART_01 确认（END_060 未達なら毎回）。
    //  3. ToiletPainting（看过房间画后出现）→ PAST_010 → FEMMEART_02 确认。
    //  4. BarPainting（看过厕所画后出现）→ PAST_020 → FEMMEART_03 确认 → OK → CS_EVENT_END07_01：
    //     EVE_END07 三句 → 掴みかかり → 吐血 → T_SPECIALART_030 → @AchieveEnding 7（END_060）→ BAD END 成长画面。
    //  EVE_200 回想链（hellRecall）与 END07 无交叉：END08/09/10 是地狱之门分流，END_060 是探索收集分流。

    /// 回想文本键组（PAST_xxx_000~ 连续编号 —— DA_LocalizeTextData_Past 表实测）
    public static func pastRecallKeys(_ memoryEventId: String, entryKeys: [String]) -> [String] {
        entryKeys.filter { $0.hasPrefix(memoryEventId + "_") }.sorted()
    }

    /// 梵房间资料选择落定（CS_Search_FamRoomDocuments IF ResultIndex == 1）。
    /// read=true（読む）→ 置 famRoomDocumentsRead（@SetFamRoomDocumentsRead 实证）；
    /// 回想演出（PAST_020 + 表情/漫画帧）为 UI 层。read=false（やめる）→ 无事返回。
    public static func famRoomDocumentsChoice(_ state: E2EngineState, read: Bool) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil else { return state }
        var next = state
        if !read {
            next.log.append("把资料放回了原处。（やめる）")
            return next
        }
        if state.search?.famRoomDocumentsRead == true {
            // 重复读：回想可重复看（絵画同様 —— 资料未明文，按同处理·推断低置信），旗标幂等
            next.log.append("重读资料：回想再现（PAST_020）")
            return next
        }
        next.search?.famRoomDocumentsRead = true
        next.log.append("翻开梵的资料——回想涌现（PAST_020，CS_EVENT_END07_00 实证）")
        return next
    }

    /// 梵房间内扉选择落定（CS_Search_FamRoomExit IF ResultIndex == 1）。
    /// backToBar=true → 开门关门音 + 回到吧台侧；false → 无事留在房间。
    /// 一夜情翌晨链接通（2026-12-12，CS_Search_FamRoomExit / CS_EVENT_090_01 实证）：
    /// 翌晨态下「バーに戻る」→ IF FamRoomMorningTalk 实证分支：置 morningTalkPending
    /// （EVE_090_040~060 晨谈三句经事件触发器排队）、清 famInRoom（@SetFamInRoom false 实证）、
    /// 解除翌晨态；非翌晨（防御路径）→ 直接切吧台场景。
    public static func famRoomExitChoice(_ state: E2EngineState, backToBar: Bool) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil else { return state }
        var next = state
        if !backToBar {
            next.log.append("还是留在这里。（まだここにいる）")
            return next
        }
        if state.search?.morningAfterOneNight == true {
            next.famInRoom = false // CS_EVENT_090_01 @SetFamInRoom false 实证（晨谈台本开头）
            next.morningTalkPending = true // IF FamRoomMorningTalk → @RunScript CS_EVENT_090_01 实证
            next.search?.scene = .bar
            next.search?.morningAfterOneNight = false
            next.search?.famRoomMemoShown = false
            next.search?.stool.seated = false
            next.log.append("推开内扉回到吧台侧——梵已经站在吧台里了。她有话要说。（EVE_090_040〜060 晨谈，CS_EVENT_090_01 实证）")
            return next
        }
        next.search?.scene = .bar
        next.search?.stool.seated = false
        next.log.append("推开内扉回到吧台侧（バーに戻る）")
        return next
    }

    /// 晨谈演出落定（CS_EVENT_090_01 末尾 @ClearFamRoomMorningTalk 实证）。
    /// UI 播完 EVE_090_MORNING 后调用，清除待决标志。
    public static func acknowledgeMorningTalk(_ state: E2EngineState) -> E2EngineState {
        guard state.morningTalkPending else { return state }
        var next = state
        next.morningTalkPending = false
        next.log.append("晨谈落幕——梵回到了日常的模样。（@ClearFamRoomMorningTalk 实证）")
        return next
    }

    /// 翌晨书き置键（CS_EVENT_090_00 / CS_Search_FamRoomMemo 实证：SYS_MEMO_130_TITLE/_TEXT）
    public static let famRoomMemoKeys = (titleKey: "SYS_MEMO_130_TITLE", textKey: "SYS_MEMO_130_TEXT")
    /// 色欲之魂解放提示键（CS_EVENT_090_00 实证：SYS_MEMO_150_TITLE/_TEXT @ShowTutorial）
    public static let lustSoulMemoKeys = (titleKey: "SYS_MEMO_150_TITLE", textKey: "SYS_MEMO_150_TEXT")

    /// 翌晨书き置き自动播检查（CS_EVENT_090_00 实证：「目覚めたら、ファムの書き置き（SYS_MEMO_130）を
    /// 自動で出す（PAF-546）…読めるのは目覚めたときの 1 回だけ」）。
    /// 幂等：翌晨态且未播过 → 置 famRoomMemoShown 并返回 memo 载荷；否则 none。
    public static func checkFamRoomMemo(_ state: E2EngineState) -> E2InteractResult {
        guard state.phase == .exploring, let search = state.search,
              search.morningAfterOneNight, !search.famRoomMemoShown else {
            return E2InteractResult(state: state, presentation: .none)
        }
        var next = state
        next.search?.famRoomMemoShown = true
        next.log.append("枕边放着梵留下的字条——「早上好，亲爱的。做了个好梦呢。」（SYS_MEMO_130 实证）")
        return E2InteractResult(state: next, presentation: .famRoomMemo(titleKey: famRoomMemoKeys.titleKey, textKey: famRoomMemoKeys.textKey))
    }

    /// 梵房间门三择落定（CS_Search_FamRoomDoor SWITCH 实证）—— 与 TS famRoomDoorChoice 逐项对齐。
    /// - comeOut「出来た」：梵出房间回吧台（@SetFamInRoom false）。PAF-654：不开战，探索继续。
    /// - notYet「まだ」：无事继续探索。
    /// - enterRoom「部屋に入る」：一夜情（@RunScript CS_EVENT_090_00）——
    ///   计数 +1（@RecordOneNight 实证）；第 3 次 → END_010 LUSSURIA（CS_EVENT_100_00 实证：
    ///   「ゲームルールの回数（3 回）」，@AchieveEnding 2 → T_ENDING_010；
    ///   @RetryFromSearchOnRetry 的 BAD END 探索续玩按移植统一 gameOver 重开口径处理，标注）；
    ///   1・2 次 → 翌晨在房间醒来（morningAfterOneNight 实证）；首次解放色欲之魂
    ///   （IF !TipAcquired(LustSoul) + SYS_MEMO_150 实证 —— 初めてのワンナイトだけ）。
    public static func famRoomDoorChoice(_ state: E2EngineState, choice: E2FamRoomDoorChoice) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil, state.famInRoom else { return state }
        var next = state

        switch choice {
        case .notYet:
            // CASE 2 实证：BAR_F_NEXTBATTLE_PHASE000_130「まだ」→ 探索続ける
            next.log.append("「还没……」门后传来含糊的声音。继续探索。（まだ —— CS_Search_FamRoomDoor CASE 2 实证）")
            return next
        case .comeOut:
            // CASE 1 实证（Redmine #858 / PAF-654）：梵出房间回吧台，不开战，探索继续
            next.famInRoom = false // @SetFamInRoom false 实证
            next.log.append("梵揉着眼睛从房间里出来了，回到了吧台内侧。（出来た —— CS_Search_FamRoomDoor CASE 1 实证）")
            return next
        case .enterRoom:
            break // 下方主链
        }

        // CASE 3 实证：部屋に入る → CS_EVENT_090_00 一夜情
        let count = state.searchMeta.oneNightCount + 1 // @RecordOneNight 实证
        let isLussuria = count >= 3 // CS_EVENT_100_00 实证：「初回到達はゲームルールの…回数（3 回）」
        if isLussuria {
            // END_010 LUSSURIA（CS_EVENT_100_00 实证链：鎖でつながれた結末 → @AchieveEnding 2
            // → @ShowEnding T_ENDING_010 → BAD END「続きから」探索续玩 —— 移植统一 gameOver 重开，标注）
            next.phase = .gameOver
            next.winner = .goddess
            next.search = nil
            next.lussuriaJustReached = true
            next.oneNightJustNow = true // 当夜演出先播（EVE_090_NIGHT 鎖絵前段），随后 EVE_100
            next.searchMeta.oneNightCount = count
            if !next.unlockedEndings.contains("T_ENDING_010") {
                next.unlockedEndings.append("T_ENDING_010")
            }
            next.log.append("醒来时，你已被锁链缚在梵的身边——第 \(count) 次入梦，再也醒不过来了。END_010 LUSSURIA（CS_EVENT_100_00 实证）")
            return next
        }

        // 1・2 次：翌晨在房间醒来（CS_EVENT_090_00 末尾实证）
        let firstTime = !state.searchMeta.lustSoulLiberated // IF !TipAcquired(LustSoul) 实证 = 首次
        next.oneNightJustNow = true
        next.lustSoulJustLiberated = firstTime
        next.search?.scene = .famRoom
        next.search?.morningAfterOneNight = true
        next.search?.famRoomMemoShown = false
        next.search?.stool.seated = false
        next.searchMeta.oneNightCount = count
        if firstTime { next.searchMeta.lustSoulLiberated = true }
        next.log.append("门在身后关上。灯暗了下去——（第 \(count) 次一夜情，CS_EVENT_090_00 实证）")
        next.log.append("翌晨，你在梵的房间里醒来。房间里只剩你一个人。")
        if firstTime {
            next.log.append("有什么东西被解放了——色欲之魂从此会在探索中出现（@MarkTipAcquired LustSoul 实证）")
        }
        return next
    }

    /// END_060 PANDORA'S BOX 正统落定（CS_EVENT_END07_01 @AchieveEnding 7 实证）。
    /// 吧台画 FEMMEART_03 确认 OK 后由 UI 调用。原作演出顺序：EVE_END07 三句 → 掴みかかり →
    /// 吐血 → T_SPECIALART_030 → 结局显示 → BAD END 成长画面（最後の @ShowGrowthScreen は戻らない）。
    /// 移植 2D 适配：EVE_END07 事件由结局触发器排队播放（winner 置 goddess —— BAD END 语义，
    /// 掴みかかり/吐血/CameraShake 依赖 3D 演出管线，用表情视频+结局画面近似，标注）。
    public static func reachPandoraEnding(_ state: E2EngineState, asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil else { return state }
        var next = state
        next.phase = .gameOver
        next.winner = .goddess
        next.search = nil
        if !next.unlockedEndings.contains(asm.endingPandora) {
            next.unlockedEndings.append(asm.endingPandora)
        }
        next.log.append("梵隔着吧台扑了过来——END_060 PANDORA'S BOX（CS_EVENT_END07_01 实证）")
        return next
    }

    // MARK: - 调查交互点

    /// 钥匙展示点的 item-get 数据（CS_Search_KeyItem_* 明文：Title/Text 为 Text_Item 表 SYS_00KEY 键）
    private static let keyDisplayInfo: [String: (titleKey: String, textKey: String)] = [
        "DA_KeyItem_Silver": ("SYS_00KEY_01_00", "SYS_00KEY_01_01"),
        "DA_KeyItem_Gold": ("SYS_00KEY_02_00", "SYS_00KEY_02_01"),
        "DA_KeyItem_GoddessFragment": ("SYS_00KEY_03_00", "SYS_00KEY_03_01"),
    ]

    /// 三联画回想事件与 TIPS memo 映射（CS_Search_Painting_* 明文）。
    /// confirmEventId：回到探索画面后出示的 FEMMEART 确认对话（原作 IF !ChallengeMode && !EndingAchieved(7) ——
    /// 本移植无挑战模式开关，仅按结局判定，标注·中置信）。
    /// triggersPandora：第 3 枚（吧台）确认 OK → CS_EVENT_END07_01 → END_060（#864/PAF-657 实证 —— 正统触发，
    /// 取代移植早期的「三联画集齐即解锁」原创替代）。
    private static let paintingInfo: [String: (memoryEventId: String, tipId: String, confirmEventId: String, triggersPandora: Bool)] = [
        "FamRoomPainting": ("PAST_000", "PaintingMemo01", "SYS_DIALOGUE_FEMMEART_01", false),
        "ToiletPainting": ("PAST_010", "PaintingMemo02", "SYS_DIALOGUE_FEMMEART_02", false),
        "BarPainting": ("PAST_020", "PaintingMemo03", "SYS_DIALOGUE_FEMMEART_03", true),
    ]

    private static func flavorText(_ pointId: String) -> String {
        switch pointId {
        case "BackDoor": return "通往后巷的门。锁得很牢，门缝里渗进一丝冷风。"
        case "BarCounterDoor": return "吧台内侧的小门。梵不在的时候紧紧关着。"
        case "ToiletDoor": return "厕所的隔间门。里面很安静。"
        default: return "……没什么特别的。"
        }
    }

    /// 调查交互点（通用入口；门/凳子/灵魂走专用函数）。与 TS inspectPoint 逐项对齐。
    public static func inspectPoint(_ state: E2EngineState, pointId: String,
                                    random: E2Random = e2SystemRandom,
                                    asm: E2Assumptions = .standard) -> E2InteractResult {
        guard let point = point(pointId), state.phase == .exploring, state.search != nil else {
            return E2InteractResult(state: state, presentation: .none)
        }
        guard pointVisible(point, state: state), pointEnabled(point, state: state, asm: asm) else {
            return E2InteractResult(state: state, presentation: .none)
        }
        let cost = effectiveCost(point, asm: asm)
        let noop = E2InteractResult(state: state, presentation: .none)

        switch point.kind {
        case .keyDisplay:
            // CS_Search_KeyItem_* 明文：调查显示名称+说明，OK 返回，不消耗次数
            guard let asset = point.keyItemAsset, let info = keyDisplayInfo[asset] else { return noop }
            var next = consumeActions(state, count: cost)
            next.log.append("查看钥匙：\(point.label)")
            return E2InteractResult(state: next, presentation: .itemGet(keyItemAsset: asset, titleKey: info.titleKey, textKey: info.textKey))

        case .bookshelf:
            // CS_Search_Tips：打开 TIPS 列表 + 翻书音
            var next = consumeActions(state, count: cost)
            next.log.append("打开桌上的书堆（TIPS 列表）")
            return E2InteractResult(state: next, presentation: .tips)

        case .painting:
            // CS_Search_Painting_* 明文：回想（PAST_xxx）+ MarkPaintingSeen + MarkTipAcquired；重复看不消耗（CS 明文）。
            // END_060 正统触发（#864/PAF-657 实证）：回到探索画面 → FEMMEART_0x 确认对话出示
            //（END_060 未到達のセーブで毎回）→ 第 3 枚（吧台）OK → CS_EVENT_END07_01。
            // 引擎层只做 seen 记录与载荷，确认/结局由 UI 驱动 confirmPaintingDialog / reachPandoraEnding。
            guard let paintingId = point.paintingId, let info = paintingInfo[paintingId] else { return noop }
            var next = state
            if !next.searchMeta.paintingsSeen.contains(paintingId) {
                next.searchMeta.paintingsSeen.append(paintingId)
            }
            let pandoraAchieved = next.unlockedEndings.contains(asm.endingPandora)
            let showConfirm = !pandoraAchieved // IF !EndingAchieved(7) 实证（99番勝負 模式本移植无 —— 标注）
            next = consumeActions(next, count: cost)
            next.log.append("凝视挂画：回想 (info.memoryEventId)")
            return E2InteractResult(state: next, presentation: .painting(
                paintingId: paintingId,
                memoryEventId: info.memoryEventId,
                tipId: info.tipId,
                confirmEventId: showConfirm ? info.confirmEventId : nil,
                triggersPandora: showConfirm && info.triggersPandora))

        case .rabbit:
            // CS_Search_Rabbit 明文：+50 硬币 + memo；不消耗次数；本次探索内防重（一周目一只的完整语义未还原，标注）
            guard let search = state.search, !search.rabbitFound else { return noop }
            var next = consumeActions(state, count: cost)
            next.coins += 50
            next.search?.rabbitFound = true
            next.searchMeta.rabbitTotalFound += 1
            next.log.append("发现兔子！+50 硬币")
            return E2InteractResult(state: next, presentation: .rabbit(coins: 50, memoKey: "SYS_BAR_DISCOVERYUSAGI"))

        case .flavor:
            var next = consumeActions(state, count: cost)
            next.log.append("调查：\(point.label)")
            return E2InteractResult(state: next, presentation: .flavor(text: flavorText(point.id)))

        case .famroomDocuments:
            // CS_Search_FamRoomDocuments 实证：「読む / やめる」两键（読む → CS_EVENT_END07_00 回想；
            // やめる → 无事返回）。黑带说明不出示（2026-11-09 FB）。选择支由 UI 驱动 famRoomDocumentsChoice。
            var next = consumeActions(state, count: cost)
            next.log.append("调查：梵的资料（読む / やめる 选择）")
            return E2InteractResult(state: next, presentation: .documentsChoice)

        case .famroomExit:
            // CS_Search_FamRoomExit 实证：「バーに戻る / まだここにいる」（EVE_090_033/036）两键。
            // END_060 的触发已不在此门（#864：移往吧台画确认）。选择支由 UI 驱动 famRoomExitChoice。
            var next = consumeActions(state, count: cost)
            next.log.append("调查：梵房间内扉（バーに戻る / まだここにいる 选择）")
            return E2InteractResult(state: next, presentation: .famRoomExitChoice)

        case .famroomDoor:
            // CS_Search_FamRoomDoor 实证：闭门期间扉越しに声をかける → 三择「出来た / まだ / 部屋に入る」
            var next = consumeActions(state, count: cost)
            next.log.append("对着梵房间的门敲了敲（三择：出来た / まだ / 部屋に入る —— CS_Search_FamRoomDoor 实证）")
            return E2InteractResult(state: next, presentation: .famRoomDoorChoice)

        default:
            return noop
        }
    }

    // MARK: - 灵魂交互与契约（CS_Search_InteractSoul/AcquireSoul/GetKey_*）

    /// 当前场景中的灵魂落点列表（UI 渲染依据）
    public static func soulsInScene(_ state: E2EngineState, scene: E2SearchScene) -> [E2SoulSpot] {
        state.search?.soulSpots.filter { $0.scene == scene } ?? []
    }

    /// 调查灵魂（InteractSoul 对应：魂のセリフ → 選択肢「契約する / やめる」）。
    /// 不消耗次数（推断·低置信：灵魂交互是核心经济行为，CS 无消耗记载）。
    public static func interactSoul(_ state: E2EngineState, soulAsset: String) -> E2InteractResult {
        guard state.phase == .exploring, let search = state.search,
              search.soulSpots.contains(where: { $0.soulAsset == soulAsset }) else {
            return E2InteractResult(state: state, presentation: .none)
        }
        return E2InteractResult(state: state, presentation: .soulOffer(soulAsset: soulAsset))
    }

    /// 契约灵魂（AcquireSoul 对应；祈祷→饮酒演出为 UI 层，钥匙魂走 GetKey 台本）。
    /// 引擎层：校验硬币 → applySoulContract 共用效果 → 落点移除。
    /// 钥匙魂 AcquireEffect.GrantKeyItems 即得钥匙（数据已证实），随后钥匙实体化在桌上展示点。
    public static func contractSoulInSearch(data: E2GameData, state: E2EngineState, soulAsset: String) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil,
              let soul = data.soulByAsset[soulAsset],
              state.search!.soulSpots.contains(where: { $0.soulAsset == soulAsset }),
              state.coins >= soul.requiredCoin else { return state }
        // reverse §25 灵魂容量（等级表 SoulCapacity 数据已证实）：持有数达容量不可再契约（推断·中置信消费点）
        let capacity = Engine2.soulCapacityForLevel(data: data, level: state.playerLevel)
        if state.ownedSouls.count >= capacity {
            var denied = state
            denied.log.append("灵魂容量已满（\(capacity)），无法契约")
            return denied
        }
        var next = Engine2.applySoulContract(data: data, state: state, soulAsset: soulAsset)
        next.search?.soulSpots.removeAll { $0.soulAsset == soulAsset }
        if soul.acquireScript?.contains("GetKey") == true {
            next.log.append("钥匙魂契约完成：\(soul.name)（GetKey 演出 —— 祈祷/饮酒/吐血/钥匙揭示）")
        } else {
            next.log.append("灵魂契约完成：\(soul.name)")
        }
        return next
    }

    // MARK: - 凳子（CS_Serach_ConfirmFinishSearch → FamTalk_Normal 适配）

    // MARK: - 「一杯つきあってよ」（CS_Search_BarDrink 实证链，PAF-447 / Redmine #704）
    //
    // 证据链（全部 CS_SourceText 一手实证）：
    //  - 触发：FamTalk_Normal 選択肢最后（BarDrinkUsed 时不再出现 —— 「探索 1 回に 1 度」）
    //  - 流程：グラス「1」→選ぶ→乾杯（CheersVoice）→飲む（DrinkVoice，度数 5=Strong 反応）
    //    →ボード両者醉意 0→1+提案ゲージ+1（仅演出）→ BarDrinkTalk（LEVEL 分段随机 1 本=2 句）
    //    → 暗転回探索（不回選択肢 —— Redmine #704 リテイク实证）
    //  - 探索次数不消耗（「探索回数は使わない」实证）
    //  - 预约下场战斗双方醉意 1・提案ゲージ 1（@UseBarDrink → @ApplyBattleStartBonus 实证）
    //  - 99番勝負差分不在本移植模式内（无 challenge mode —— 缺失降级标注）

    /// BarDrinkTalk 分组抽取（CS_Search_BarDrinkTalk 实证：LEVEL1〜4 → PHASE000〜030 分段随机 1 本）。
    /// 条件组：PHASE020_130/030_090（TipAcquired —— memo 系统未建模，排除·降级标注）；
    /// PHASE020_140（EverAcquiredKey 银钥匙 —— 按当前持有近似·中置信）。
    public static func barDrinkTalkGroupKeys(data: E2GameData, state: E2EngineState,
                                             random: E2Random = e2SystemRandom) -> (group: String, keys: [String])? {
        let phase = ["000", "010", "020", "030"][min(3, max(0, state.levelIndex))]
        let excluded: Set<String> = ["BAR_TALK_PHASE020_130", "BAR_TALK_PHASE030_090"]
        let silverGroup = "BAR_TALK_PHASE020_140"
        let groups = E2DialogueData.shared.bartalkGroups.keys
            .filter { $0.hasPrefix("BAR_TALK_PHASE\(phase)_") && !excluded.contains($0) }
            .filter { $0 != silverGroup || state.keyItems.contains("DA_KeyItem_Silver") }
            .sorted()
        guard !groups.isEmpty else { return nil }
        let idx = min(groups.count - 1, Int(Engine2.clampRoll(random) * Double(groups.count)))
        let group = groups[idx]
        return (group, E2DialogueData.shared.bartalkGroups[group] ?? [])
    }

    /// 「一杯つきあってよ」（凳子选择支第三键；仅在 !barDrinkUsed 且入座时可用）。
    /// 引擎层：标记已用 + 预约下场开局（CS 实证数值）+ 起身回探索。演出载荷为语音 key 组。
    public static func useBarDrink(data: E2GameData, state: E2EngineState,
                                   random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2InteractResult {
        guard state.phase == .exploring, let search = state.search,
              search.stool.seated, !search.stool.barDrinkUsed else {
            return E2InteractResult(state: state, presentation: .none)
        }
        let isLevel4 = state.levelIndex >= 3 // GameLevel==4（levelIndex 0-based —— LEVEL 命名 1 起）
        let battleKeys = Set(E2DialogueData.shared.entries.filter { $0.table == "battle" }.map { $0.key })
        func keys(_ prefix: String, _ suffixes: [String]) -> [String] {
            suffixes.map { "\(prefix)\($0)" }.filter { battleKeys.contains($0) }
        }
        let cheersCandidates = isLevel4
            ? keys("BATTLE_CHEERS_PHASE040_", ["020", "030"])
            : keys("BATTLE_CHEERS_PHASE000_", ["000", "010", "020"])
        let drinkCandidates = isLevel4
            ? keys("BATTLE_D-HIGH_PHASE040_", ["020", "030"])
            : keys("BATTLE_D-HIGH_PHASE000_", ["020", "030"])
        func pickOne(_ list: [String]) -> [String] {
            guard !list.isEmpty else { return [] }
            return [list[min(list.count - 1, Int(Engine2.clampRoll(random) * Double(list.count)))]]
        }
        let talk = barDrinkTalkGroupKeys(data: data, state: state, random: random)

        var next = state
        next.barDrinkReserved = E2BarDrinkReservation(
            playerAlcohol: asm.barDrinkBonusAlcohol,
            bartenderAlcohol: asm.barDrinkBonusAlcohol,
            ruleProposalGauge: asm.barDrinkBonusGauge)
        next.search?.stool.seated = false
        next.search?.stool.barDrinkUsed = true
        next.log.append("一杯つきあってよ：陪梵喝一杯（预约下场双方醉意 \(asm.barDrinkBonusAlcohol)・提案ゲージ \(asm.barDrinkBonusGauge) 开局 —— CS_Search_BarDrink 实证）")
        return E2InteractResult(state: next, presentation: .barDrink(
            cheersKeys: pickOne(cheersCandidates),
            drinkKeys: pickOne(drinkCandidates),
            talkKeys: talk?.keys ?? [],
            talkGroup: talk?.group ?? ""))
    }

    /// 坐上凳子：进入胜负选择（「勝負する / 探索を続ける」两键 + !barDrinkUsed 时「一杯つきあってよ」第三键 —— CS_Search_FamTalk_Normal 实证）
    public static func sitOnStool(_ state: E2EngineState) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil else { return state }
        var next = state
        next.search?.stool.seated = true
        next.log.append("在吧台凳上坐下。梵看了过来。")
        return next
    }

    /// 凳子选择：继续探索（离开凳子）
    public static func stoolContinueSearch(_ state: E2EngineState) -> E2EngineState {
        guard state.phase == .exploring, state.search != nil else { return state }
        var next = state
        next.search?.stool.seated = false
        next.log.append("起身继续探索")
        return next
    }

    /// 凳子选择：勝負する（StartMainGame）—— 发起下一场战斗。
    /// 胜利探索：advanceToNextBattle 关卡推进（与 leaveSoulBar 同一晋级逻辑，数据已证实）；
    /// 败北探索：同关同轮再战（梵保留 trunc×0.1 —— spec §2.9 DecreseFamAlcohol）。
    public static func stoolStartBattle(data: E2GameData, state: E2EngineState,
                                        random: E2Random = e2SystemRandom,
                                        asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .exploring, let search = state.search else { return state }
        // EVE_120 地狱之门拦截（CS_EVENT_120_00 实证：GameLevel == 3 && 鍵 2 つ → スツール会話分岐）。
        // 每次坐凳发起胜负都拦截（原作实证「鍵を持っている間は話しかけるたびにここへ来る」）；
        // 结局已达成的重复抑制依赖周目边界，本移植无周目概念 —— 不做抑制（标注·中置信）。
        if search.outcome == .win && state.levelIndex == 2
            && state.keyItems.contains(asm.keyItemSilver) && state.keyItems.contains(asm.keyItemGold) {
            var next = state
            next.hellgateChoicePending = true
            if var s = next.search {
                s.stool.seated = false
                next.search = s
            }
            next.log.append("梵欲言又止地看着你——地狱之门的选择摆在面前（EVE_120 实证链）")
            return next
        }
        var base = state
        base.search = nil
        if search.outcome == .win {
            var next = Engine2.advanceToNextBattle(data: data, state: base, random: random, asm: asm)
            next.log.append("（探索结束：从凳子发起胜负）")
            return next
        }
        // 败北再战：spec §2.9 梵保留 trunc×0.1
        let carried = (state.bartenderAlcohol * 0.1).rounded(.towardZero)
        var next = retryBattle(data: data, state: base, carried: carried, random: random, asm: asm)
        next.lastBattleLost = false
        next.log.append("（探索结束：败北再战）")
        return next
    }

    /// 内部：再战开局（与 retryAfterDefeat 同语义，但从探索路径调用）。
    /// 实现注：openBattle 的钥匙没收逻辑依赖 levelChanged —— 同关重战（同 levelIndex）天然不触发没收，
    /// 因此可直接复用 openBattle（标注·实现补充，与 TS newBattleShim 语义等价）。
    private static func retryBattle(data: E2GameData, state: E2EngineState, carried: Double,
                                    random: E2Random, asm: E2Assumptions) -> E2EngineState {
        openBattleForSearch(data: data, state: state, carried: carried, random: random, asm: asm)
    }

    /// openBattle 是 Engine2 私有实现 —— 通过内部桥接调用同关同轮重开（见 retryBattle 注释）
    private static func openBattleForSearch(data: E2GameData, state: E2EngineState, carried: Double,
                                            random: E2Random, asm: E2Assumptions) -> E2EngineState {
        Engine2.openBattleExposed(data: data, state: state, levelIndex: state.levelIndex,
                                  roundIndex: state.roundIndex, bartenderAlcohol: carried,
                                  random: random, asm: asm,
                                  logMsg: "败北再战：梵保留 \(carried == carried.rounded() ? String(Int(carried)) : String(carried)) 醉意（trunc ×0.1）")
    }

    // MARK: - 吧台门（CS_Search_DoorToBar；END05 楼梯摔死）

    /// 回吧台（厕所走廊的「回吧台」门 —— CS_Search_DoorToBar 适配）。
    ///  - 通常：消 1 次数（推断·低置信）→ 入座待胜负
    ///  - 败北超醉探索：上楼梯抽摔死 —— 未到达 50% / 到达后 5%（注释实现·低置信）
    ///    抽中 → END05 解锁 + gameOver（不再返回战斗 —— CS 明文「戻らない」）
    public static func useDoorToBar(_ state: E2EngineState,
                                    random: E2Random = e2SystemRandom,
                                    asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .exploring, let search = state.search, search.scene == .toilet else { return state }

        // END05 楼梯摔死抽选（CS_Search_DoorToBar 注释：
        // 「プレイヤーがオーバーキル負けしたとき、階段で転倒死する（END_040。未到達は 50%、到達後は 5%。確率はゲームルール）」
        // —— 游戏规则数据资产中未检索到数值字段，按注释数值实现并标注低置信）
        if search.outcome == .lose && state.lastDefeatWasOverkill {
            let reachedBefore = state.unlockedEndings.contains(asm.endingTripDeath)
            let rate = reachedBefore ? asm.tripDeathRateAfter : asm.tripDeathRateFirst
            if Engine2.clampRoll(random) < rate {
                // reverse §21 LP 消费场景（推断·低置信，asm.lpSavesFromTripDeath）：摔死免死 ——
                // 残机 >0 时扣 1 LP 免除摔死结局，正常回吧台（native 消费点未证实；DecreaseLP 无脑减 1 实证）。
                if asm.lpSavesFromTripDeath && state.lp > 0 {
                    var saved = state
                    saved.lp = state.lp - 1
                    let remainingActions = saved.search?.actionsLeft ?? 0
                    saved.search?.actionsLeft = max(0, remainingActions - 1)
                    saved.log.append("楼梯上一脚踏空——残机发动！（-1 LP，剩 \(state.lp - 1)）勉强稳住了身体")
                    return saved
                }
                var next = state
                next.phase = .gameOver
                next.winner = .goddess
                next.search = nil
                next.lastBattleLost = true
                if !reachedBefore {
                    next.unlockedEndings.append(asm.endingTripDeath)
                }
                next.log.append("楼梯上脚下一滑——END05 転倒死（抽选 \(Int((rate * 100).rounded()))% 命中）")
                return next
            }
        }

        // 通常路径：回吧台入座待胜负。次数消耗：推断·低置信定为 1
        var next = consumeActions(state, count: asm.searchCostFreePoints.contains("DoorToBar") ? 0 : 1)
        next.search?.scene = .bar
        next.search?.stool.seated = true
        next.log.append("推开吧台的门回到座位")
        return next
    }
}
