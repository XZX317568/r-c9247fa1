//
//  E2GameViewModel.swift
//  Observable state container bridging Engine2 (v2.1 pure, value-type) and SwiftUI.
//
//  Every engine call is funnelled through this view model; each applied state
//  is immediately persisted through E2SaveStore. UI-only orchestration lives
//  here too: the pending glass target for 查验/恶魔的祝福/天堂地狱/碎杯破局
//  style tricks, the undoable two-glass staging for 双杯双饮, and the
//  discard-mode selection set for 超限强制弃牌 (spec §2.6).
//

import Foundation

final class E2GameViewModel: ObservableObject {
    @Published private(set) var state: E2EngineState
    /// 打出的卡需要选目标杯时，等待玩家点杯。nil = 无待决目标。
    @Published private(set) var pendingTrickIndex: Int?
    /// 选杯阶段已点选但尚未提交/锁定的杯（双杯双饮可撤销）
    @Published private(set) var stagedGlassIds: [Int] = []
    /// 弃牌模式下玩家已点选待弃的手牌 index（spec §2.6）
    @Published private(set) var discardSelection: [Int] = []
    /// 最近一次战斗是否新开局（用于 intro 界面）
    @Published private(set) var hasRun = false
    /// spec §6.5 探索模式演出浮层状态（E2SearchPresentationOverlay 驱动）
    @Published private(set) var searchPresentationPublished: E2SearchPresentationUI = .none
    /// 梵爆杯胜利演出待播（T_PRERENDER_PUKEY_CORRIDO 合成场景 mp4）。
    /// 触发时机：BustBartender 胜利进入 continueOrLeave/tpCardChoice/discardMode 的
    /// 那个状态转移（log 出现「梵醉倒！胜利」首帧）。UI 播完或跳过调 dismissBustCutscene()。
    @Published private(set) var pendingBustCutscene: Bool = false
    /// 爆杯演出去重：同一行胜利日志只播一次（跨局/跨次胜利日志行含金额必然不同，天然区分）
    private var lastBustCutsceneLogLine: String?

    /// UI 播完/跳过爆杯演出后调用（幂等）
    func dismissBustCutscene() {
        pendingBustCutscene = false
    }

    /// 剧情事件播放协调器（UI 层驱动；触发逻辑在此 VM，队列状态机镜像 TS EventQueue）
    let eventController = E2EventPlayerController()
    private var eventQueue = E2EventQueue()
    /// 是否为冷启动首次启动（无存档）——开场事件 EVE_000 触发依据（原作 CS_EVENT_000 证据）
    private var isFirstLaunch = false
    /// 截图测试冷启动标记：跳过开场事件（保证 btnAcceptBoard 不被遮挡，CI 截图管线不受影响）
    private let skipIntroForScreenshots: Bool

    let data: E2GameData
    private let saveStore = E2SaveStore()

    init() {
        // UI 截图测试通过该环境变量要求冷启动（忽略并清除旧存档），
        // 保证 CI 截图管线每次从同一初始局面出发。
        let wipeForScreenshots = ProcessInfo.processInfo.environment["PG_WIPE_SAVE"] == "1"
        self.skipIntroForScreenshots = wipeForScreenshots
        if wipeForScreenshots {
            saveStore.clear()
        }
        let data = E2GameData.shared
        self.data = data
        if let saved = saveStore.load() {
            var restored = saved
            // 跨局结局记录是最权威的来源（存档中的列表与其合并去重）
            for ending in saveStore.loadEndings() where !restored.unlockedEndings.contains(ending) {
                restored.unlockedEndings.append(ending)
            }
            self.state = restored
            self.hasRun = true
        } else {
            self.state = Self.freshBattle(data: data, difficulty: .normal, endings: saveStore.loadEndings())
            self.isFirstLaunch = true
        }
        // 事件播完：落存档标记 + 出队下一个 + 选择支待决浮层检查（2026-12-12 结局分流）
        eventController.onFinished = { [weak self] in
            guard let self else { return }
            let finishedId = self.eventQueue.activeId
            if let id = finishedId {
                self.saveStore.markEventPlayed(id)
            }
            self.eventQueue.finishActive()
            // 一夜情晨谈落定（CS_EVENT_090_01 末尾 @ClearFamRoomMorningTalk 实证）
            if finishedId == "EVE_090_MORNING" {
                self.apply(E2SearchEngine.acknowledgeMorningTalk(self.state))
            }
            self.startNextEventIfIdle()
            // 事件队列全部播完后，若分支点仍待决则弹出选择浮层（实证顺序：
            // EVE_120 播完 → 地狱之门四键；EVE_200 播完 → 回想二择；EVE_230 播完 → 命运两键）
            if self.eventQueue.idle && self.pendingBranchOverlay == nil {
                self.updateBranchOverlay()
            }
            // 一夜情线 memo 链（2026-12-12）：当夜演出全部播完 → 首次色欲解放提示 → 翌晨书き置き
            if self.eventQueue.idle {
                self.checkOneNightMemos()
            }
        }
    }

    static func freshBattle(data: E2GameData, difficulty: E2Difficulty, endings: [String]) -> E2EngineState {
        var battle = Engine2.newBattle(data: data, difficulty: difficulty)
        battle.unlockedEndings = endings
        return battle
    }

    // MARK: - 状态应用（自动存档）

    private func apply(_ newState: E2EngineState) {
        if newState.phase != state.phase {
            // 阶段切换：清理选杯暂存/待决目标/弃牌选择
            stagedGlassIds = []
            discardSelection = []
        }
        if newState.phase != .selectTrickCard {
            pendingTrickIndex = nil
        }
        let prevPhase = state.phase
        let prevKeyItems = state.keyItems
        let prevLevelIndex = state.levelIndex
        let prevEndings = state.unlockedEndings
        state = newState
        saveStore.save(newState)
        saveStore.saveEndings(newState.unlockedEndings)
        // 梵爆杯瞬间（spec §2.10 BustBartender）：胜利日志行首次出现 → 挂起胜利演出。
        // 素材缺失时 prerenderedMovieURL 为 nil，UI 层静默降级直接 dismiss（绝不阻塞流程）。
        if let lastLog = newState.log.last, lastLog.contains("梵醉倒！胜利"),
           lastLog != lastBustCutsceneLogLine {
            lastBustCutsceneLogLine = lastLog
            pendingBustCutscene = true
        }
        // 结局分流：结局达成瞬间（unlockedEndings 增加）记录到 VM 供结算画面展示与事件触发精确分流
        if newState.unlockedEndings.count > prevEndings.count, let newEnding = newState.unlockedEndings.last {
            lastEndingReached = newEnding
            transientEndingId = newEnding
        }
        syncMediaPresentation(from: newState)
        syncEmotions(prevPhase: prevPhase, newState: newState)
        syncStoryEvents(prevPhase: prevPhase, prevKeyItems: prevKeyItems, prevLevelIndex: prevLevelIndex, newState: newState)
        // 分支点待决浮层（非事件驱动路径 —— 例：无存档恢复时直接落在待决态）
        if eventQueue.idle && !eventController.isPresenting && pendingBranchOverlay == nil {
            updateBranchOverlay()
        }
    }

