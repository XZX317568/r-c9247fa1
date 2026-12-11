//
//  Engine2.swift
//  GameCore2 — 1:1 port of src/engine2/engine.ts.
//
//  Pure functions, injected randomness (E2Random closure returning [0, 1)),
//  value-type state — same style as the v1 GameEngine port.
//  Line-by-line correspondence with docs/engine-v2-spec.md:
//  spec §2 回合循环 / §3 牌桌 / §4 酒诡卡 / §5 女神规则 / §6 灵魂 / §7 经济 / §8 胜负
//
//  Numeric note: TS `number` arithmetic is Double here. Coins/counts are Int;
//  conversions happen at the exact spots TS mixes them (tax/cost/reward are
//  integral in practice, so rounding is lossless).
//

import Foundation

public enum Engine2 {

    // MARK: - 随机辅助（与 game.ts 同风格）

    public static func clampRoll(_ random: E2Random) -> Double {
        let r = random()
        guard r.isFinite else { return 0 }
        return min(max(r, 0), 1 - Double.ulpOfOne)
    }

    public static func pickWeighted<T>(_ items: [(item: T, weight: Double)], random: E2Random) -> T {
        let total = items.reduce(0.0) { $0 + max(0, $1.weight) }
        if total <= 0, let first = items.first { return first.item }
        var roll = clampRoll(random) * total
        for entry in items {
            roll -= max(0, entry.weight)
            if roll < 0 { return entry.item }
        }
        return items[items.count - 1].item
    }

    public static func pickRandom<T>(_ items: [T], random: E2Random) -> T {
        items[Int(clampRoll(random) * Double(items.count))]
    }

    static func shuffleInPlace<T>(_ arr: inout [T], random: E2Random) {
        if arr.count > 1 {
            for i in stride(from: arr.count - 1, through: 1, by: -1) {
                let j = Int(clampRoll(random) * Double(i + 1))
                arr.swapAt(i, j)
            }
        }
    }

    // MARK: - 通用查询

    /// spec §1: 困难模式女神上限 ×1.5（数据已证实）
    public static func computeBartenderLimit(data: E2GameData, levelIndex: Int, roundIndex: Int, difficulty: E2Difficulty) -> Double {
        let level = data.levels.indices.contains(levelIndex) ? data.levels[levelIndex] : data.levels[0]
        let idx = min(roundIndex, level.rounds.count - 1)
        let round = level.rounds.indices.contains(idx) ? level.rounds[idx] : level.rounds.first
        let base = round?.famAlcoholMax ?? 6
        return difficulty == .hard ? (base * data.hardFamAlcoholMultiplier).rounded() : base
    }

    /// spec §7: 重掷费用（数据已证实；A1 L1 免费，L5 round11+ 覆写 60）
    public static func rerollCost(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let idx = min(state.roundIndex, level.rounds.count - 1)
        let round = level.rounds.indices.contains(idx) ? level.rounds[idx] : nil
        if let round, round.rerollCostBaseOverride > 0 { return round.rerollCostBaseOverride }
        return level.rerollCostBase ?? asm.a1_level1RerollCost
    }

    /// spec §4 (A9): rank 由醉意阈值判定。呕吐之舌为 OffsetFromAlcoholMax（数据已证实）
    public static func skillRank(data: E2GameData, skillAsset: String, playerAlcohol: Double,
                                 playerLimit: Double, rankUps: [String: Int] = [:]) -> Int {
        guard let skill = data.playerSkillByAsset[skillAsset], !skill.rankRequiredAlcohol.isEmpty else { return 0 }
        let thresholds = skill.rankOffsetFromAlcoholMax
            ? skill.rankRequiredAlcohol.map { playerLimit + $0 }
            : skill.rankRequiredAlcohol
        var rank = 0
        for i in 0..<thresholds.count {
            if playerAlcohol >= thresholds[i] { rank = i }
        }
        // 灵魂 RankUpTo：把 rank 下限抬升（spec §6 AcquireEffect）
        if let up = rankUps[skillAsset] {
            rank = max(rank, min(up, thresholds.count - 1))
        }
        return min(rank, (data.playerSkillByAsset[skillAsset]?.ranks.count ?? 1) - 1)
    }

    /// 玩家醉意上限 = 基础 + 灵魂常驻（A14 加法叠加）+ 灵魂下一轮加成
    public static func playerLimit(data: E2GameData, state: E2EngineState) -> Double {
        // spec §6 (A14): PassiveEffect AlcoholMaxBonus 加法叠加
        var bonus: Double = 0
        for s in state.ownedSouls {
            bonus += data.soulByAsset[s]?.passiveEffect.alcoholMaxBonus ?? 0
        }
        bonus += state.nextRoundBuffs.alcoholMaxBonus
        return state.playerLimitBase + bonus
    }

