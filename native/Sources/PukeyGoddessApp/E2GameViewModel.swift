//
//  E2GameViewModel.swift
//  Observable state container bridging Engine2 (pure, value-type) and SwiftUI.
//
//  Every engine call is funnelled through this view model; each applied state
//  is immediately persisted through E2SaveStore. UI-only orchestration lives
//  here too: the pending glass target for 查验/恶魔的祝福/天堂地狱/碎杯破局
//  style tricks (the engine's playTrick takes an optional targetGlassId, and
//  in practice the player should always be able to aim) and the undoable
//  two-glass selection for 双杯双饮.
//

import Foundation

final class E2GameViewModel: ObservableObject {
    @Published private(set) var state: E2EngineState
    /// 打出的卡需要选目标杯时，等待玩家点杯。nil = 无待决目标。
    @Published private(set) var pendingTrickIndex: Int?
    /// 选杯阶段已点选但尚未提交/锁定的杯（双杯双饮可撤销）
    @Published private(set) var stagedGlassIds: [Int] = []
    /// 最近一次战斗是否新开局（用于 intro 界面）
    @Published private(set) var hasRun = false

    let data: E2GameData
    private let saveStore = E2SaveStore()

    init() {
        // UI 截图测试通过该环境变量要求冷启动（忽略并清除旧存档），
        // 保证 CI 截图管线每次从同一初始局面出发。
        if ProcessInfo.processInfo.environment["PG_WIPE_SAVE"] == "1" {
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
        }
    }

    static func freshBattle(data: E2GameData, difficulty: E2Difficulty, endings: [String]) -> E2EngineState {
        var battle = Engine2.newBattle(data: data, difficulty: difficulty)
        battle.unlockedEndings = endings
        return battle
    }

    // MARK: - 状态应用（自动存档）

    private func apply(_ newState: E2EngineState) {
        withMutationCleanup(newState)
    }

    private func withMutationCleanup(_ newState: E2EngineState) {
        if newState.phase != state.phase {
            // 阶段切换：清理选杯暂存与待决目标
            stagedGlassIds = []
        }
        if newState.phase != .selectTrickCard {
            pendingTrickIndex = nil
        }
        state = newState
        saveStore.save(newState)
        saveStore.saveEndings(newState.unlockedEndings)
    }

    // MARK: - 开局 / 重开

    func newGame(difficulty: E2Difficulty) {
        pendingTrickIndex = nil
        stagedGlassIds = []
        hasRun = true
        apply(Self.freshBattle(data: data, difficulty: difficulty, endings: saveStore.loadEndings()))
    }

    /// gameOver/victory 结算画面的「再来一局」
    func restartSameDifficulty() {
        newGame(difficulty: state.difficulty)
    }

    func wipeSave() {
        saveStore.clear()
        pendingTrickIndex = nil
        stagedGlassIds = []
        hasRun = false
        apply(Self.freshBattle(data: data, difficulty: .normal, endings: saveStore.loadEndings()))
    }

    // MARK: - spec §2.1 上酒阶段

    func rerollBoard() {
        apply(Engine2.rerollBoard(data: data, state: state))
    }

    func acceptBoard() {
        apply(Engine2.acceptBoard(data: data, state: state))
    }

    var rerollCost: Int {
        let free = Engine2.freeChangeCount(data: data, state: state) > 0
        if free { return 0 }
        return Int(Engine2.rerollCost(data: data, state: state) * state.modifiers.magnitude)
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
        if !targetableGlasses().isEmpty {
            pendingTrickIndex = handIndex
        } else {
            apply(Engine2.playTrick(data: data, state: state, handIndex: handIndex))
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
        pendingTrickIndex = nil
        apply(Engine2.playTrick(data: data, state: state, handIndex: index, targetGlassId: glassId))
    }

    func passTrick() {
        pendingTrickIndex = nil
        apply(Engine2.passTrick(data: data, state: state))
    }

    /// 诡计税：每用一张主动卡的硬币消耗（与引擎口径一致）
    var trickTaxPerCard: Int {
        state.modifiers.trickTax ? Int(10.0 * state.modifiers.magnitude) : 0
    }

    // MARK: - spec §2.4 选杯阶段

    var playerPicksNeeded: Int {
        state.pendingTrick.doubleDrink ? 2 : 1
    }

    /// 选杯阶段点杯：进入暂存（可撤销），满足数量后由 confirmStagedGlasses 提交。
    /// 引擎 selectGlass 在凑满数量时立即锁定，所以双杯场景必须本地暂存。
    /// 引擎本身不拦截梵已锁定的杯，此处与原作一致禁止点选。
    func tapGlassForSelection(_ glassId: Int) {
        guard state.phase == .selectGlassPlayer else { return }
        guard let glass = state.glasses.first(where: { $0.id == glassId }), !glass.consumed else { return }
        guard !state.bartenderGlassIds.contains(glassId) else { return }
        if state.pendingTrick.skipPlayerSelect {
            // 碎杯破局：点杯无意义，由「跳过选杯」按钮推进
            return
        }
        if stagedGlassIds.contains(glassId) {
            stagedGlassIds.removeAll { $0 == glassId }
            return
        }
        guard stagedGlassIds.count < playerPicksNeeded else { return }
        if playerPicksNeeded == 1 {
            // 单杯直接提交（引擎立即锁定）
            apply(Engine2.selectGlass(data: data, state: state, glassId: glassId))
        } else {
            stagedGlassIds.append(glassId)
        }
    }

    /// 双杯双饮：确认提交暂存的两杯
    func confirmStagedGlasses() {
        guard stagedGlassIds.count >= playerPicksNeeded else { return }
        var next = state
        for id in stagedGlassIds {
            next = Engine2.selectGlass(data: data, state: next, glassId: id)
        }
        stagedGlassIds = []
        apply(next)
    }

    func clearStagedGlasses() {
        stagedGlassIds = []
    }

    func confirmSkipSelect() {
        apply(Engine2.confirmSkipSelect(data: data, state: state))
    }

    // MARK: - spec §2.7/2.8 揭晓与抽卡推进

    /// cheer 之后的「继续」按钮：当前状态已进入 drawCard / gameOver /
    /// continueOrLeave 之一（引擎在锁定选杯时一次性结算）。
    /// drawCard 阶段点「继续」调 advanceAfterDraw → 规则提案。
    func advanceAfterDraw() {
        apply(Engine2.advanceAfterDraw(data: data, state: state))
    }

    // MARK: - spec §2.9 规则提案

    func acceptRuleProposal() {
        apply(Engine2.acceptRuleProposal(data: data, state: state))
    }

    func rejectRuleProposal() {
        apply(Engine2.rejectRuleProposal(data: data, state: state))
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