    // MARK: - 剧情事件触发（置信度分级见 Engine2EventData.swift / docs/剧情事件侦察.md）

    /// 最近一次达成的结局 id（结局分流结算画面展示依据；apply 内 unlockedEndings 增长时更新）
    @Published private(set) var lastEndingReached: String?
    /// 本次转移新增的结局 id（一次性消费 —— syncStoryEvents 精确分流输入）
    private var transientEndingId: String?
    /// 分支点选择浮层（2026-12-12 结局分流：地狱之门四键 / 回想二择 / 命运两键）
    @Published private(set) var pendingBranchOverlay: E2BranchOverlay?
    /// 胜利成长画面浮层（reverse §20.4：勝利後は必ず成長画面 CS 注释实证）
    @Published private(set) var pendingGrowthOverlay: Bool = false

    /// 成长画面确认 —— dismiss 后若有分支点待决（如 LEVEL4 命运选择）再出现（对照 TS dismissGrowthReport）
    func dismissGrowth() {
        apply(Engine2.dismissGrowthReport(state: state))
        pendingGrowthOverlay = false
        updateBranchOverlay()
    }

    // MARK: - 结局分流分支点 UI（对照 TS hellgateChoice/hellRecallChoice/fateChoice —— CS 实证链）

    /// 分支点浮层待决检查：优先级 fate > recall > hellgate（互斥 —— 同时只应有一个待决）。
    /// 事件演出期间抑制（onFinished 在队列空闲时再次调用本方法）。
    func updateBranchOverlay() {
        // reverse §20.4：胜利成长画面 —— CS 注释实证「勝利後は必ず成長画面」。
        // 成长画面优先于分支点（胜利结算先于任何命运选择展示 —— 原作：戦闘→成長画面→その後）
        if state.growthReportPending, state.growthReport != nil {
            pendingGrowthOverlay = true
            return
        }
        pendingGrowthOverlay = false
        if state.fateChoicePending {
            pendingBranchOverlay = .fateChoice
        } else if state.hellRecallPending {
            // 无碎片者灵魂必崩 —— 回想播完直接结算 END_070，无二择（CS_EVENT_200_00 IF SoulEnduresRecall 实证）
            let hasFragment = state.keyItems.contains("DA_KeyItem_GoddessFragment")
            if hasFragment {
                pendingBranchOverlay = .hellRecallChoice
            } else {
                apply(Engine2.hellRecallChoice(data: data, state: state, choice: .proceed))
            }
        } else if state.hellgateChoicePending {
            pendingBranchOverlay = .hellgateChoice
        }
    }

    /// 地狱之门选择（EVE_120 实证链）。选项可见性按 CS 实证（PAF-766）：地狱关门需碎片或已达成 END_020
    var hellgateCanCloseHell: Bool {
        state.keyItems.contains("DA_KeyItem_GoddessFragment") || state.unlockedEndings.contains("T_ENDING_020")
    }

    func chooseHellgateContinue() {
        pendingBranchOverlay = nil
        apply(Engine2.hellgateChoice(data: data, state: state, choice: .continueBattle))
    }

    func chooseHellgateDoor() {
        pendingBranchOverlay = nil
        apply(Engine2.hellgateChoice(data: data, state: state, choice: .door))
    }

    func chooseHellgateCloseHell() {
        pendingBranchOverlay = nil
        apply(Engine2.hellgateChoice(data: data, state: state, choice: .closeHell))
    }

    func chooseHellgateExplore() {
        pendingBranchOverlay = nil
        apply(Engine2.hellgateChoice(data: data, state: state, choice: .explore))
    }

    /// 回想二择（EVE_220 实证）：proceed = 升 LEVEL4 / endNow = 直坠 END_070
    func chooseHellRecallProceed() {
        pendingBranchOverlay = nil
        apply(Engine2.hellRecallChoice(data: data, state: state, choice: .proceed))
    }

    func chooseHellRecallEndNow() {
        pendingBranchOverlay = nil
        apply(Engine2.hellRecallChoice(data: data, state: state, choice: .endNow))
    }

    /// 命运两键（EVE_240 实证）：seal = 封闭地狱 END_080 / continueHell = 继续地狱 END_090
    func chooseFateSeal() {
        pendingBranchOverlay = nil
        apply(Engine2.fateChoice(data: data, state: state, choice: .seal))
    }

    func chooseFateContinueHell() {
        pendingBranchOverlay = nil
        apply(Engine2.fateChoice(data: data, state: state, choice: .continueHell))
    }

    /// 引擎阶段转移 → 剧情事件入队。上下文快照含 2026-12-12 结局分流新增字段
    /// （keyItems/keysGained/fragmentJustSpat/overkillWins/待决标志/levelAdvanced —— 对照 TS EventTriggerContext）。
    private func syncStoryEvents(prevPhase: E2Phase, prevKeyItems: [String], prevLevelIndex: Int, newState: E2EngineState) {
        let played = saveStore.loadPlayedEvents()
        let playedSet = Set(played)
        var ctx = E2EventTriggerContext(
            firstLaunch: false,
            levelIndex: newState.levelIndex,
            levelWinCount: newState.levelWinCount,
            prevPhase: prevPhase.rawValue,
            nextPhase: newState.phase.rawValue,
            winner: newState.winner?.rawValue,
            played: { playedSet.contains($0) },
            endingId: nil
        )
        // endingId 精确分流：仅在本次转移中新增结局时传递（apply 内比较前后 unlockedEndings 判定；
        // 持续态的 unlockedEndings.last 会误触发旧结局重播 —— endingsGained 计算在 apply 完成）。
        // 一次性消费但有保护：选择支链（fate/recall 等）转移中 pending 未清时保留快照 —
        // hellgate closeHell 的探索内中间转移不该偷走尚未到达的 reachEnding 的触发凭据
        // （reachEnding 本身会再次写入 transientEndingId，防御性保留双保险）。
        ctx.endingId = transientEndingId
        transientEndingId = nil
        ctx.keyItems = newState.keyItems
        ctx.keysGained = newState.keyItems.filter { !prevKeyItems.contains($0) }
        ctx.fragmentJustSpat = newState.fragmentJustSpat
        ctx.overkillWins = newState.searchMeta.overkillWins
        ctx.fateChoicePending = newState.fateChoicePending
        ctx.hellgateChoicePending = newState.hellgateChoicePending
        ctx.hellRecallPending = newState.hellRecallPending
        ctx.unlockedEndings = newState.unlockedEndings
        ctx.levelAdvanced = newState.phase == .playDrinkToBoard && newState.levelIndex != prevLevelIndex
        // 一夜情线快照（2026-12-12 EVE_090/100 纵贯线 —— CS_EVENT_090/100 实证链）
        ctx.oneNightJustNow = newState.oneNightJustNow
        ctx.lustSoulJustLiberated = newState.lustSoulJustLiberated
        ctx.lussuriaJustReached = newState.lussuriaJustReached
        ctx.morningTalkPending = newState.morningTalkPending
        for id in E2EventTriggers.eventsForTransition(ctx) {
            eventQueue.enqueue(id)
        }
        startNextEventIfIdle()
    }