    /// spec §4 (A10) + §6: 手牌上限 4 + HandLimitBonus
    public static func handLimit(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Int {
        var bonus = 0
        for s in state.ownedSouls {
            bonus += data.soulByAsset[s]?.passiveEffect.handLimitBonus ?? 0
        }
        return asm.a10_handLimitBase + bonus
    }

    /// 免费更换（重掷）次数：灵魂常驻 + 下一轮加成
    public static func freeChangeCount(data: E2GameData, state: E2EngineState) -> Int {
        var bonus = state.nextRoundBuffs.freeChangeCountBonus
        for s in state.ownedSouls {
            bonus += data.soulByAsset[s]?.passiveEffect.freeChangeCountBonus ?? 0
        }
        return bonus
    }

    // MARK: - spec §5: 规则修饰系统

    /// 把一组女神规则资产编译为当轮修饰器（数据驱动：按 abilityClass 分发）。
    public static func compileModifiers(data: E2GameData, rules: [String], magnitudeScale: Double = 1) -> E2RoundModifiers {
        var mods = E2RoundModifiers.empty()
        for asset in rules {
            guard let rule = data.famRuleByAsset[asset] else { continue }
            mods.activeRules.append(asset)
            // spec §5 (A13): EventMagnitude 为倍率系数
            let magnitude = (rule.eventMagnitude ?? 2) * magnitudeScale
            for ability in rule.abilityClasses {
                if ability.contains("MultiplyGlassAlcohol") {
                    // spec §5 双倍/三倍
                    mods.magnitude = max(mods.magnitude, magnitude)
                } else if ability.contains("FamDrinkReducesAlcohol") {
                    mods.famDrinkReducesAlcohol = true // spec §5 恶魔谕令
                } else if ability.contains("OverkillOnlyFinish") {
                    mods.overkillOnlyFinish = true // spec §5 终杯宣告
                } else if ability.contains("PlayerMaxDownUnlessStronger") {
                    mods.playerMaxDownUnlessStronger = true // spec §5 梵的祝福
                } else if ability.contains("TrickTax") {
                    mods.trickTax = true // spec §5 诡计税
                } else if ability.contains("BrainFog") {
                    mods.brainFog = true // spec §5 脑雾
                } else if ability.contains("LockRandomTrickType") {
                    // spec §5 限制（具体卡种在轮初随机锁定）
                    if mods.lockedTrickType == nil { mods.lockedTrickType = "__pending__" }
                } else if ability.contains("BlindShuffleTricks") {
                    mods.blindShuffle = true // spec §5 障眼洗牌
                } else if ability.contains("SealRandomTricks") {
                    // spec §5 禁止（随机手牌在轮初禁用）
                    if mods.sealedHandIndexes.isEmpty { mods.sealedHandIndexes = [-1] }
                } else if ability.contains("InfernoSeven") {
                    // spec §5 炼狱七宗罪：特殊酒概率 ×2
                    mods.specialDrinkRateMultiplier = max(mods.specialDrinkRateMultiplier, magnitude)
                } else if ability.contains("Chaser") {
                    // spec §5 酒后水：混入水
                    if !mods.extraPoolDrinks.contains(E2GameData.drinkWater) { mods.extraPoolDrinks.append(E2GameData.drinkWater) }
                } else if ability.contains("HellSpiritus") {
                    // spec §5 地狱生命之水：混入地狱生命之水
                    if !mods.extraPoolDrinks.contains(E2GameData.drinkHellSpiritus) { mods.extraPoolDrinks.append(E2GameData.drinkHellSpiritus) }
                } else if ability.contains("Astakila") {
                    // spec §5 阿斯塔龙舌兰：梵醉意减半 + 混入（减半在提案接受时结算）
                    if !mods.extraPoolDrinks.contains(E2GameData.drinkAstaquila) { mods.extraPoolDrinks.append(E2GameData.drinkAstaquila) }
                } else if ability.contains("SuddenDeath") {
                    mods.suddenDeath = true // spec §5 殊死一搏
                } else if ability.contains("Armageddon") {
                    mods.armageddon = true // spec §5 末日决战
                }
                // ChangeAllTricksRandom（混沌诡计）与 Hangover（宿醉）在轮初即时处理手牌，见 startRound
            }
        }
        return mods
    }

    // MARK: - spec §3: 6 杯制桌面

    /// 候选池（spec §3：已解锁酒 + 规则混入；末日决战/殊死一搏改写）
    public static func candidatePool(data: E2GameData, unlockedDrinks: [String], mods: E2RoundModifiers) -> [E2DrinkDef] {
        if mods.armageddon {
            // spec §5 末日决战：只剩水/地狱生命之水（即便未解锁也强制入池）
            return data.drinks.filter { $0.asset == E2GameData.drinkWater || $0.asset == E2GameData.drinkHellSpiritus }
        }
        var pool = unlockedDrinks.compactMap { data.drinkByAsset[$0] }.filter { !$0.drawOnlyByTransform }
        for extra in mods.extraPoolDrinks {
            if let d = data.drinkByAsset[extra], !pool.contains(where: { $0.asset == extra }) {
                pool.append(d)
            }
        }
        if mods.suddenDeath {
            // spec §5 殊死一搏：只留 ≥5 度
            pool = pool.filter { $0.alcohol >= 5 }
        }
        return pool
    }

    /// spec §3 转换规则：源酒上桌/饮用时按概率变身，requireTargetUnlocked 需目标已解锁
    public static func applyTransformRules(data: E2GameData, drink: E2DrinkDef, unlockedDrinks: [String], random: E2Random) -> E2DrinkDef {
        for rule in data.transformRules {
            if rule.sourceDrink != drink.asset { continue }
            if rule.requireTargetUnlocked && !unlockedDrinks.contains(rule.targetDrink) { continue }
            if clampRoll(random) * 100 < rule.rate {
                return data.drinkByAsset[rule.targetDrink] ?? drink
            }
        }
        return drink
    }

    static func makeGlass(data: E2GameData, drink: E2DrinkDef, id: Int, random: E2Random) -> E2Glass {
        let skillEntry = drink.additionalSkills.isEmpty
            ? nil
            : pickWeighted(drink.additionalSkills.map { ($0.skill, $0.weight) }, random: random)
        return E2Glass(
            id: id,
            drinkAsset: drink.asset,
            alcohol: drink.alcohol,
            baseAlcohol: drink.alcohol,
            revealed: false,
            consumed: false,
            attachedSkill: skillEntry,
            specialSkill: drink.additionalSpecialSkill
        )
    }

    /// spec §3 (A7): 模板加权发杯 —— 开局按模板发满 6 杯。
    public static func dealTable(data: E2GameData, unlockedDrinks: [String], mods: E2RoundModifiers,
                                 random: E2Random, asm: E2Assumptions = .standard) -> [E2Glass] {
        let template = pickWeighted(asm.a7_deckTemplates.map { ($0, $0.weight) }, random: random)
        let pool = candidatePool(data: data, unlockedDrinks: unlockedDrinks, mods: mods)
        let weakPool = pool.filter { $0.alcohol <= asm.weakAlcoholThreshold }
        let strongPool = pool.filter { $0.alcohol > asm.weakAlcoholThreshold }
        let fallback = pool.first ?? data.drinks[0]

        // 特殊酒（bIsSpecial，需已解锁）作为额外候选注入强池 —— spec §3 特殊酒字段
        let unlockedSpecials = unlockedDrinks
            .compactMap { data.drinkByAsset[$0] }
            .filter { $0.isSpecial && !$0.drawOnlyByTransform }
        let specialBaseChance = 0.25 * mods.specialDrinkRateMultiplier // 实现补充假设：基础 25%，炼狱七宗罪 ×2

        func pickFrom(_ list: [E2DrinkDef]) -> E2DrinkDef {
            if !unlockedSpecials.isEmpty && clampRoll(random) < specialBaseChance {
                return pickRandom(unlockedSpecials, random: random)
            }
            if !list.isEmpty { return pickRandom(list, random: random) }
            return fallback
        }

        var chosen: [E2DrinkDef] = []
        for _ in 0..<template.strongCount {
            chosen.append(applyTransformRules(data: data, drink: pickFrom(strongPool), unlockedDrinks: unlockedDrinks, random: random))
        }
        for _ in 0..<template.weakCount {
            chosen.append(applyTransformRules(data: data, drink: pickFrom(weakPool), unlockedDrinks: unlockedDrinks, random: random))
        }
        while chosen.count < 6 {
            chosen.append(applyTransformRules(data: data, drink: pickFrom(pool), unlockedDrinks: unlockedDrinks, random: random))
        }

        shuffleInPlace(&chosen, random: random)
        return chosen.prefix(6).enumerated().map { (id, drink) in
            makeGlass(data: data, drink: drink, id: id, random: random)
        }
    }

    /// spec §3 (A7): 每轮喝完的杯子位置按 DrinkDeckPatterns 补 3 杯一批。
    public static func refillGlasses(data: E2GameData, glasses: [E2Glass], unlockedDrinks: [String],
                                     mods: E2RoundModifiers, random: E2Random, asm: E2Assumptions = .standard) -> [E2Glass] {
        let emptyCount = glasses.filter { $0.consumed }.count
        if emptyCount == 0 { return glasses }
        var result = glasses
        var remaining = emptyCount
        while remaining > 0 {
            let batch = min(asm.a7_refillBatchSize, remaining)
            // 只有凑满一批 3 杯时才按 pattern 配比；不足一批时按比例取整
            let pattern = pickWeighted(data.drinkDeckPatterns.map { ($0, $0.weight) }, random: random)
            let scale = Double(batch) / Double(asm.a7_refillBatchSize)
            let strongCount = Int((Double(pattern.strongCount) * scale).rounded())
            let weakCount = batch - strongCount
            let pool = candidatePool(data: data, unlockedDrinks: unlockedDrinks, mods: mods)
            let weakPool = pool.filter { $0.alcohol <= asm.weakAlcoholThreshold }
            let strongPool = pool.filter { $0.alcohol > asm.weakAlcoholThreshold }
            let fallback = pool.first ?? data.drinks[0]
            var composition: [E2DrinkDef] = []
            for _ in 0..<max(0, strongCount) {
                composition.append(pickRandom(strongPool.isEmpty ? pool : strongPool, random: random))
            }
            for _ in 0..<max(0, weakCount) {
                composition.append(pickRandom(weakPool.isEmpty ? pool : weakPool, random: random))
            }
            for drink in composition {
                guard let slot = result.firstIndex(where: { $0.consumed }) else { break }
                let transformed = applyTransformRules(data: data, drink: drink, unlockedDrinks: unlockedDrinks, random: random)
                result[slot] = makeGlass(data: data, drink: transformed, id: slot, random: random)
                remaining -= 1
            }
            if composition.isEmpty { break }
        }
        return result
    }

    // spec §3: 阿斯塔龙舌兰度数 = 梵当前醉意（bAlcoholFollowsBartender 数据已证实）
    static func followsBartenderAlcohol(data: E2GameData, glass: E2Glass, bartenderAlcohol: Double) -> Double {
        if data.drinkByAsset[glass.drinkAsset]?.alcoholFollowsBartender == true {
            return bartenderAlcohol
        }
        return glass.alcohol
    }

    // MARK: - spec §2: 战斗初始化与回合循环

    public static func newBattle(data: E2GameData, levelIndex: Int = 0, roundIndex: Int = 0,
                                 difficulty: E2Difficulty = .normal, random: E2Random = e2SystemRandom,
                                 asm: E2Assumptions = .standard) -> E2EngineState {
        var state = E2EngineState(
            phase: .playDrinkToBoard,
            difficulty: difficulty,
            levelIndex: levelIndex,
            roundIndex: roundIndex,
            turnCount: 1,
            playerAlcohol: 0,
            bartenderAlcohol: 0,
            playerLimitBase: data.initialAlcoholMax,
            bartenderLimit: computeBartenderLimit(data: data, levelIndex: levelIndex, roundIndex: roundIndex, difficulty: difficulty),
            coins: 0,
            glasses: [],
            playerGlassIds: [],
            bartenderGlassIds: [],
            unlockedDrinks: data.initialUnlockedDrinks,
            hand: asm.initialHand.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) },
            skillRankUps: [:],
            ownedSouls: [],
            keyItems: [],
            levelWinCount: 0,
            tpTrack: 0,
            modifiers: .empty(),
            proposedRules: [],
            proposedChangeCost: 0,
            pendingTrick: .empty(),
            nextRoundBuffs: .empty(),
            soulOffers: [],
            roundStarter: .player,
            winner: nil,
            unlockedEndings: [],
            messages: [],
            log: []
        )
        state.glasses = dealTable(data: data, unlockedDrinks: state.unlockedDrinks, mods: state.modifiers, random: random, asm: asm)
        return state
    }

    /// spec §2.1 + §7: 重掷（费用数据已证实；双倍/三倍硬币消耗也翻倍）
    public static func rerollBoard(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .playDrinkToBoard else { return state }
        let free = freeChangeCount(data: data, state: state) > 0
        let costValue = free ? 0.0 : rerollCost(data: data, state: state, asm: asm) * state.modifiers.magnitude // spec §5 双倍：消耗的硬币也 ×N
        let cost = Int(costValue)
        if state.coins < cost {
            var next = state
            next.log.append("重掷失败：硬币不足（需 \(cost)）")
            return next
        }
        var next = state
        next.glasses = dealTable(data: data, unlockedDrinks: state.unlockedDrinks, mods: state.modifiers, random: random, asm: asm)
        next.coins = state.coins - cost
        // 免费更换次数消耗（下一轮加成属一次性）
        if free && state.nextRoundBuffs.freeChangeCountBonus > 0 {
            next.nextRoundBuffs.freeChangeCountBonus = state.nextRoundBuffs.freeChangeCountBonus - 1
        }
        next.log.append("重掷酒杯，费用 \(cost)")
        return next
    }

    /// spec §2.1→2.4: Accept 后洗牌（演出略）+ 掷硬币先手（A6），梵先手则立即随机选杯（A2）
    public static func acceptBoard(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .playDrinkToBoard else { return state }
        // spec §2 (A6): 掷硬币决定谁先选杯
        let starter: E2RoundStarter = asm.a6_coinFlipEveryRound && clampRoll(random) < 0.5 ? .bartender : .player
        var next = state
        next.phase = .selectTrickCard
        next.roundStarter = starter
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.log.append(starter == .player ? "硬币落定：玩家先手" : "硬币落定：梵先手")
        if starter == .bartender {
            next = bartenderPick(data: data, state: next, random: random)
        }
        return next
    }

    /// spec §2.5 (A2): 酒保随机选杯（权重未知，均匀随机）
    public static func bartenderPick(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        let needed = state.pendingTrick.madnessBell ? 2 : 1
        let available = state.glasses.filter {
            !$0.consumed && !state.playerGlassIds.contains($0.id) && !state.bartenderGlassIds.contains($0.id)
        }
        var picks = state.bartenderGlassIds
        while picks.count < needed {
            let pool = available.filter { !picks.contains($0.id) }
            if pool.isEmpty { break }
            picks.append(pickRandom(pool, random: random).id)
        }
        var next = state
        next.bartenderGlassIds = picks
        return next
    }

    // MARK: - spec §4: 酒诡卡系统

    /// 用卡条件检查。返回 nil 表示可用，否则返回原因。
    public static func trickUseError(data: E2GameData, state: E2EngineState, handIndex: Int,
                                     asm: E2Assumptions = .standard) -> String? {
        guard state.phase == .selectTrickCard else { return "当前阶段不可用卡" }
        guard state.hand.indices.contains(handIndex) else { return "手牌不存在" }
        let card = state.hand[handIndex]
        guard let skill = data.playerSkillByAsset[card.asset] else { return "未知卡" }
        if skill.passive { return "被动卡不可主动使用" }
        if card.faceDown { return "障眼洗牌：背面朝上不可用" } // spec §5 障眼洗牌
        if state.modifiers.sealedHandIndexes.contains(handIndex) { return "禁止：该卡已被禁用" } // spec §5 禁止
        if let locked = state.modifiers.lockedTrickType, locked != "__pending__", card.asset != locked {
            return "限制：本回合只能使用指定卡种" // spec §5 限制
        }
        // spec §4 requiredAlcohol 门槛 + §5 脑雾 +20 + §6 RequiredAlcoholOffset
        let brainFogOffset: Double = state.modifiers.brainFog ? 20 : 0
        let required = max(0, skill.requiredAlcohol + brainFogOffset + state.nextRoundBuffs.requiredAlcoholOffset)
        if state.playerAlcohol < required { return "醉意不足（需 \(formatNumber(required))）" }
        if skill.requiresUnopenedGlass && !state.glasses.contains(where: { !$0.consumed && !$0.revealed }) {
            return "需要未开杯"
        }
        if state.modifiers.trickTax && state.coins < Int(Double(asm.a17_trickTaxPerCard) * state.modifiers.magnitude) {
            return "诡计税：硬币不足"
        }
        return nil
    }

    /// 整数样式格式化（日志用，避免 "21.0"）
    static func formatNumber(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(v)
    }

    /// spec §4: 使用主动卡。targetGlassId 为目标杯（查验/恶魔的祝福/天堂地狱/碎杯破局）。
    public static func playTrick(data: E2GameData, state: E2EngineState, handIndex: Int,
                                 targetGlassId: Int? = nil, random: E2Random = e2SystemRandom,
                                 asm: E2Assumptions = .standard) -> E2EngineState {
        guard trickUseError(data: data, state: state, handIndex: handIndex, asm: asm) == nil else { return state }
        let card = state.hand[handIndex]
        guard let skill = data.playerSkillByAsset[card.asset] else { return state }
        let rank = skillRank(data: data, skillAsset: card.asset, playerAlcohol: state.playerAlcohol,
                             playerLimit: playerLimit(data: data, state: state), rankUps: state.skillRankUps)
        let rankDef = skill.ranks.indices.contains(min(rank, skill.ranks.count - 1))
            ? skill.ranks[min(rank, skill.ranks.count - 1)]
            : skill.ranks.first

        // 诡计税（spec §5 + §7 A17：每卡 10 硬币占位，双倍规则下同倍放大）
        let tax = state.modifiers.trickTax ? Int(Double(asm.a17_trickTaxPerCard) * state.modifiers.magnitude) : 0

        var next = state
        next.coins = state.coins - tax
        next.hand = state.hand.enumerated().filter { $0.offset != handIndex }.map { $0.element }
        next.log.append("使用「\(skill.name)」rank\(rank)\(tax > 0 ? "（诡计税 -\(tax)）" : "")")

        func targetGlass(prefer: Int?) -> E2Glass? {
            let candidates = next.glasses.filter { !$0.consumed }
            if let prefer, let g = candidates.first(where: { $0.id == prefer }) { return g }
            if let targetGlassId, let g = candidates.first(where: { $0.id == targetGlassId }) { return g }
            if let g = candidates.first(where: { !state.bartenderGlassIds.contains($0.id) }) { return g }
            return candidates.first
        }

        for effect in rankDef?.effects ?? [] {
            let cls = effect.effectClass
            let p = effect.params

            // spec §4 查验：揭示一杯；高 rank 概率额外随机揭示（30/60/90%）
            if cls.contains("CheckGlassAlcohol") {
                if let target = targetGlass(prefer: targetGlassId), !target.revealed {
                    for i in next.glasses.indices where next.glasses[i].id == target.id {
                        next.glasses[i].revealed = true
                    }
                    let drinkName = data.drinkByAsset[target.drinkAsset]?.name ?? target.drinkAsset
                    next.log.append("查验：\(target.id + 1) 号杯是「\(drinkName)」")
                }
                let chance = p["randomAdditionlalChance"]?.e2Number ?? 0
                if chance > 0 && clampRoll(random) * 100 < chance {
                    let hidden = next.glasses.filter { !$0.revealed && !$0.consumed }
                    if !hidden.isEmpty {
                        let extra = pickRandom(hidden, random: random)
                        for i in next.glasses.indices where next.glasses[i].id == extra.id {
                            next.glasses[i].revealed = true
                        }
                        next.log.append("查验额外揭示 \(extra.id + 1) 号杯")
                    }
                }
            }

            // spec §4 双杯双饮：选两杯喝（减半概率由 ReduceAlcoholResultRandom 提供）
            if cls.contains("BP_SkillEffect_SelectGlassTwice_C") {
                next.pendingTrick.doubleDrink = true
            }
            if cls.contains("ReduceAlcoholResultRandom") {
                next.pendingTrick.doubleDrinkHalveChance = p["randomPercent"]?.e2Number ?? 0
            }

            // spec §4 冷静：自身醉意 -8/-10，上限 -3/-2/-1
            if cls.contains("AddAlcoholToPlayer") {
                next.playerAlcohol = max(0, next.playerAlcohol + (p["value"]?.e2Number ?? 0))
            }
            if cls.contains("AddAlcoholMax") {
                next.playerLimitBase = max(1, next.playerLimitBase + (p["value"]?.e2Number ?? 0))
            }

            // spec §4 恶魔的祝福：选杯度数 ×2/×3/×4/×5（rank0 无参数默认 ×2）
            if cls.contains("MultiplyAlcohol") {
                let mult = p["multiply"]?.e2Number ?? 2
                if let target = targetGlass(prefer: targetGlassId) {
                    for i in next.glasses.indices where next.glasses[i].id == target.id {
                        next.glasses[i].alcohol *= mult
                    }
                    next.log.append("恶魔的祝福：\(target.id + 1) 号杯度数 ×\(formatNumber(mult))")
                }
            }

            // spec §4 错乱之钟：令梵喝两杯。randomPercent 为成功率（rank3=100 必定成功，数据可证实）
            if cls.contains("SelectGlassTwice_Fam") {
                let randomPercent = p["randomPercent"]?.e2Number ?? 50
                let successPercent = asm.madnessBellPercentIsSuccess ? randomPercent : 100 - randomPercent
                if clampRoll(random) * 100 < successPercent {
                    next.pendingTrick.madnessBell = true
                    next.log.append("错乱之钟成功：梵将喝两杯")
                } else {
                    next.log.append("错乱之钟失败")
                }
            }

            // spec §4 碎杯破局：碎一杯跳过玩家选杯
            if cls.contains("RemoveGlass") {
                if let target = targetGlass(prefer: targetGlassId) {
                    for i in next.glasses.indices where next.glasses[i].id == target.id {
                        next.glasses[i].consumed = true
                        next.glasses[i].revealed = true
                    }
                    next.playerGlassIds = next.playerGlassIds.filter { $0 != target.id }
                    next.bartenderGlassIds = next.bartenderGlassIds.filter { $0 != target.id }
                    next.pendingTrick.skipPlayerSelect = true
                    next.log.append("碎杯破局：砸碎 \(target.id + 1) 号杯，跳过玩家选杯")
                }
            }

            // spec §4 碎杯破局/重置一饮附加：抽牌时概率获得查验（AddDrawCard）
            if cls.contains("BP_SkillEffect_AddDrawCard_C") {
                let refs = p["additionalSkillItemDataAssets"]?.e2Array
                let bonusAsset = refs?.first?.e2Ref ?? data.checkSkillAsset
                let chance = p["randomPercent"]?.e2Number ?? 100
                next.pendingTrick.pendingDrawBonuses.append(
                    E2DrawBonus(asset: bonusAsset, count: refs?.count ?? 1, chance: chance)
                )
            }

            // spec §4 兴奋剂：按饮用杯数抽等量恶魔之肝（101-104 按 rank）
            if cls.contains("AddDrawCardByAlcoh") {
                let liverAsset = p["additionalSkillItemDataAsset"]?.e2Ref ?? "DA_SkillItemV2_0101"
                let drunkCount = max(next.playerGlassIds.count, 1) // 实现补充假设：至少 1 张（当轮尚未喝）
                var added = 0
                for _ in 0..<drunkCount {
                    if next.hand.count < handLimit(data: data, state: next, asm: asm) {
                        next.hand.append(E2HandCard(asset: liverAsset, remainingTurns: 2, faceDown: false))
                        added += 1
                    }
                }
                next.log.append("兴奋剂：获得 \(drunkCount) 张恶魔之肝")
                _ = added
            }

            // spec §4 天堂地狱：硬币决定一杯变水/生命之水（RotateSpeedPercent 仅表现层）
            if cls.contains("ChangeDrink_CoinFlip") {
                if let target = targetGlass(prefer: targetGlassId) {
                    let heads = clampRoll(random) < 0.5
                    let become = (heads == asm.heavenHellHeadsIsWater) ? E2GameData.drinkWater : E2GameData.drinkHellSpiritus
                    if let def = data.drinkByAsset[become] {
                        for i in next.glasses.indices where next.glasses[i].id == target.id {
                            next.glasses[i].drinkAsset = def.asset
                            next.glasses[i].alcohol = def.alcohol
                            next.glasses[i].baseAlcohol = def.alcohol
                        }
                        next.log.append("天堂地狱：\(heads ? "正面" : "反面")，\(target.id + 1) 号杯变为「\(def.name)」")
                    }
                }
            }

            // spec §4 呕吐之吻：本回合醉意转移给梵 + 下次抽牌后手牌清空/剩查验
            if cls.contains("GiveDeltaAlcohol") {
                next.pendingTrick.pukeyKiss = true
            }
            if cls.contains("ClearCards") {
                if let refs = p["replacementSkillItems"]?.e2Array {
                    next.pendingTrick.pukeyKissReplacements = refs.map { $0.e2Ref ?? data.checkSkillAsset }
                } else {
                    next.pendingTrick.pukeyKissReplacements = []
                }
            }

            // spec §4 重置一饮：手牌随机重铸（排除被动卡）
            if cls.contains("ChangeOtherCardRandom") {
                let pool = data.playerSkills.filter { !$0.passive && $0.asset != card.asset }
                for i in next.hand.indices {
                    guard let def = data.playerSkillByAsset[next.hand[i].asset], !def.passive else { continue }
                    next.hand[i].asset = pickRandom(pool, random: random).asset
                }
                next.log.append("重置一饮：手牌已随机重铸")
            }
        }

        // spec §4 bForceMoveToSelectGlass：用后直接进入选杯
        if skill.forceMoveToSelectGlass {
            next.phase = .selectGlassPlayer
            // 错乱之钟：立即为梵选两杯（A2 随机）
            if next.pendingTrick.madnessBell {
                next = bartenderPick(data: data, state: next, random: random)
            }
        }
        return next
    }

    /// spec §2.3→2.4: 不出卡，直接进入选杯
    public static func passTrick(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        guard state.phase == .selectTrickCard else { return state }
        var next = state
        next.phase = .selectGlassPlayer
        // 若梵先手但尚未选杯（错乱之钟场景已由 playTrick 处理），此处兜底
        if state.bartenderGlassIds.isEmpty {
            next = bartenderPick(data: data, state: next, random: random)
        }
        return next
    }

    /// spec §2.4: 玩家选杯。双杯双饮需选满两杯自动锁定。
    public static func selectGlass(data: E2GameData, state: E2EngineState, glassId: Int,
                                   random: E2Random = e2SystemRandom) -> E2EngineState {
        guard state.phase == .selectGlassPlayer else { return state }
        guard let glass = state.glasses.first(where: { $0.id == glassId }), !glass.consumed else { return state }
        if state.playerGlassIds.contains(glassId) { return state }

        // 碎杯破局：跳过玩家选杯（spec §4）
        if state.pendingTrick.skipPlayerSelect {
            var skipped = state
            skipped.playerGlassIds = []
            return lockSelections(data: data, state: skipped, random: random)
        }

        let needed = state.pendingTrick.doubleDrink ? 2 : 1
        let picks = state.playerGlassIds + [glassId]
        if picks.count >= needed {
            var locked = state
            locked.playerGlassIds = picks
            return lockSelections(data: data, state: locked, random: random)
        }
        var next = state
        next.playerGlassIds = picks
        return next
    }

    /// 玩家不选杯直接确认（碎杯破局跳过场景）
    public static func confirmSkipSelect(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        guard state.phase == .selectGlassPlayer, state.pendingTrick.skipPlayerSelect else { return state }
        return lockSelections(data: data, state: state, random: random)
    }

    /// spec §2.6 SelectedGlassBoth: 锁定确认，进入 Cheer
    static func lockSelections(data: E2GameData, state: E2EngineState, random: E2Random) -> E2EngineState {
        var next = state
        next.phase = .selectedGlassBoth
        if next.bartenderGlassIds.isEmpty {
            next = bartenderPick(data: data, state: next, random: random) // spec §2.5 (A2)
        }
        return resolveCheer(data: data, state: next, random: random)
    }

    // MARK: - spec §2.7 Cheer 结算核心

    /// spec §2 (A3): 双方同时结算，爆杯判定在双方结算后统一进行。
    public static func resolveCheer(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                    asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .selectedGlassBoth else { return state }
        let mods = state.modifiers
        let limit = playerLimit(data: data, state: state)

        let playerGlasses = state.playerGlassIds.compactMap { id in state.glasses.first(where: { $0.id == id }) }
        let bartenderGlasses = state.bartenderGlassIds.compactMap { id in state.glasses.first(where: { $0.id == id }) }

        // ---- 玩家侧饮酒 ----
        var playerDelta: Double = 0
        var tpGained: Double = 0
        var gainedSkills: [String] = []
        for g in playerGlasses {
            let def = data.drinkByAsset[g.drinkAsset]
            // spec §5 双倍/三倍：度数 × magnitude；spec §3 阿斯塔龙舌兰度数跟随梵
            var alcohol = followsBartenderAlcohol(data: data, glass: g, bartenderAlcohol: state.bartenderAlcohol) * mods.magnitude
            if def?.ignorePerGlassAlcoholEffects == true {
                // spec §3 水免疫单杯效果（倍率先行，offset 类效果跳过）
                alcohol = g.baseAlcohol * mods.magnitude
            }
            playerDelta += alcohol
            tpGained += def?.tp ?? 0 // spec §3 (A8): TP 轨道仅记录
            if let attached = g.attachedSkill { gainedSkills.append(attached) } // spec §3 喝酒掉技能卡
            if let special = g.specialSkill { gainedSkills.append(special) }
        }

        // spec §4 双杯双饮：概率使醉意上升量减半（仅正增量）
        if state.pendingTrick.doubleDrink && state.pendingTrick.doubleDrinkHalveChance > 0 && playerDelta > 0 {
            if clampRoll(random) * 100 < state.pendingTrick.doubleDrinkHalveChance {
                playerDelta = (playerDelta / 2).rounded(.down)
            }
        }

        // spec §4 被动卡 offset 结算：恶魔之肝 -1~-4 / 烂醉 +1~+4（数据已证实 OffsetAlcoholResult）
        // 水免疫单杯效果（bIgnorePerGlassAlcoholEffects 数据已证实）
        let playerDrankOnlyWater = !playerGlasses.isEmpty
            && playerGlasses.allSatisfy { data.drinkByAsset[$0.drinkAsset]?.ignorePerGlassAlcoholEffects == true }
        if !playerDrankOnlyWater {
            for card in state.hand {
                guard let def = data.playerSkillByAsset[card.asset], def.passive else { continue }
                let offset = def.ranks.first?.effects.first(where: { $0.effectClass.contains("OffsetAlcoholResult") })?.params["value"]?.e2Number ?? 0
                playerDelta += offset
            }
        }

        // spec §5 梵的祝福：不喝度数比梵更高的酒则玩家上限 -10
        var playerLimitPenalty: Double = 0
        if mods.playerMaxDownUnlessStronger && !playerGlasses.isEmpty && !bartenderGlasses.isEmpty {
            let playerBest = playerGlasses.map { followsBartenderAlcohol(data: data, glass: $0, bartenderAlcohol: state.bartenderAlcohol) }.max() ?? 0
            let bartenderBest = bartenderGlasses.map { followsBartenderAlcohol(data: data, glass: $0, bartenderAlcohol: state.bartenderAlcohol) }.max() ?? 0
            if playerBest <= bartenderBest { playerLimitPenalty = 10 }
        }

        // ---- 梵侧饮酒 ----
        var bartenderDelta: Double = 0
        for g in bartenderGlasses {
            bartenderDelta += followsBartenderAlcohol(data: data, glass: g, bartenderAlcohol: state.bartenderAlcohol) * mods.magnitude
        }
        // spec §5 恶魔谕令：梵的醉意按所饮度数减少
        if mods.famDrinkReducesAlcohol { bartenderDelta = -bartenderDelta }

        // spec §4 呕吐之吻：本回合上升的全部醉意转移给梵
        if state.pendingTrick.pukeyKiss && playerDelta > 0 {
            bartenderDelta += playerDelta
            playerDelta = 0
        }

        // ---- 同时结算（A3） ----
        let playerAlcohol = max(0, state.playerAlcohol + playerDelta)
        let bartenderAlcohol = max(0, state.bartenderAlcohol + bartenderDelta)
        let playerLimitFinal = max(1, limit - playerLimitPenalty)

        // 爆杯判定
        let playerBust = playerAlcohol >= playerLimitFinal
        var bartenderBust = bartenderAlcohol >= state.bartenderLimit
        var bartenderRecovered = false
        // spec §5 终杯宣告：只能被超醉（超过上限+10）打倒，否则恢复到上限-6
        if bartenderBust && mods.overkillOnlyFinish && bartenderAlcohol < state.bartenderLimit + 10 {
            bartenderBust = false
            bartenderRecovered = true
        }
        let bartenderAlcoholFinal = bartenderRecovered ? max(0, state.bartenderLimit - 6) : bartenderAlcohol

        // 酒杯回收（Back to Deck）：喝掉的杯标记 consumed
        let consumedIds = state.playerGlassIds + state.bartenderGlassIds
        var glasses = state.glasses
        for i in glasses.indices where consumedIds.contains(glasses[i].id) {
            glasses[i].consumed = true
            glasses[i].revealed = true
        }

        // 喝酒掉技能卡（spec §3，手牌上限 A10）
        var hand2 = state.hand
        for s in gainedSkills {
            if hand2.count < handLimit(data: data, state: state, asm: asm) {
                let def = data.playerSkillByAsset[s]
                hand2.append(E2HandCard(asset: s, remainingTurns: def?.passive == true ? 2 : nil, faceDown: false))
            }
        }

        // 被动卡 2 回合消失（数据已证实 AutoRemoveRemainTurn=2）：本轮饮酒结算后计数衰减
        let hand3 = agePassiveCards(hand2)

        var log = state.log
        log.append("Cheer：玩家 \(playerDelta >= 0 ? "+" : "")\(formatNumber(playerDelta)) → \(formatNumber(playerAlcohol))/\(formatNumber(playerLimitFinal))；梵 \(bartenderDelta >= 0 ? "+" : "")\(formatNumber(bartenderDelta)) → \(formatNumber(bartenderAlcoholFinal))/\(formatNumber(state.bartenderLimit))")
        if bartenderRecovered { log.append("终杯宣告：梵未超醉，醉意恢复至上限-6") }
        if playerLimitPenalty > 0 { log.append("梵的祝福：玩家上限 -10") }

        var base = state
        base.phase = .cheer
        base.playerAlcohol = playerAlcohol
        base.bartenderAlcohol = bartenderAlcoholFinal
        base.playerLimitBase = state.playerLimitBase - playerLimitPenalty
        base.glasses = glasses
        base.hand = hand3
        base.tpTrack = state.tpTrack + tpGained
        base.log = log

        // ---- spec §8: 爆杯三分支 ----
        if playerBust && bartenderBust {
            // spec §8 BustBoth：双倒平手
            return finishGame(base, winner: .draw, asm: asm)
        }
        if playerBust {
            // spec §8 BustPlayer：失败
            return finishGame(base, winner: .goddess, asm: asm)
        }
        if bartenderBust {
            // spec §8 BustBartender：胜利 + 奖励 + 继续/离开选择
            let reward = victoryReward(state: state, asm: asm)
            var next = base
            next.phase = .continueOrLeave
            next.coins = state.coins + Int(reward)
            next.winner = .player
            next.levelWinCount = state.levelWinCount + 1
            next.log.append("梵醉倒！胜利奖励 +\(formatNumber(reward)) 硬币")
            return next
        }

        // 未分胜负：进入抽卡阶段
        var continuing = base
        continuing.winner = nil
        return drawCardPhase(data: data, state: continuing, random: random, asm: asm)
    }

    /// 被动卡回合衰减：remainingTurns-1，归零消失（spec §4，数据 AutoRemoveRemainTurn=2）
    public static func agePassiveCards(_ hand: [E2HandCard]) -> [E2HandCard] {
        hand.compactMap { h in
            guard let remaining = h.remainingTurns else { return h }
            let aged = remaining - 1
            return aged > 0 ? E2HandCard(asset: h.asset, remainingTurns: aged, faceDown: h.faceDown) : nil
        }
    }

    /// spec §7 (A16): 胜利奖励占位公式 40+level×15+round×10，双倍/三倍硬币也翻倍
    public static func victoryReward(state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let base = asm.a16_rewardBase + Double(state.levelIndex) * asm.a16_rewardPerLevel + Double(state.roundIndex) * asm.a16_rewardPerRound
        return (base * state.modifiers.magnitude * state.nextRoundBuffs.coinGainedMultiplier).rounded()
    }

    static func finishGame(_ state: E2EngineState, winner: E2Winner, asm: E2Assumptions) -> E2EngineState {
        // spec §8 + (A18): 结局解锁点沿用原型
        let ending = winner == .draw ? asm.a18_endingDraw : asm.a18_endingLose
        var next = state
        next.phase = .gameOver
        next.winner = winner
        if !next.unlockedEndings.contains(ending) {
            next.unlockedEndings.append(ending)
        }
        next.log.append(winner == .draw ? "双双醉倒，平手" : "玩家醉倒，失败")
        return next
    }

    // MARK: - spec §2.8 抽卡（A4 加权+衰减）

    /// spec §2 (A4): 按 RandomDrawRate 加权，手牌每多一张该卡权重 ×HandCountDrawDecay（0.7）
    public static func drawSkillCardWeights(data: E2GameData, hand: [String]) -> [(asset: String, weight: Double)] {
        data.playerSkills
            .filter { !$0.passive && $0.randomDrawRate > 0 }
            .map { s in
                let count = hand.filter { $0 == s.asset }.count
                let decay = s.handCountDrawDecay ?? 1
                return (asset: s.asset, weight: s.randomDrawRate * pow(decay, Double(count)))
            }
    }

    public static func drawOneSkillCard(data: E2GameData, handAssets: [String], random: E2Random) -> String? {
        let weights = drawSkillCardWeights(data: data, hand: handAssets).filter { $0.weight > 0 }
        if weights.isEmpty { return nil }
        return pickWeighted(weights.map { ($0.asset, $0.weight) }, random: random)
    }

    /// spec §2.8 DrawCard：抽卡 + 碎杯/重置附加 + 呕吐之吻清牌 + 灵魂下一轮候选
    public static func drawCardPhase(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                     asm: E2Assumptions = .standard) -> E2EngineState {
        var hand = state.hand
        var logs: [String] = []

        func pushCard(_ asset: String) -> Bool {
            if hand.count >= handLimit(data: data, state: state, asm: asm) { return false }
            let def = data.playerSkillByAsset[asset]
            hand.append(E2HandCard(asset: asset, remainingTurns: def?.passive == true ? 2 : nil, faceDown: false))
            return true
        }

        // 基础抽卡（实现补充假设：每轮抽 1 张）
        for _ in 0..<asm.a4_defaultDrawCountPerTurn {
            if let asset = drawOneSkillCard(data: data, handAssets: hand.map { $0.asset }, random: random) {
                if pushCard(asset) {
                    logs.append("抽卡：获得「\(data.playerSkillByAsset[asset]?.name ?? asset)」")
                }
            }
        }

        // spec §4 碎杯破局/重置一饮附加查验
        for bonus in state.pendingTrick.pendingDrawBonuses {
            for _ in 0..<bonus.count {
                if clampRoll(random) * 100 < bonus.chance {
                    if pushCard(bonus.asset) { logs.append("附加抽卡：获得查验") }
                }
            }
        }

        // spec §6 灵魂下一轮 DrawSkillItemCandidates 加权抽
        for cand in state.nextRoundBuffs.drawSkillItemCandidates {
            for _ in 0..<cand.count {
                if pushCard(cand.skill) { logs.append("灵魂加持：获得候选卡") }
            }
        }

        // spec §4 呕吐之吻：下次抽牌后手牌清空/仅剩查验
        if let replacements = state.pendingTrick.pukeyKissReplacements {
            hand = replacements.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
            logs.append(!hand.isEmpty ? "呕吐之吻：手牌仅剩 \(hand.count) 张查验" : "呕吐之吻：手牌清空")
        }

        var next = state
        next.phase = .drawCard
        next.hand = hand
        next.pendingTrick.pendingDrawBonuses = []
        next.pendingTrick.pukeyKissReplacements = nil
        next.log.append(contentsOf: logs)
        return next
    }

    // MARK: - spec §2.9 女神规则提案（A5）

    /// spec §2.9 + §5: 生成规则提案。规则池来自关卡 FamSkillItems 加权；连携按 FamSkillComboBaseChance 触发双规则。
    public static func proposeRules(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        guard state.phase == .drawCard else { return state }
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let entries = level.famSkillItems.filter { data.famRuleByAsset[$0.skill] != nil }
        if entries.isEmpty {
            var next = state
            next.phase = .ruleProposal
            next.proposedRules = []
            next.proposedChangeCost = 0
            return next
        }
        let picked = pickWeighted(entries.map { ($0, $0.weight) }, random: random)
        var rules = [picked.skill]
        let changeCost = picked.changeCost

        // spec §2 连携：FamSkillComboBaseChance（L2 0.4/L3 0.7/L4 1.0）概率触发双规则
        let comboChance = level.famSkillComboBaseChance ?? 0
        if comboChance > 0 && clampRoll(random) < comboChance && !level.famSkillCombos.isEmpty {
            let comboPool = level.famSkillCombos.filter { !$0.randomPair }
            if !comboPool.isEmpty {
                let combo = pickWeighted(comboPool.map { ($0, $0.weight) }, random: random)
                let partner = combo.skillA == picked.skill ? combo.skillB : combo.skillA
                if let partner, partner != picked.skill, data.famRuleByAsset[partner] != nil {
                    rules.append(partner)
                }
            } else {
                // bRandomPair：随机第二规则
                let others = entries.filter { $0.skill != picked.skill }
                if !others.isEmpty {
                    rules.append(pickWeighted(others.map { ($0, $0.weight) }, random: random).skill)
                }
            }
        }

        var next = state
        next.phase = .ruleProposal
        next.proposedRules = rules
        next.proposedChangeCost = changeCost
        next.log.append("女神提案规则：\(rules.map { data.famRuleByAsset[$0]?.name ?? $0 }.joined(separator: " + "))")
        return next
    }

    /// spec §2 (A5): 接受提案 —— 修饰作用于下一轮（A12 持续一轮）
    public static func acceptRuleProposal(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                          asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .ruleProposal else { return state }
        var next = state
        next.modifiers = compileModifiers(data: data, rules: state.proposedRules)
        return startRound(data: data, state: next, random: random, asm: asm)
    }

    /// spec §2 (A5): 拒绝提案 —— 无规则修饰
    public static func rejectRuleProposal(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                          asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .ruleProposal else { return state }
        var next = state
        next.modifiers = .empty()
        return startRound(data: data, state: next, random: random, asm: asm)
    }

    // MARK: - 下一轮开始

    /// spec §2 循环回到 PlayDrinkToBoard：
    /// 补杯 / 应用本轮规则修饰 / 阿斯塔龙舌兰减半 / 清理 pendingTrick 与灵魂一次性 buff
    public static func startRound(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                  asm: E2Assumptions = .standard) -> E2EngineState {
        let mods = state.modifiers
        var next = state
        next.winner = nil

        func ruleActive(_ fragment: String) -> Bool {
            mods.activeRules.contains { asset in
                data.famRuleByAsset[asset]?.abilityClasses.contains(where: { $0.contains(fragment) }) == true
            }
        }

        // spec §5 阿斯塔龙舌兰：梵的醉意减半（接受规则时结算一次）
        if ruleActive("Astakila") {
            next.bartenderAlcohol = (next.bartenderAlcohol / 2).rounded(.down)
            next.log.append("阿斯塔龙舌兰：梵醉意减半")
        }

        // spec §5 Card 族即时手牌效果
        var hand = next.hand
        if ruleActive("ChangeAllTricksRandom") {
            // 混沌诡计：全手牌随机化（恶魔之肝/烂醉除外）
            let pool = data.playerSkills.filter { !$0.passive }
            for i in hand.indices {
                guard let def = data.playerSkillByAsset[hand[i].asset], !def.passive else { continue }
                hand[i].asset = pickRandom(pool, random: random).asset
            }
            next.log.append("混沌诡计：手牌全部随机化")
        }
        if ruleActive("Hangover") {
            // 宿醉：随机手牌变烂醉（实现补充假设：随机 1 张主动卡 → 烂醉 Lv.1）
            let activeIndexes = hand.indices.filter { data.playerSkillByAsset[hand[$0].asset]?.passive != true }
            if !activeIndexes.isEmpty {
                let victimPos = pickRandom(Array(activeIndexes), random: random)
                hand[victimPos] = E2HandCard(asset: "DA_SkillItemV2_0201", remainingTurns: 2, faceDown: false)
                next.log.append("宿醉：一张手牌变为烂醉")
            }
        }
        if mods.blindShuffle {
            // 障眼洗牌：背面朝上并随机排列
            hand = hand.map { E2HandCard(asset: $0.asset, remainingTurns: $0.remainingTurns, faceDown: true) }
            shuffleInPlace(&hand, random: random)
            next.log.append("障眼洗牌：手牌背面朝上")
        } else {
            hand = hand.map { E2HandCard(asset: $0.asset, remainingTurns: $0.remainingTurns, faceDown: false) }
        }
        // 禁止：随机手牌禁用（实现补充假设：禁用一半，至少 1 张）
        if next.modifiers.sealedHandIndexes.contains(-1) || !next.modifiers.sealedHandIndexes.isEmpty {
            let sealActive = ruleActive("SealRandomTricks")
            if sealActive && !hand.isEmpty {
                let count = max(1, hand.count / 2)
                var idxs = Array(hand.indices)
                shuffleInPlace(&idxs, random: random)
                next.modifiers.sealedHandIndexes = Array(idxs.prefix(count))
                next.log.append("禁止：\(count) 张手牌被禁用")
            } else {
                next.modifiers.sealedHandIndexes = []
            }
        }
        // 限制：随机锁定一种卡
        if next.modifiers.lockedTrickType == "__pending__" {
            var distinct: [String] = []
            for h in hand where data.playerSkillByAsset[h.asset]?.passive != true {
                if !distinct.contains(h.asset) { distinct.append(h.asset) }
            }
            let locked = distinct.isEmpty ? nil : pickRandom(distinct, random: random)
            next.modifiers.lockedTrickType = locked
            if let locked {
                next.log.append("限制：只能使用「\(data.playerSkillByAsset[locked]?.name ?? locked)」")
            } else {
                next.log.append("限制：无可用卡")
            }
        }

        // spec §3 (A7): 补杯；首轮外桌面若有空位按 pattern 补 3 杯一批
        let glasses = refillGlasses(data: data, glasses: next.glasses, unlockedDrinks: next.unlockedDrinks,
                                    mods: mods, random: random, asm: asm)

        next.phase = .playDrinkToBoard
        next.turnCount = next.turnCount + 1
        next.glasses = glasses
        next.hand = hand
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.proposedRules = []
        next.proposedChangeCost = 0
        next.pendingTrick = .empty()
        // spec §6: NextRoundEffect 仅限下一轮 —— 生效后清空
        next.nextRoundBuffs = .empty()
        return next
    }

    /// 从 drawCard 阶段推进：提案规则（若玩家拒绝/接受后由 startRound 收尾）
    public static func advanceAfterDraw(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        guard state.phase == .drawCard else { return state }
        return proposeRules(data: data, state: state, random: random)
    }

    // MARK: - spec §8: 胜利后继续/离开

    /// spec §8 BustBartender：继续喝（连战）—— 梵醉意清零重新开局，玩家醉意保留
    public static func chooseContinue(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                      asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .continueOrLeave else { return state }
        let levelRoundCount = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex].rounds.count : 1
        let isFinalRound = state.roundIndex >= levelRoundCount - 1
        let nextRoundIndex = isFinalRound ? state.roundIndex : state.roundIndex + 1 // 无尽/同轮重战占位（实现补充假设）
        let glasses = dealTable(data: data, unlockedDrinks: state.unlockedDrinks, mods: .empty(), random: random, asm: asm)
        let newLimit = computeBartenderLimit(data: data, levelIndex: state.levelIndex, roundIndex: nextRoundIndex, difficulty: state.difficulty)
        var next = state
        next.phase = .playDrinkToBoard
        next.roundIndex = nextRoundIndex
        next.turnCount = 1
        next.bartenderAlcohol = 0
        next.bartenderLimit = newLimit
        next.modifiers = .empty()
        next.glasses = glasses
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.proposedRules = []
        next.winner = nil
        next.log.append("选择继续喝：梵以新上限 \(formatNumber(newLimit)) 重新入局")
        return next
    }

    /// spec §8 BustBartender：离开酒吧 —— 进入灵魂酒吧（spec §6）
    public static func chooseLeave(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .continueOrLeave else { return state }
        let offers = drawSoulOffers(data: data, state: state, appearOn: "Win", random: random, asm: asm)
        var next = state
        next.phase = .soulBar
        next.soulOffers = offers
        next.playerAlcohol = max(0, state.playerAlcohol - 4) // 实现补充假设：休息醒酒 4 点
        next.log.append("离开酒吧，进入灵魂酒吧")
        return next
    }

    // MARK: - spec §6: 灵魂系统

    /// spec §6 AppearCondition 过滤：等级/胜场/前置灵魂/特殊酒解锁数门槛
    public static func soulAvailable(data: E2GameData, soulAsset: String, state: E2EngineState) -> Bool {
        guard let soul = data.soulByAsset[soulAsset] else { return false }
        let c = soul.appearCondition
        if state.ownedSouls.contains(soulAsset) { return false }
        if let required = c.requiredSoulIDs {
            let ownedIds = state.ownedSouls.compactMap { data.soulByAsset[$0]?.id }
            if !required.allSatisfy({ ownedIds.contains($0) }) { return false }
        }
        if let minLevel = c.minGameLevel, state.levelIndex + 1 < minLevel { return false }
        if let allowed = c.allowedGameLevels, !allowed.contains(state.levelIndex + 1) { return false }
        if let winCount = c.requiredLevelWinCount, state.levelWinCount < winCount { return false }
        if let specialCount = c.requiredUnlockedSpecialDrinkCount {
            let unlocked = state.unlockedDrinks.filter { data.drinkByAsset[$0]?.isSpecial == true }.count
            if unlocked < specialCount { return false }
        }
        return true
    }

    /// spec §6 (A15): 获胜后灵魂酒吧 3 候选，按 drawWeight 加权，符合条件过滤，bGuaranteedWhenAvailable 必出现
    public static func drawSoulOffers(data: E2GameData, state: E2EngineState, appearOn: String,
                                      random: E2Random, asm: E2Assumptions = .standard) -> [String] {
        let eligible = data.souls.filter {
            soulAvailable(data: data, soulAsset: $0.asset, state: state)
                && ($0.appearOn == nil || $0.appearOn == appearOn)
        }
        var offers = eligible.filter { $0.guaranteedWhenAvailable }.map { $0.asset }
        var pool: [(asset: String, weight: Double)] = eligible
            .filter { !$0.guaranteedWhenAvailable }
            .map { (asset: $0.asset, weight: $0.drawWeight ?? asm.a15_soulDefaultWeight) }
        while offers.count < asm.a15_soulOfferCount && !pool.isEmpty {
            let candidates = pool.filter { !offers.contains($0.asset) }
            if candidates.isEmpty { break }
            let picked = pickWeighted(candidates.map { ($0.asset, $0.weight) }, random: random)
            offers.append(picked)
            if let idx = pool.firstIndex(where: { $0.asset == picked }) {
                pool.remove(at: idx)
            }
        }
        return Array(offers.prefix(asm.a15_soulOfferCount))
    }

    /// spec §6: 契约灵魂 —— AcquireEffect 即得 + PassiveEffect 常驻 + NextRoundEffect 下一轮
    public static func contractSoul(data: E2GameData, state: E2EngineState, soulAsset: String) -> E2EngineState {
        guard state.phase == .soulBar, state.soulOffers.contains(soulAsset) else { return state }
        guard let soul = data.soulByAsset[soulAsset], state.coins >= soul.requiredCoin else { return state }

        var next = state
        next.coins = state.coins - soul.requiredCoin
        next.ownedSouls.append(soulAsset)
        next.soulOffers = state.soulOffers.filter { $0 != soulAsset }
        next.log.append("契约灵魂「\(soul.name)」")

        // AcquireEffect（spec §6 契约即得）
        for key in soul.acquireEffect.grantKeyItems where !next.keyItems.contains(key) {
            next.keyItems.append(key)
        }
        for skillAsset in soul.acquireEffect.rankUpSkillItems {
            let to = soul.acquireEffect.rankUpTo ?? 1
            next.skillRankUps[skillAsset] = max(next.skillRankUps[skillAsset] ?? 0, to)
        }
        for drink in soul.acquireEffect.unlockDrinks where !next.unlockedDrinks.contains(drink) {
            next.unlockedDrinks.append(drink)
        }

        // NextRoundEffect（spec §6 仅下一轮，A14 加法叠加）
        let ne = soul.nextRoundEffect
        next.nextRoundBuffs.requiredAlcoholOffset += ne.requiredAlcoholOffset ?? 0
        next.nextRoundBuffs.alcoholMaxBonus += ne.alcoholMaxBonus ?? 0
        next.nextRoundBuffs.freeChangeCountBonus += ne.freeChangeCountBonus ?? 0
        if let mult = ne.coinGainedMultiplier {
            next.nextRoundBuffs.coinGainedMultiplier *= mult
        }
        for c in ne.drawSkillItemCandidates {
            next.nextRoundBuffs.drawSkillItemCandidates.append(
                E2DrawCandidate(skill: c.skill, weight: c.weight, count: ne.drawSkillItemCount ?? 1)
            )
        }
        next.nextRoundBuffs.specialDrinkRateBoosts.append(contentsOf: ne.specialDrinkRateBoosts)
        return next
    }

    /// 灵魂酒吧离开：推进关卡（spec §1 晋级条件检查，数据已证实）
    public static func leaveSoulBar(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                    asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .soulBar else { return state }
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let isFinalRoundOfLevel = state.roundIndex >= level.rounds.count - 1

        var nextLevelIndex = state.levelIndex
        var nextRoundIndex = state.roundIndex + 1
        if isFinalRoundOfLevel {
            // spec §1 晋级条件：钥匙/批准/胜场（数据已证实）
            if data.levels.indices.contains(state.levelIndex + 1) {
                let nextLevel = data.levels[state.levelIndex + 1]
                let hasKeys = nextLevel.advanceKeyItems.allSatisfy { state.keyItems.contains($0) }
                let scriptOk = !nextLevel.requireScriptApproval // 实现注：脚本批准属剧情层，默认放行
                let winCountOk = nextLevel.requiredLevelWinCount == nil || state.levelWinCount >= (nextLevel.requiredLevelWinCount ?? 0)
                if hasKeys && scriptOk && winCountOk {
                    nextLevelIndex = state.levelIndex + 1
                    nextRoundIndex = 0
                } else {
                    nextRoundIndex = state.roundIndex // 条件不足：重战本轮（实现补充假设）
                }
            } else {
                // 已是最后关卡：通关胜利（spec §8 / A18）
                let ending = state.difficulty == .hard ? asm.a18_endingWinHard : asm.a18_endingWinNormal
                var next = state
                next.phase = .victory
                next.winner = .player
                if !next.unlockedEndings.contains(ending) {
                    next.unlockedEndings.append(ending)
                }
                next.log.append("通关全部关卡！")
                return next
            }
        }

        let glasses = dealTable(data: data, unlockedDrinks: state.unlockedDrinks, mods: .empty(), random: random, asm: asm)
        let newLimit = computeBartenderLimit(data: data, levelIndex: nextLevelIndex, roundIndex: nextRoundIndex, difficulty: state.difficulty)
        var next = state
        next.phase = .playDrinkToBoard
        next.levelIndex = nextLevelIndex
        next.roundIndex = nextRoundIndex
        next.turnCount = 1
        next.bartenderAlcohol = 0
        next.bartenderLimit = newLimit
        next.modifiers = .empty()
        next.glasses = glasses
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.proposedRules = []
        next.winner = nil
        next.log.append("进入关卡 \(nextLevelIndex + 1) 第 \(nextRoundIndex + 1) 轮")
        return next
    }
}