    /// 队列空闲时开播下一个事件；事件演出期间压低战斗对话（清空队列防遮挡）
    private func startNextEventIfIdle() {
        guard !eventController.isPresenting else { return }
        guard let id = eventQueue.next() else { return }
        guard let event = E2EventData.shared.event(id), !event.lines.isEmpty else {
            // 数据缺失：静默降级——标记已播并跳过，绝不卡死流程
            saveStore.markEventPlayed(id)
            eventQueue.finishActive()
            startNextEventIfIdle()
            return
        }
        E2DialoguePlayer.shared.clear()
        E2AudioManager.shared.stopBgm()
        eventController.start(event: event)
    }

    // MARK: - 素材呈现（立绘状态 + BGM/事件音 + 剧情语音字幕；素材缺失全部静默降级）

    /// 梵当前立绘演出状态（UI 绑定）
    @Published private(set) var goddessMood: E2GoddessMood = .standby

    // MARK: - 表情视频接入（fam-emotion-mapping.json；素材缺失时 E2GoddessView 全部降级 flipbook/emoji）

    /// 一次性表情演出指令（语义 + 代次）。generation 单调递增保证同一语义连续触发也会重播
    /// （SwiftUI onChange 只对值变化敏感）。低置信槽位不接（见 fam-emotion-mapping.json 置信度）。
    struct E2EmotionCue: Equatable {
        let semantic: String
        let generation: Int
    }

    /// 当前待播表情演出队列头（nil = 无演出，立绘回 mood 渲染）。UI 播完调 finishEmotionCue()。
    @Published private(set) var goddessEmotionCue: E2EmotionCue?
    /// 播完回调用的内部队列（支持 Cheer→Drink 连续演出）
    private var emotionQueue: [String] = []
    private var emotionGeneration = 0
    /// 表情演出触发去重：同一日志行不重触（与对话触发共用行去重风险——独立计数避免互相干扰）
    private var lastEmotionLogLine: String?
    /// 梵已消费杯数快照（强酒判定只算本 Cheer 回合新喝掉的杯，跨轮累计杯不重判）
    private var lastEmotionBartenderConsumed = 0

    /// 入队一个表情演出语义（队列空时立即开播，否则排队等前一个播完）。
    /// 素材缺失由 UI 层探测（famEmotionMovieURL 返回 nil 即静默降级，队列照样推进——绝不阻塞）。
    private func enqueueEmotion(_ semantic: String) {
        emotionQueue.append(semantic)
        if goddessEmotionCue == nil { startNextEmotion() }
    }

    private func startNextEmotion() {
        guard let next = emotionQueue.first else {
            goddessEmotionCue = nil
            return
        }
        emotionQueue.removeFirst()
        emotionGeneration += 1
        goddessEmotionCue = E2EmotionCue(semantic: next, generation: emotionGeneration)
    }

    /// UI 播完/降级跳过当前表情演出（幂等）
    func finishEmotionCue() {
        guard goddessEmotionCue != nil else { return }
        startNextEmotion()
    }

    /// 阶段转移/日志驱动的表情触发（高置信映射优先；触发时机凡无字节码证据均为推断）：
    ///  - Cheer 结算日志 → cheer 演出 + 喝酒演出连续（drink_strong=融化复原，fam 喝强酒特征，高置信）
    ///    强酒判定：梵本回合喝的任一杯酒 alcohol ≥ weakAlcoholThreshold（原作 IsFamDrinkStrong 同款口径）
    ///  - 玩家胜利（梵醉倒）→ 常规呕吐 / 超杀黑液（LEVEL4 用 PUKE_A_06 帧级实证版）
    ///  - 玩家败北 → 梵嘲笑（fam_win，低置信但语义唯一候选）
    ///  - 规则提案阶段进入 → suggest 演出
    ///  - 爆杯演出（video_005 场景版）播完 → surprise 张嘴惊讶特写（CS 爆杯注释'LEVEL3 呕吐在画面中央'
    ///    实证表情特写存在；组合=场景版全屏 + 立绘区特写延续，不与触发逻辑冲突）
    private func syncEmotions(prevPhase: E2Phase, newState: E2EngineState) {
        // 战斗重开（turnCount 归 1 且阶段回上酒）：重置杯数快照与表情队列（与对话同步同一判据）
        if newState.turnCount == 1 && newState.phase == .playDrinkToBoard && prevPhase != .playDrinkToBoard {
            lastEmotionBartenderConsumed = 0
            lastEmotionLogLine = nil
            emotionQueue.removeAll()
        }
        // Cheer 结算：cheer + drink 连续演出（同一次 Cheer 日志只触一次）
        if let lastLog = newState.log.last, lastLog != lastEmotionLogLine {
            if lastLog.contains("Cheer：梵先饮") {
                lastEmotionLogLine = lastLog
                enqueueEmotion("cheer")
                // 梵喝的酒是否含强酒（→ 融化复原演出；高置信映射 video_041/043）。
                // 只算本回合新喝掉的杯（consumed 差集），跨轮累计不重判；
                // 爆杯回合醉倒的那杯也算（consumed 标记在醉倒前已落下，仍属本回合饮用）。
                let strongThreshold: Double = 2 // asm.weakAlcoholThreshold=2（assumptions.ts 实证值）
                let consumedNow = newState.bartenderGlassIds
                    .compactMap { id in newState.glasses.first(where: { $0.id == id }) }
                    .filter { $0.consumed }
                let newlyConsumed = consumedNow.count > lastEmotionBartenderConsumed
                    ? Array(consumedNow.suffix(consumedNow.count - lastEmotionBartenderConsumed))
                    : []
                lastEmotionBartenderConsumed = consumedNow.count
                let hadStrong = newlyConsumed.contains { glass in
                    (data.drinkByAsset[glass.drinkAsset]?.alcohol ?? 0) >= strongThreshold
                }
                enqueueEmotion(hadStrong ? "drink_strong" : "drink_weak")
            } else if lastLog.contains("梵醉倒！胜利") {
                lastEmotionLogLine = lastLog
                // 超醉胜利（overkillWin 口径：≥上限+10 且 LEVEL3+）→ 黑液超杀演出
                let overkillWin = newState.levelIndex >= 2 &&
                    newState.bartenderAlcohol >= newState.bartenderLimit + 10
                if overkillWin {
                    enqueueEmotion(newState.levelIndex >= 3 ? "puke_overkill_l4" : "puke_overkill")
                } else {
                    enqueueEmotion("puke_normal")
                }
            } else if lastLog.contains("玩家醉倒，失败") {
                lastEmotionLogLine = lastLog
                enqueueEmotion("fam_win")
            } else if lastLog.contains("双双醉倒") {
                lastEmotionLogLine = lastLog
                enqueueEmotion("result_drunk")
            }
        }

        // 规则提案阶段进入 → suggest 演出（CS_SuggestChangeRules 状态字节码证据）
        if newState.phase == .ruleProposal && prevPhase != .ruleProposal {
            enqueueEmotion("suggest")
        }
    }

    /// 爆杯全屏演出播完后由 UI 调用 dismissBustCutscene 链入 —— 立绘区接 surprise 特写延续情绪
    func enqueueBustAftermathEmotion() {
        enqueueEmotion("surprise")
    }

    /// 对话触发去重：最近一次处理过的日志行（Cheer/胜利同回合不重触）
    private var lastDialogueLogLine: String?
    /// 对话触发去重：上一阶段与梵选杯数（BOTTLE / BarTalk 触发用）
    private var lastPhase: E2Phase?
    private var lastBartenderPickCount = 0
    /// BarTalk 闲谈概率（推断·低置信：无字节码证据，防刷屏取 40%）
    private let bartalkChance = 0.4

    /// 派生演出状态与音频。规则：
    ///  - 结算画面优先：胜利 WIN / 败北 PUKE
    ///  - 日志新增事件关键词驱动短暂演出（Cheer/干杯、梵诡/出牌 TRICK）
    ///  - 其余时间 STANDBY 循环
    ///  - BGM 按关卡分档与阶段切换（灵魂酒吧 searchBgm / 战斗 battleBgmByAlcohol）
    private func syncMediaPresentation(from newState: E2EngineState) {
        let level = data.levels.indices.contains(newState.levelIndex) ? data.levels[newState.levelIndex] : nil
        let audio = E2AudioManager.shared

        // --- 立绘状态 ---
        if newState.phase == .victory {
            goddessMood = .win
        } else if newState.phase == .gameOver {
            goddessMood = .puke
        } else if let lastLog = newState.log.last {
            if lastLog.contains("Cheer") {
                goddessMood = .cheers
            } else if lastLog.contains("梵诡") || lastLog.contains("女神提案") {
                goddessMood = .trick
            } else {
                goddessMood = .standby
            }
        } else {
            goddessMood = .standby
        }

        // --- 音频 ---
        if newState.phase == .soulBar || newState.phase == .exploring {
            // spec §6.5：探索为酒吧氛围 BGM（推断·低置信：原作 BGM_SearchMode 未转换，沿用灵魂酒吧分档）
            audio.updateSoulBarBgm(level: level)
        } else if newState.phase != .gameOver && newState.phase != .victory {
            audio.updateBattleBgm(level: level, bartenderAlcohol: newState.bartenderAlcohol)
        }
        if newState.phase == .gameOver || newState.phase == .victory {
            // 结算后停战歌；事件音一次性自然衰减
            audio.stopBgm()
        }

        // --- 剧情语音字幕（E2DialoguePlayer；队列排队不打断，点击快进，静音降级纯字幕）---
        syncDialogue(from: newState)
    }

    /// 剧情对话触发（触发时机凡无字节码证据均为推断，置信度见 ios_port/docs/对话系统侦察.md）：
    ///  - Cheer 结算日志行 → BATTLE_CHEERS 家族（推断·高置信：CS_Battle_Cheers 脚本在 Cheer 状态被 RunScript —— 有字节码证据脚本存在，语音选择策略为推断）
    ///  - 梵醉倒日志行 → BATTLE_WIN 家族（同上，CS_Battle_Win 证据）
    ///  - gameOver → BATTLE_DRAW/B-CONFIRM 泛家族（推断·低置信：battle 表无 LOSE 文本家族）
    ///  - 梵选杯瞬间（selectGlass 中 bartenderGlassIds 增加）→ BATTLE_BOTTLE（推断·中置信：CS_Battle_Bottle_* 脚本命名证据）
    ///  - 进入出牌阶段（回合开始）→ 40% 概率 BarTalk 醉意阶段闲谈组（推断·中置信）
    private func syncDialogue(from newState: E2EngineState) {
        let dialogue = E2DialoguePlayer.shared
        let alcohol = newState.bartenderAlcohol
        let limit = newState.bartenderLimit

        // 战斗重开（turnCount 归 1 且阶段回上酒）：清空队列与去重记忆
        if newState.turnCount == 1 && newState.phase == .playDrinkToBoard && lastPhase != nil && lastPhase != .playDrinkToBoard {
            dialogue.clear()
            lastDialogueLogLine = nil
        }

        if let lastLog = newState.log.last, lastLog != lastDialogueLogLine {
            if lastLog.contains("Cheer：梵先饮") {
                lastDialogueLogLine = lastLog
                dialogue.enqueue(dialogue.battleCue(family: "BATTLE_CHEERS", bartenderAlcohol: alcohol, bartenderLimit: limit))
            } else if lastLog.contains("梵醉倒！胜利") {
                lastDialogueLogLine = lastLog
                dialogue.enqueue(dialogue.battleCue(family: "BATTLE_WIN", bartenderAlcohol: alcohol, bartenderLimit: limit))
            } else if lastLog.contains("玩家醉倒，失败") || lastLog.contains("双双醉倒") {
                lastDialogueLogLine = lastLog
                // battle 表无 LOSE 家族文本（实测 57 个家族无 LOSE）——DRAW 家族最接近（推断·低置信）
                dialogue.enqueue(dialogue.battleCue(family: "BATTLE_DRAW", bartenderAlcohol: alcohol, bartenderLimit: limit))
            }
        }

        // 梵选杯瞬间：BOTTLE 反应（选杯阶段梵的选杯数增加）
        if newState.phase == .selectGlass && newState.bartenderGlassIds.count > lastBartenderPickCount {
            dialogue.enqueue(dialogue.battleCue(family: "BATTLE_BOTTLE", bartenderAlcohol: alcohol, bartenderLimit: limit))
        }
        lastBartenderPickCount = newState.bartenderGlassIds.count

        // 回合开始（进入出牌阶段）：概率 BarTalk 闲谈（推断——原作战斗中梵持续闲聊为氛围核心）
        if newState.phase == .selectTrickCard && lastPhase != .selectTrickCard {
            if Double.random(in: 0..<1) < bartalkChance {
                dialogue.enqueue(dialogue.bartalkCue(bartenderAlcohol: alcohol, bartenderLimit: limit))
            }
        }
        lastPhase = newState.phase

        // Bar_Femme 低语（胜败后的探索间歇台词；原作 CS_Search_FamTalk_Normal/StartFromWin/Lose 证据，
        // 本移植无探索模式 —— 映射到战斗流对应节点，触发点为推断·中置信）：
        //  - 进入灵魂酒吧（胜利后）→ BAR_F_START000_PHASE000 随机一句
        //  - 败北再战开局（gameOver → 上酒）→ BAR_F_START010_PHASE000 随机一句
        if newState.phase == .soulBar && lastPhase != .soulBar {
            dialogue.enqueue(dialogue.barFemmeCue(group: "BAR_F_START000_PHASE000"))
        }
        if lastPhase == .gameOver && newState.phase == .playDrinkToBoard {
            dialogue.enqueue(dialogue.barFemmeCue(group: "BAR_F_START010_PHASE000"))
        }
    }

    /// 玩家出牌时同步触发音效与语音字幕（在 playTrick / tapGlassForTrickTarget 的 apply 路径外显式调用）
    func playTrickSoundEffect() {
        E2AudioManager.shared.playTrickSound()
    }

    /// 玩家出牌语音字幕：技能资产 → BATTLE_TRICK 家族（命名对照，推断·高置信）
    func playTrickDialogue(skillAsset: String) {
        E2DialoguePlayer.shared.enqueue(
            E2DialoguePlayer.shared.trickCue(skillAsset: skillAsset)
        )
    }

    /// 启动/进入界面时同步一次媒体呈现（BGM 不会自动起播——引擎状态恢复没有经过 apply）
    func syncMediaPresentationOnce() {
        syncMediaPresentation(from: state)
        // 开场事件 EVE_000：无存档首次启动才触发（原作 CS_EVENT_000 为 new game 开场，高置信）。
        // 截图测试冷启动跳过（否则遮挡 btnAcceptBoard，CI 截图管线受阻——任务约束）。
        // 标题画面存续期间不触发 EVE_000 —— 由 dismissTitleScreen（点入标题）统一触发，
        // 避免开场事件在标题层下播放（任务：标题 loop 接入）。
        if isFirstLaunch && !skipIntroForScreenshots && !showsTitleScreen {
            isFirstLaunch = false
            if !saveStore.loadPlayedEvents().contains("EVE_000") {
                eventQueue.enqueue("EVE_000")
                startNextEventIfIdle()
            }
        } else if !showsTitleScreen {
            isFirstLaunch = false
        }
    }

    // MARK: - 标题画面（261207_Bacchus loop —— 原作标题循环视频素材名直证）

    /// 无存档冷启动且非截图测试时显示标题画面。截图管线（PG_WIPE_SAVE）跳过——
    /// 否则标题遮挡 btnAcceptBoard 阻断 CI（与 skipIntroForScreenshots 同约束）。
    var showsTitleScreen: Bool {
        !hasRun && !skipIntroForScreenshots
    }

    /// 点入标题 → 进入第一战局（引擎已是 freshBattle）+ 触发开场事件流。
    /// 标题 BGM（推断·低置信：原作标题曲未见 CS 证据；bgm010 为编号最前且入店曲 ——
    /// CS_EVENT_000_00 入店实证用 bgm010，标题是否同曲无证据，缺失时静默降级）。
    func dismissTitleScreen() {
        guard showsTitleScreen else { return }
        hasRun = true
        E2AudioManager.shared.playBgm(named: "bgm010")
        if !saveStore.loadPlayedEvents().contains("EVE_000") {
            eventQueue.enqueue("EVE_000")
            startNextEventIfIdle()
        }
    }

    // MARK: - 开局 / 重开

    func newGame(difficulty: E2Difficulty) {
        pendingTrickIndex = nil
        stagedGlassIds = []
        discardSelection = []
        hasRun = true
        apply(Self.freshBattle(data: data, difficulty: difficulty, endings: saveStore.loadEndings()))
    }

    /// gameOver/victory 结算画面的「重开」（全新一局）
    func restartSameDifficulty() {
        newGame(difficulty: state.difficulty)
    }

    /// gameOver 的「再战」：spec §2.9 失败再战 —— 梵保留 trunc(×0.1) 醉意
    func retryAfterDefeat() {
        apply(Engine2.retryAfterDefeat(data: data, state: state))
    }

    func wipeSave() {
        saveStore.clear()
        pendingTrickIndex = nil
        stagedGlassIds = []
        discardSelection = []
        hasRun = false
        apply(Self.freshBattle(data: data, difficulty: .normal, endings: saveStore.loadEndings()))
    }

    // MARK: - spec §2.2 上酒阶段

    func rerollBoard() {
        apply(Engine2.rerollBoard(data: data, state: state))
    }

    func acceptBoard() {
        apply(Engine2.acceptBoard(data: data, state: state))
    }

    /// 重掷费用（spec §2.2 递增：base × (rerollCount+1)，免费次数优先）
    var rerollCost: Int {
        Int(Engine2.rerollCost(data: data, state: state))
    }

    var freeRerollsRemaining: Int {
        Engine2.freeChangeCount(data: data, state: state)
    }

    // MARK: - spec §4 出卡阶段

    func trickUseError(handIndex: Int) -> String? {
        Engine2.trickUseError(data: data, state: state, handIndex: handIndex)
    }

    func skillRank(for asset: String) -> Int {
        Engine2.skillRank(data: data, skillAsset: asset, playerAlcohol: state.playerAlcohol,
                          playerLimit: playerLimit, rankUps: state.skillRankUps)
    }

    /// 出牌。有可选目标杯时进入待决状态（点杯后自动结算），否则直接执行。
    func playTrick(handIndex: Int) {
        guard trickUseError(handIndex: handIndex) == nil else { return }
        guard state.hand.indices.contains(handIndex) else { return }
        if !targetableGlasses().isEmpty {
            pendingTrickIndex = handIndex
        } else {
            let asset = state.hand[handIndex].asset
            apply(Engine2.playTrick(data: data, state: state, handIndex: handIndex))
            playTrickSoundEffect()
            playTrickDialogue(skillAsset: asset)
        }
    }

    func cancelPendingTrick() {
        pendingTrickIndex = nil
    }

    /// 查验/恶魔的祝福/天堂地狱/碎杯破局等带目标杯的卡：可点的目标杯集合
    func targetableGlasses() -> [Int] {
        state.glasses.filter { !$0.consumed }.map { $0.id }
    }

    /// 出卡阶段点杯 = 给待决的卡卡选目标
    func tapGlassForTrickTarget(_ glassId: Int) {
        guard let index = pendingTrickIndex else { return }
        guard targetableGlasses().contains(glassId) else { return }
        guard state.hand.indices.contains(index) else { return }
        let asset = state.hand[index].asset
        pendingTrickIndex = nil
        apply(Engine2.playTrick(data: data, state: state, handIndex: index, targetGlassId: glassId))
        playTrickSoundEffect()
        playTrickDialogue(skillAsset: asset)
    }

    func passTrick() {
        pendingTrickIndex = nil
        apply(Engine2.passTrick(data: data, state: state))
    }

    /// 诡计税：每用一张主动卡的硬币消耗（与引擎口径一致）
    var trickTaxPerCard: Int {
        state.modifiers.trickTax ? Int(10.0 * state.modifiers.magnitude) : 0
    }

    // MARK: - spec §2.1 ping-pong 选杯阶段

    /// 轮到玩家出手（waitingOn 驱动，spec §2.1）
    var isPlayerPickTurn: Bool {
        state.phase == .selectGlass && state.waitingOn == .player
    }

    var playerPicksNeeded: Int {
        Engine2.playerPickQuota(state: state)
    }

    /// 选杯阶段点杯：单杯直接提交（引擎 ping-pong 自动推进梵）；
    /// 双杯双饮在本地暂存（可撤销），「确认 2 杯」后逐杯提交。
    func tapGlassForSelection(_ glassId: Int) {
        guard isPlayerPickTurn else { return }
        guard playerPicksNeeded > 0 else { return } // 碎杯破局配额 0：引擎自动锁定
        guard let glass = state.glasses.first(where: { $0.id == glassId }), !glass.consumed else { return }
        guard !state.bartenderGlassIds.contains(glassId) else { return }
        if stagedGlassIds.contains(glassId) {
            stagedGlassIds.removeAll { $0 == glassId }
            return
        }
        guard stagedGlassIds.count < playerPicksNeeded else { return }
        if playerPicksNeeded == 1 {
            // 单杯直接提交（引擎立即 ping-pong 推进）
            apply(Engine2.selectGlass(data: data, state: state, glassId: glassId))
        } else {
            stagedGlassIds.append(glassId)
        }
    }

    /// 双杯双饮：确认提交暂存的两杯（引擎逐杯 ping-pong，梵的中间穿插选择由引擎自动处理）
    func confirmStagedGlasses() {
        guard stagedGlassIds.count >= playerPicksNeeded else { return }
        var next = state
        for id in stagedGlassIds {
            if next.phase == .selectGlass && next.waitingOn == .player {
                next = Engine2.selectGlass(data: data, state: next, glassId: id)
            }
        }
        stagedGlassIds = []
        apply(next)
    }

    func clearStagedGlasses() {
        stagedGlassIds = []
    }

    // MARK: - spec §2.6 超限弃牌

    /// 弃牌需要弃掉的数量
    var discardNeededCount: Int {
        max(0, state.hand.count - handLimit)
    }

    /// 点选手牌加入/移出弃牌选择集
    func toggleDiscardSelection(_ handIndex: Int) {
        guard state.phase == .discardMode else { return }
        if discardSelection.contains(handIndex) {
            discardSelection.removeAll { $0 == handIndex }
        } else if discardSelection.count < discardNeededCount {
            discardSelection.append(handIndex)
        }
    }

    /// 确认弃牌（spec §2.6 EnterDiscardMode → OnDiscardConfirmed）
    func confirmDiscard() {
        guard state.phase == .discardMode else { return }
        guard !discardSelection.isEmpty else { return }
        apply(Engine2.discardCards(data: data, state: state, indexes: discardSelection))
    }

    // MARK: - spec §2.7 规则提案（Accept/付费 Change 两键）

    func acceptRuleProposal() {
        apply(Engine2.acceptRuleProposal(data: data, state: state))
    }

    func changeRuleProposal() {
        apply(Engine2.changeRuleProposal(data: data, state: state))
    }

    /// 换规则费用（reverse §15：提案条目自带 ChangeCost × 乘区）
    var famRuleChangeCost: Int {
        Int(Engine2.famRuleChangeCost(data: data, state: state))
    }

    var canAffordRuleChange: Bool {
        state.coins >= famRuleChangeCost
    }

    // MARK: - spec §2.8 TP 3 选 1

    func chooseTpCard(_ index: Int) {
        apply(Engine2.chooseTpCard(data: data, state: state, index: index))
    }

    // MARK: - spec §8 继续/离开 与 §6 灵魂酒吧

    func chooseContinue() {
        apply(Engine2.chooseContinue(data: data, state: state))
    }

    func chooseLeave() {
        apply(Engine2.chooseLeave(data: data, state: state))
    }

    func contractSoul(_ asset: String) {
        apply(Engine2.contractSoul(data: data, state: state, soulAsset: asset))
        // CS_Search_AcquireSoul 祈祷演出：灵魂酒吧契约同样播 prayer_soul（keyed 缺失静默跳过）
        if E2MediaLoader.shared.prerenderedMovieURL(semantic: E2CutsceneVideo.prayerSoul.semantic) != nil {
            searchPresentationPublished = .soulPrayerVideo
        }
    }

    func leaveSoulBar() {
        apply(Engine2.leaveSoulBar(data: data, state: state))
    }

    // MARK: - 展示辅助

    var playerLimit: Double {
        Engine2.playerLimit(data: data, state: state)
    }

    var handLimit: Int {
        Engine2.handLimit(data: data, state: state)
    }

    /// 先手展示文案（spec §2.1 骰子）
    var diceCaption: String {
        "骰子 \(state.diceRoll) · \(state.roundStarter == .player ? "你先手" : "梵先手")"
    }

    func drink(_ asset: String) -> E2DrinkDef? {
        data.drinkByAsset[asset]
    }

    func skill(_ asset: String) -> E2PlayerSkillDef? {
        data.playerSkillByAsset[asset]
    }

    func rule(_ asset: String) -> E2FamRuleDef? {
        data.famRuleByAsset[asset]
    }

    func soul(_ asset: String) -> E2SoulDef? {
        data.soulByAsset[asset]
    }

    static func formatNumber(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    /// 结局中文标题（沿用 v1 GameData.endingThumbnails）
    static func endingTitle(_ id: String) -> String {
        GameData.endingThumbnails.first(where: { $0.id == id })?.title ?? id
    }

    /// 最近的日志（新条目在后）
    func recentLog(_ count: Int = 3) -> [String] {
        Array(state.log.suffix(count))
    }
}

// MARK: - spec §6.5 探索模式 UI 接线

extension E2GameViewModel {

    var searchPresentation: E2SearchPresentationUI { searchPresentationPublished }

    /// 场景导航（自由移动，不耗次数 —— 推断）
    func searchMoveTo(_ scene: E2SearchScene) {
        guard state.phase == .exploring else { return }
        apply(E2SearchEngine.moveToScene(state, scene: scene))
    }

    /// 通用热点调查（消费次数由引擎内 effectiveCost 控制）
    // MARK: - 探索 BGM 细分（CS 实证：Redmine #758/#881 / PAF-554/#673）
    //
    //  探索氛围 = 关卡 searchBgm（数据已证实：L1 bgm070/L2 bgm080/L3 bgm090/L4 bgm100/L5 bgm140；
    //   CS_Search_DoorToBar 实证回吧台再入 bgm070 —— searchBgm 与 070 同族互证）。
    //  凳子面谈中（選択肢を出している間）= bgm150_2（LEVEL1-3）/ bgm180（LEVEL4）/ bgm120（99番 ——
    //   无 challenge mode 不可达）—— CS_Search_FamTalk_Normal 实证 SWITCH。
    //  挂画回想中 = bgm160（「絵画の回想はすべて bgm160」Redmine #881 实证），结束回探索氛围。

    /// 凳子面谈 BGM（CS_Search_FamTalk_Normal 实证）
    private func famTalkBgmName(for state: E2EngineState) -> String {
        state.levelIndex >= 3 ? "bgm180" : "bgm150_2"
    }

    /// 当前关卡的探索氛围 BGM（searchBgm 数据字段，素材缺失静默降级由 playBgm 内部处理）
    private func playSearchAmbientBgm() {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : nil
        E2AudioManager.shared.updateSoulBarBgm(level: level)
    }

    /// 当前关卡的 searchBgm 曲名（回想浮层恢复氛围用 —— CS Redmine #881 实证流）
    var currentLevelSearchBgm: String? {
        data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex].searchBgm : nil
    }

    func searchInspectPoint(_ pointId: String) {
        guard state.phase == .exploring else { return }
        let asm = E2Assumptions()
        // 凳子是特殊入口（胜负选择面板）——不走通用 inspect
        if pointId == "Stool" {
            apply(E2SearchEngine.sitOnStool(state))
            // CS_Search_FamTalk_Normal 实证：選択肢を出している間 bgm150_2/bgm180（試合開始で自動外れ）
            E2AudioManager.shared.playBgm(named: famTalkBgmName(for: state))
            return
        }
        // 场景切换门（原作门改动线，非 DoorToBar 专用）——推断·低置信
        switch pointId {
        case "DoorToToilet":
            apply(E2SearchEngine.moveToScene(state, scene: .toilet))
            return
        case "DoorToBar":
            // END05 抽选在引擎内（败北超醉资格）；抽中/未抽中都过场楼梯视频——
            // CS_Search_DoorToBar：回吧台必经楼梯间（T_PRERENDER_TOILET_STAIRS[_DEATH]）。
            // 时序简化标注：原作在楼梯行进中插入环境演出（Wait 0.2/2.9 节奏细节），
            // 这里只保留主序列「视频 → 落定」，细节演出未还原。
            let before = state
            apply(E2SearchEngine.useDoorToBar(state))
            if state.phase == .gameOver && before.phase == .exploring {
                // END05 摔死：9s 坠落视频（素材缺失静默跳过直接进结算）
                searchPresentationPublished = .stairsVideo(death: true)
            } else if state.phase == .exploring && state.search?.stool.seated == true && before.search?.stool.seated != true {
                searchPresentationPublished = .stairsVideo(death: false)
                // 回吧台入座 = FamTalk 面谈 BGM（CS 实证：WarpPlayer 后 CS_Serach_ConfirmFinishSearch → FamTalk_Normal）
                E2AudioManager.shared.playBgm(named: famTalkBgmName(for: state))
            }
            return
        default:
            break
        }
        let result = E2SearchEngine.inspectPoint(state, pointId: pointId, random: e2SystemRandom, asm: asm)
        apply(result.state)
        switch result.presentation {
        case .itemGet(let keyItemAsset, let titleKey, let textKey):
            searchPresentationPublished = .itemGet(keyItemAsset: keyItemAsset, titleKey: titleKey, textKey: textKey)
        case .tips:
            searchPresentationPublished = .tips
        case .painting(let paintingId, let memoryEventId, let tipId, let confirmEventId, let triggersPandora):
            searchPresentationPublished = .painting(paintingId: paintingId, memoryEventId: memoryEventId, tipId: tipId, confirmEventId: confirmEventId, triggersPandora: triggersPandora)
        case .documentsChoice:
            searchPresentationPublished = .documentsChoice
        case .famRoomExitChoice:
            searchPresentationPublished = .famRoomExitChoice
        case .famRoomDoorChoice:
            searchPresentationPublished = .famRoomDoorChoice
        case .rabbit(let coins, let memoKey):
            searchPresentationPublished = .rabbit(coins: coins, memoKey: memoKey)
        case .flavor(let text):
            searchPresentationPublished = .flavor(text: text)
        case .soulOffer(let soulAsset):
            searchPresentationPublished = .soulOffer(soulAsset: soulAsset)
        case .none, .stoolChoice, .barDrink, .famRoomMemo, .lustSoulMemo:
            // barDrink 不经过通用 inspect（useBarDrink 专用入口 —— searchBarDrink）；
            // memo 系载荷由 checkOneNightMemos/checkFamRoomMemo 专用通道出示，不经通用 inspect
            break
        }
    }

    /// 调查灵魂光点 → 契约选择浮层
    func searchInteractSoul(_ soulAsset: String) {
        guard state.phase == .exploring else { return }
        let result = E2SearchEngine.interactSoul(state, soulAsset: soulAsset)
        if case .soulOffer(let asset) = result.presentation {
            searchPresentationPublished = .soulOffer(soulAsset: asset)
        }
    }

    /// 契约灵魂（探索内）——钥匙魂走契约演出链（祈祷→钥匙揭示），普通魂直接应用
    func searchContractSoul(_ soulAsset: String) {
        guard state.phase == .exploring else { return }
        guard let soul = data.soulByAsset[soulAsset] else { return }
        let isKeySoul = soul.acquireScript?.contains("GetKey") == true
        let next = E2SearchEngine.contractSoulInSearch(data: data, state: state, soulAsset: soulAsset)
        guard next.ownedSouls != state.ownedSouls || next.keyItems != state.keyItems else {
            // 契约失败（硬币不足等）——关浮层
            searchPresentationPublished = .none
            return
        }
        apply(next)
        if isKeySoul {
            // CS_Search_GetKey 台本：先祈祷视频（video_083 银 / video_084 金，高置信映射），
            // 播完进 keyAcquire 演出链（钥匙揭示）。素材缺失时该 case 立即自行跳过。
            searchPresentationPublished = .keyPrayerVideo(soulAsset: soulAsset)
        } else {
            // CS_Search_AcquireSoul：普通魂也有祈祷演出（T_PLAYER_PRAY_SOUL_A → video_079）。
            // video_079 全程绿幕，未烘焙 keyed 版时直接不播（静默收尾）。
            searchPresentationPublished = .soulPrayerVideo
        }
    }

    /// 钥匙魂祈祷视频播完 → 进钥匙揭示浮层
    func searchFinishPrayerVideo(soulAsset: String) {
        guard case .keyPrayerVideo = searchPresentationPublished else { return }
        searchPresentationPublished = .keyAcquire(soulAsset: soulAsset)
    }

    /// 钥匙演出链收尾：展示 item-get 浮层（真实 T_KEY 图 —— 用户决策）
    func searchFinishKeyAcquire() {
        guard case .keyAcquire = searchPresentationPublished else { return }
        // 已获得的钥匙进 item-get（最新一把）
        if let newestKey = state.keyItems.last {
            let infoMap: [String: (String, String)] = [
                "DA_KeyItem_Silver": ("SYS_00KEY_01_00", "SYS_00KEY_01_01"),
                "DA_KeyItem_Gold": ("SYS_00KEY_02_00", "SYS_00KEY_02_01"),
                "DA_KeyItem_GoddessFragment": ("SYS_00KEY_03_00", "SYS_00KEY_03_01"),
            ]
            let info = infoMap[newestKey] ?? ("SYS_00KEY_01_00", "SYS_00KEY_01_01")
            searchPresentationPublished = .itemGet(keyItemAsset: newestKey, titleKey: info.0, textKey: info.1)
        } else {
            searchPresentationPublished = .none
        }
    }

    /// 关闭演出浮层。
    /// 挂画回想关闭 = 「探索に戻った」时点（CS 实证）：若载荷带 FEMMEART 确认则续出示确认对话（END_060 未達なら毎回）。
    func searchDismissPresentation() {
        if case .painting(_, _, _, let confirmEventId, let triggersPandora) = searchPresentationPublished,
           let confirmEventId {
            searchPresentationPublished = .paintingConfirm(confirmEventId: confirmEventId, triggersPandora: triggersPandora)
            return
        }
        // 一夜情 memo 链（CS_EVENT_090_00 实证时序）：色欲解放提示关闭 → 续翌晨书き置き
        let wasOneNightMemo: Bool
        if case .lustSoulMemo = searchPresentationPublished { wasOneNightMemo = true }
        else if case .famRoomMemo = searchPresentationPublished { wasOneNightMemo = true }
        else { wasOneNightMemo = false }
        searchPresentationPublished = .none
        if wasOneNightMemo { checkOneNightMemos() }
    }

    /// FEMMEART 确认对话 OK 落定（CS_Search_Painting_Bar：OK → CS_EVENT_END07_01 实证）。
    /// 第 3 枚（吧台）triggersPandora=true → END_060 正统达成（EVE_END07 由结局触发器排队播放）。
    /// 前两枚 OK 仅关闭对话（原作仅 TIPS memo 记录 —— MarkTipAcquired 已在调查时计入载荷，TIPS 列表纵贯线外仅记录）。
    func searchConfirmPaintingDialog() {
        guard case .paintingConfirm(_, let triggersPandora) = searchPresentationPublished else { return }
        searchPresentationPublished = .none
        if triggersPandora {
            apply(E2SearchEngine.reachPandoraEnding(state))
        }
    }

    /// 梵房间资料「読む / やめる」落定（CS_Search_FamRoomDocuments 实证）。
    /// 読む → famRoomDocumentsRead 旗标 + PAST_020 回想浮层（END07_00：文本 PAST_020 + T_SPECIALART_000 ——
    /// 视频资产未转换，漫画帧/表情近似，标注）。
    func searchFamRoomDocumentsChoice(read: Bool) {
        guard state.phase == .exploring else { return }
        searchPresentationPublished = .none
        apply(E2SearchEngine.famRoomDocumentsChoice(state, read: read))
        if read {
            searchPresentationPublished = .documentsRecall(memoryEventId: "PAST_020")
        }
    }

    /// 梵房间内扉「バーに戻る / まだここにいる」落定（CS_Search_FamRoomExit 实证）
    func searchFamRoomExitChoice(backToBar: Bool) {
        guard state.phase == .exploring else { return }
        searchPresentationPublished = .none
        apply(E2SearchEngine.famRoomExitChoice(state, backToBar: backToBar))
    }

    // MARK: - 一夜情线（2026-12-12 EVE_090/100 纵贯线 —— CS_EVENT_090/100 + CS_Search_FamRoomDoor/Memo/Exit 实证链）

    /// 梵房间门三择落定（CS_Search_FamRoomDoor SWITCH 实证）。
    /// enterRoom 后事件触发器排队 EVE_090_NIGHT（首次 + EVE_090_LUST）—— 当夜演出播完
    /// 由 onFinished 钩子接 memo 链（checkOneNightMemos）。
    func searchFamRoomDoorChoice(_ choice: E2FamRoomDoorChoice) {
        guard state.phase == .exploring else { return }
        searchPresentationPublished = .none
        apply(E2SearchEngine.famRoomDoorChoice(state, choice: choice))
    }

    /// 一夜情 memo 链检查（CS_EVENT_090_00/PAF-546 实证时序）：
    ///  1. 首次色欲解放提示（SYS_MEMO_150 —— 当夜 035 句演出后、翌晨醒来前）；
    ///  2. 翌晨书き置き自动播（SYS_MEMO_130 ——「読めるのは目覚めたときの 1 回だけ」）。
    /// 事件队列空闲才出示（不遮挡当夜演出）；幂等——lustSoulJustLiberated 消费即清，
    /// famRoomMemoShown 引擎侧幂等。存档恢复落在翌晨态时同样经此钩子弹出（探索画面 onAppear 调用）。
    func checkOneNightMemos() {
        guard state.phase == .exploring, state.search?.morningAfterOneNight == true else { return }
        guard eventQueue.idle, !eventController.isPresenting, searchPresentationPublished == .none else { return }
        // 1. 色欲解放提示（SYS_MEMO_150 实证 —— 初めてのワンナイトだけ）
        if state.lustSoulJustLiberated {
            var consumed = state
            consumed.lustSoulJustLiberated = false // transient 演出输入消费即清（防存档恢复重播）
            apply(consumed)
            searchPresentationPublished = .lustSoulMemo(
                titleKey: E2SearchEngine.lustSoulMemoKeys.titleKey,
                textKey: E2SearchEngine.lustSoulMemoKeys.textKey)
            return
        }
        // 2. 书き置き自动播（幂等在引擎层 —— famRoomMemoShown）
        let result = E2SearchEngine.checkFamRoomMemo(state)
        if case .famRoomMemo(let titleKey, let textKey) = result.presentation {
            apply(result.state)
            searchPresentationPublished = .famRoomMemo(titleKey: titleKey, textKey: textKey)
        }
    }

    /// 凳子胜负：发起战斗（胜推进/败再战，引擎内分派）
    func searchStoolBattle() {
        guard state.phase == .exploring else { return }
        searchPresentationPublished = .none
        apply(E2SearchEngine.stoolStartBattle(data: data, state: state, random: e2SystemRandom, asm: E2Assumptions()))
    }

    /// 「一杯つきあってよ」（CS_Search_BarDrink 实证链：引擎预约下场开局 + UI 演出序列）
    func searchBarDrink() {
        guard state.phase == .exploring else { return }
        let result = E2SearchEngine.useBarDrink(data: data, state: state, random: e2SystemRandom, asm: E2Assumptions())
        guard case .barDrink(let cheersKeys, let drinkKeys, let talkKeys, let talkGroup) = result.presentation else { return }
        apply(result.state)
        // CS 实证：「一杯つきあってよ」分岐も先に外して探索の曲へ戻し
        playSearchAmbientBgm()
        searchPresentationPublished = .barDrink(cheersKeys: cheersKeys, drinkKeys: drinkKeys, talkKeys: talkKeys, talkGroup: talkGroup)
    }

    /// 起身继续探索（CS 实证：先外して探索の曲へ戻し —— FamTalk BGM → searchBgm）
    func searchStoolContinue() {
        guard state.phase == .exploring else { return }
        apply(E2SearchEngine.stoolContinueSearch(state))
        playSearchAmbientBgm()
    }
}

// MARK: - 结局分流分支浮层类型（对照 TS 结局分流设计 —— docs/剧情事件侦察.md）

/// 分支点选择浮层（2026-12-12 结局分流）：
///  - hellgateChoice：EVE_120 地狱之门四键（続きがしたい / 扉を開けたい / 地獄を閉じたい / 探索を続ける —— CS_EVENT_120_00 实证）
///  - hellRecallChoice：EVE_220 回想二择（原作 CASE ResultIndex == 2 → END08 实证）
///  - fateChoice：EVE_240 命运两键（封闭地狱 END_080 / 继续地狱 END_090 —— CS_EVENT_230/240 实证）
public enum E2BranchOverlay {
    case hellgateChoice
    case hellRecallChoice
    case fateChoice
}
