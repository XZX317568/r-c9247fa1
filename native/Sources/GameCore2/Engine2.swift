//
//  Engine2.swift
//  GameCore2 — 1:1 port of src/engine2/engine.ts (v2.1 字节码裁决版).
//
//  Pure functions, injected randomness (E2Random closure returning [0, 1)),
//  value-type state. Line-by-line correspondence with docs/engine-v2-spec.md:
//  spec §2 回合循环 / §3 牌桌 / §4 酒诡卡 / §5 女神规则 / §6 灵魂 / §7 经济 / §8 胜负
//
//  v2.1 矫正要点（对照旧版已删除的语义）：
//   - 桌面 3 杯制 + 有序回收牌堆（§2.2/§2.5），推翻 6 杯发满
//   - 骰子 1-6 开局一次定先手（§2.1，A6 证伪掷硬币）+ ping-pong 交替选杯
//   - Cheer 先梵后玩家顺序结算（§2.4，A3 证伪同时结算），呕吐之吻转移可补判梵
//   - 被动收集技能卡 + 超限强制弃牌（§2.6，A5 证伪主动抽牌阶段）
//   - 规则提案 Accept/付费 Change 两键（§2.7，A5 证伪免费拒绝）
//   - 一回合多卡连出（§2.3）+ TP 满 3 免费 3 选 1（§2.8）
//   - 失败再战梵保留 trunc(×0.1) 醉意（§2.9）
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

    /// 整数样式格式化（日志用，避免 "21.0"）
    static func formatNumber(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(v)
    }

    // MARK: - reverse §29 效果变换链（✅ 第四轮逆向破解，统一 int→int 变换器模式）

    /// reverse §29（✅ 汇编直读）：int → int 变换器 —— Drink() 的效果链元素。
    /// - offset：OffsetAlcoholResult ±Value（恶魔之肝 -1~-4 / 烂醉 +1~+4）
    /// - halveChance：ReduceAlcoholResultRandom randomPercent% 概率减免（🟡 减免取半为推断实现）
    /// - fix：FixGlassAlchool 定值覆盖
    /// Multiplier 不进链（倍率在杯数据落桌时 baked 进杯底数，reverse §29「Multiplier 消费真相」✅）；
    /// MultiplyCoin 只作用金币乘区，同样不进链。
    public enum E2AlcoholTransform {
        case offset(Double)
        case halveChance(Double)
        case fix(Double)
    }

    /// reverse §29 单变换器求值（TransformDispatcher 0x4cf45c0 的语义表实现，default native = 恒等直通）
    public static func evalTransform(_ t: E2AlcoholTransform, value: Double, random: E2Random) -> Double {
        switch t {
        case .offset(let v): return value + v
        case .fix(let v): return v
        case .halveChance(let percent):
            if percent > 0 && clampRoll(random) * 100 < percent {
                return (value / 2).rounded(.towardZero)
            }
            return value
        }
    }

    /// reverse §29（✅ 汇编直读 PerDrinkAlcohol 0x4da7430）单杯醉意变换链：
    /// 1. 输入 clamp(-99, +99)（ebp=0x63/-0x63 双 clamp 直读）
    /// 2. 未消耗杯（consumed=false）：**最大值聚合** —— 逐个变换后仅当 newV > alcohol 才采纳
    ///    （`cmp eax,edi; jle skip` 序列直读；每次迭代输入也重 clamp ±99）。
    ///    ⚠️ 语义反直觉：负向变换在此路径恒惰性。汇编直读 ✅，🟡 实机验证待做（reverse §29/§30 标注）。
    ///    已消耗杯（consumed=true）：串联覆盖 —— 逐个变换直取最后值。
    /// 3. 尾处理：负值归零（cmovs 直读）+ clamp(-99, +99)。
    public static func applyAlcoholTransforms(baseAlcohol: Double, transforms: [E2AlcoholTransform],
                                              consumed: Bool, random: E2Random) -> Double {
        var alcohol = max(-99, min(99, baseAlcohol.rounded(.towardZero)))
        if consumed {
            for t in transforms {
                let input = max(-99, min(99, alcohol))
                alcohol = evalTransform(t, value: input, random: random)
            }
        } else {
            for t in transforms {
                let input = max(-99, min(99, alcohol))
                let newV = evalTransform(t, value: input, random: random)
                if newV > alcohol { alcohol = newV } // reverse §29 ✅🟡：只增不减 —— max 聚合
            }
        }
        return max(0, max(-99, min(99, alcohol)))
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

    /// reverse §25 GetHandLimit / §10（A10 裁决）：手牌上限 = DT_PlayerLevelStatus 等级表
    /// （数据已证实：L1=2 / L2-5=3 / L6-10=4 / L11-15=5 / L16-19=6 / L20=7）
    /// + 灵魂 HandLimitBonus 加法叠加（+0x234 + +0x250 反汇编直读）。
    public static func handLimitForLevel(data: E2GameData, level: Int) -> Int {
        guard let row = levelRow(data: data, level: level) else {
            // 表缺失兜底沿用旧曲线（native 表缺失默认 20 级但行数据无源 —— 实现补充假设）
            if level <= 1 { return 2 }
            if level <= 5 { return 3 }
            if level <= 10 { return 4 }
            if level <= 15 { return 5 }
            if level <= 19 { return 6 }
            return 7
        }
        return row.handLimit
    }
    public static func handLimit(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Int {
        var bonus = 0
        for s in state.ownedSouls {
            bonus += data.soulByAsset[s]?.passiveEffect.handLimitBonus ?? 0
        }
        return handLimitForLevel(data: data, level: state.playerLevel) + bonus
    }

    // MARK: - reverse §20/§21/§25：玩家成长系统

    /// reverse §20.3 GetMaxPlayerLevel：表行数驱动，表缺失默认 20（实证），clamp [1, max]
    public static func levelRow(data: E2GameData, level: Int) -> E2PlayerLevelRow? {
        data.playerLevelByLevel[max(1, min(data.maxPlayerLevel, level))]
    }

    /// reverse §20.2 xpCost 选择（实证直读）：困难/挑战用 row[+0xc] 列，负数回退 row[+8] 普通列
    public static func xpCostOfLevel(data: E2GameData, level: Int, hard: Bool) -> Int {
        guard let row = levelRow(data: data, level: level) else { return 0 }
        if hard && row.xpToThisLevelHard >= 0 { return row.xpToThisLevelHard }
        return row.xpToThisLevel
    }

    /// reverse §20.3 GetXPToNextLevel（实证）：累计 Σ xpCost(1..playerLevel) + xpCost(playerLevel+1) − totalXP
    public static func xpToNextLevel(data: E2GameData, playerLevel: Int, totalXP: Int, hard: Bool) -> Int {
        if playerLevel >= data.maxPlayerLevel { return 0 }
        var sum = 0
        for lv in 1...playerLevel { sum += xpCostOfLevel(data: data, level: lv, hard: hard) }
        let nextCost = xpCostOfLevel(data: data, level: playerLevel + 1, hard: hard)
        return max(0, sum + nextCost - totalXP)
    }

    /// reverse §20.4 GetLevelUpParamDiff（实证）：两行逐字段差分 —— 成长画面数据源
    public static func levelUpParamDiff(data: E2GameData, fromLv: Int, toLv: Int) -> E2LevelUpParamDiff? {
        guard let from = levelRow(data: data, level: fromLv),
              let to = levelRow(data: data, level: toLv), toLv > fromLv else { return nil }
        typealias R = E2LevelUpParamDiff.ParamRange
        return E2LevelUpParamDiff(
            fromLevel: fromLv, toLevel: toLv,
            alcoholMax: R(from: from.alcoholMax, to: to.alcoholMax),
            handLimit: R(from: from.handLimit, to: to.handLimit),
            trickCount: R(from: from.trickCount, to: to.trickCount),
            lp: R(from: from.lp, to: to.lp),
            soulCapacity: R(from: from.soulCapacity, to: to.soulCapacity),
            soulVariety: R(from: from.soulVariety, to: to.soulVariety)
        )
    }

    /// reverse §21：LP 上限 = 等级表 LP 列（[+0x248] 由等级表写入，实证）
    public static func lpMaxForLevel(data: E2GameData, level: Int) -> Int {
        levelRow(data: data, level: level)?.lp ?? 0
    }

    /// reverse §25 GetSoulCapacity（thunk 内联 [+0x264] 直读 ✅）。
    /// 消费点推断·中置信：持有魂数上限（contractSoul 拒绝点）。
    public static func soulCapacityForLevel(data: E2GameData, level: Int) -> Int {
        levelRow(data: data, level: level)?.soulCapacity ?? 3
    }

    /// reverse §25 GetSoulVariety（thunk 内联 [+0x268] 直读 ✅）。
    /// 消费点推断·低置信：灵魂候选池按种类数截断（见 drawSoulOffers）。
    public static func soulVarietyForLevel(data: E2GameData, level: Int) -> Int {
        levelRow(data: data, level: level)?.soulVariety ?? 7
    }

    /// reverse §25 GetInitialActiveTrickCount（clamp([+0x278]+[+0x27c], 0, 5) ✅）。
    /// 消费点推断·低置信：开局手牌（asm.initialHand 固定 2 张）之外追加抽取的随机卡数。
    public static func initialTrickCount(data: E2GameData, level: Int) -> Int {
        guard let row = levelRow(data: data, level: level) else { return 0 }
        return max(0, min(5, row.trickCount))
    }

    /// 开局手牌 = asm.initialHand 固定卡 + 等级表 TrickCount 张随机主动卡（推断·低置信消费点；卡池按 randomDrawRate 加权）
    public static func buildInitialHand(data: E2GameData, level: Int, asm: E2Assumptions, random: E2Random) -> [E2HandCard] {
        var hand = asm.initialHand.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
        let extra = initialTrickCount(data: data, level: level)
        if extra > 0 {
            let pool: [(item: String, weight: Double)] = data.playerSkills
                .filter { !$0.passive && $0.randomDrawRate > 0 }
                .map { (item: $0.asset, weight: $0.randomDrawRate) }
            var i = 0
            while i < extra && hand.count < 5 && !pool.isEmpty {
                let picked = pickWeighted(pool, random: random)
                hand.append(E2HandCard(asset: picked, remainingTurns: nil, faceDown: false))
                i += 1
            }
        }
        return hand
    }

    /// reverse §20.1/§20.3：AddBattleXP（实证主体）——
    /// XP = 本场饮酒量 1:1 无系数饱和累加。推断·中置信：胜负都加 XP（native AddBattleXP 纯累加实证；
    /// 败北侧 ApplyGameOverGrowth ❌ 未展开；CS 注释「败北不弹成长画面」仅指画面）。
    /// 升级处理：跨级连升；六参数按表增量写入（reverse §22 三层模型实证）。
    @discardableResult
    public static func settleBattleXP(data: E2GameData, state: E2EngineState, showGrowthScreen: Bool) -> (state: E2EngineState, diff: E2LevelUpParamDiff?) {
        let amount = max(0, state.battleAlcoholConsumed)
        guard amount > 0 else { return (state, nil) }
        // reverse §20.1：clamp(+amount, 0, int32max) 饱和累加
        let totalXPWide = Int64(state.totalXP) + Int64(amount)
        let totalXP = Int(max(Int64(0), min(Int64(Int32.max), totalXPWide)))
        let hard = state.difficulty == .hard
        var level = state.playerLevel
        // 跨级连升
        while level < data.maxPlayerLevel && xpToNextLevel(data: data, playerLevel: level, totalXP: totalXP, hard: hard) <= 0 {
            level += 1
        }
        var next = state
        next.totalXP = totalXP
        guard level > state.playerLevel,
              let fromRow = levelRow(data: data, level: state.playerLevel),
              let toRow = levelRow(data: data, level: level) else {
            return (next, nil)
        }
        let diff = levelUpParamDiff(data: data, fromLv: state.playerLevel, toLv: level)
        // reverse §20.4/§22：表 alcoholMax 增量累加进 playerLimitBase（保留冷静等既有修正 ——
        // 表 L1=15 与 InitialAlcoholMax=14 不同字段裁决：14 经 SetAlcoholMax 写修正项 = 15+(−1)，reverse §22）
        // LP 升级时按增量补当前值（推断·中置信 —— 写值路径未展开）
        next.playerLevel = level
        next.playerLimitBase = state.playerLimitBase + Double(toRow.alcoholMax - fromRow.alcoholMax)
        next.lp = max(0, min(toRow.lp, state.lp + (toRow.lp - fromRow.lp)))
        next.log.append("战斗经验 +\(amount)（累计 \(totalXP)）→ 等级 \(state.playerLevel) → \(level)！")
        // 胜利必弹成长画面（CS 注释实证）；败北不弹（CS 注释口径）
        let report = showGrowthScreen ? diff : nil
        next.growthReport = report
        next.growthReportPending = report != nil
        return (next, report)
    }

    /// 成长画面关闭（UI 在胜利后展示 growthReport，确认后调用）
    public static func dismissGrowthReport(state: E2EngineState) -> E2EngineState {
        guard state.growthReportPending else { return state }
        var next = state
        next.growthReportPending = false
        next.growthReport = nil
        return next
    }

    /// reverse §21 DecreaseLP（impl 0x4e06390 实证）：SetLP([+0x244] − 1) 无脑减 1 —— LP>0 判定在调用方
    public static func decreaseLP(state: E2EngineState) -> E2EngineState {
        var next = state
        next.lp = max(0, state.lp - 1)
        return next
    }

    /// reverse §21 ResetLP（impl 0x4e0d560 实证主体）：SetLP([+0x248]) 回满。
    /// 🟡 ResetLP 前半段条件分支（酒神模式？）未展开，按主路径实现。
    public static func resetLP(data: E2GameData, state: E2EngineState) -> E2EngineState {
        var next = state
        next.lp = max(0, lpMaxForLevel(data: data, level: state.playerLevel))
        return next
    }

    /// reverse §3：native finite_or_1 —— 费用乘区 float 若为非有限数或 <0 则按 1.0 计
    public static func finiteOrOne(_ v: Double) -> Double {
        v.isFinite && v >= 0 ? v : 1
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
    /// Rule/Bottle/Card 三族统一叠加进 RoundModifiers。
    public static func compileModifiers(data: E2GameData, rules: [String], magnitudeScale: Double = 1) -> E2RoundModifiers {
        var mods = E2RoundModifiers.empty()
        for asset in rules {
            guard let rule = data.famRuleByAsset[asset] else { continue }
            mods.activeRules.append(asset)
            // spec §5 (A13): EventMagnitude 为倍率系数
            let magnitude = (rule.eventMagnitude ?? 2) * magnitudeScale
            for ability in rule.abilityClasses {
                if ability.contains("MultiplyGlassAlcohol") {
                    // spec §5 双倍/三倍：硬币、度数、梵诡进度 ×2/×3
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

    // MARK: - spec §3/§2.5: 3 杯制桌面 + 有序回收牌堆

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

    static func makeGlass(drink: E2DrinkDef, id: Int) -> E2Glass {
        // spec §2.6（字节码裁决）：普通 AdditionalSkills 抽卡改为喝酒时被动抽取，上桌不再预抽。
        E2Glass(
            id: id,
            drinkAsset: drink.asset,
            alcohol: drink.alcohol,
            baseAlcohol: drink.alcohol,
            revealed: false,
            consumed: false,
            specialSkill: drink.additionalSpecialSkill
        )
    }

    /// 按 DrinkDeckPatterns（3 杯一批强弱配比，数据已证实）抽一杯候选酒
    static func drawBatchDrink(data: E2GameData, pool: [E2DrinkDef], pattern: E2DeckPattern, slotInBatch: Int,
                               random: E2Random, asm: E2Assumptions) -> E2DrinkDef {
        let weakPool = pool.filter { $0.alcohol <= asm.weakAlcoholThreshold }
        let strongPool = pool.filter { $0.alcohol > asm.weakAlcoholThreshold }
        let wantStrong = slotInBatch < pattern.strongCount
        let list = wantStrong ? strongPool : weakPool
        let fallback = pool.first ?? data.drinks[0]
        if !list.isEmpty { return pickRandom(list, random: random) }
        return pickRandom(pool.isEmpty ? [fallback] : pool, random: random)
    }

    /// spec §2.5（字节码裁决）：构建有序牌堆。
    /// ShuffleDrinkDeck(5) + TakeDrinkFromDeck 语义：牌堆为有序候选，补杯从堆顶取。
    /// DrinkDeckPatterns 是 3 杯一批的强弱配比（A7 方向证实）；牌堆规模为实现补充假设（asm.deckBatchCount）。
    public static func buildDeck(data: E2GameData, unlockedDrinks: [String], mods: E2RoundModifiers,
                                 random: E2Random, asm: E2Assumptions = .standard) -> [String] {
        let pool = candidatePool(data: data, unlockedDrinks: unlockedDrinks, mods: mods)
        var deck: [String] = []
        for _ in 0..<asm.deckBatchCount {
            let pattern = pickWeighted(data.drinkDeckPatterns.map { ($0, $0.weight) }, random: random)
            for slot in 0..<3 {
                deck.append(drawBatchDrink(data: data, pool: pool, pattern: pattern, slotInBatch: slot, random: random, asm: asm).asset)
            }
        }
        // spec §2.5 ShuffleDrinkDeck(5)：洗牌
        shuffleInPlace(&deck, random: random)
        return deck
    }

    /// spec §2.5 AddDrinkToDeckRandom：喝掉/换下的酒随机插回牌堆（不是丢弃）
    public static func addDrinkToDeckRandom(deck: [String], drinkAsset: String, random: E2Random) -> [String] {
        let pos = Int(clampRoll(random) * Double(deck.count + 1))
        var next = deck
        next.insert(drinkAsset, at: min(pos, next.count))
        return next
    }

    /// 从牌堆顶取一杯；空了则重新构建（实现补充假设：牌堆循环使用，原作 native 行为未知）。
    /// 返回 (drinkAsset, newDeck)。
    public static func takeDrinkFromDeck(data: E2GameData, deck: [String], unlockedDrinks: [String], mods: E2RoundModifiers,
                                         random: E2Random, asm: E2Assumptions = .standard) -> (String, [String]) {
        if deck.isEmpty {
            let rebuilt = buildDeck(data: data, unlockedDrinks: unlockedDrinks, mods: mods, random: random, asm: asm)
            return (rebuilt[0], Array(rebuilt.dropFirst()))
        }
        return (deck[0], Array(deck.dropFirst()))
    }

    /// 上桌：转换规则在 serve 时应用（spec §3 上桌/饮用时变身）
    static func serveGlass(data: E2GameData, drinkAsset: String, id: Int, unlockedDrinks: [String], random: E2Random) -> E2Glass {
        let base = data.drinkByAsset[drinkAsset] ?? data.drinks[0]
        let transformed = applyTransformRules(data: data, drink: base, unlockedDrinks: unlockedDrinks, random: random)
        return makeGlass(drink: transformed, id: id)
    }

    /// spec §2.2/§2.5（字节码裁决，A7 部分证实）：桌面 3 杯制。
    /// 开局固定 Drink Options[0..2] 三杯上桌——推翻旧版 6 杯发满；模板「3强3弱」等 6 杯构成无消费点，不再使用。
    public static func dealTable(data: E2GameData, deck: [String], unlockedDrinks: [String], mods: E2RoundModifiers,
                                 random: E2Random, asm: E2Assumptions = .standard) -> (glasses: [E2Glass], deck: [String]) {
        var rest = deck
        var glasses: [E2Glass] = []
        for i in 0..<3 {
            let (asset, nextDeck) = takeDrinkFromDeck(data: data, deck: rest, unlockedDrinks: unlockedDrinks, mods: mods, random: random, asm: asm)
            rest = nextDeck
            glasses.append(serveGlass(data: data, drinkAsset: asset, id: i, unlockedDrinks: unlockedDrinks, random: random))
        }
        return (glasses, rest)
    }

    /// spec §2.5（字节码裁决）：每轮结算后补满 3 杯一批——空位从牌堆顶补。
    public static func refillGlasses(data: E2GameData, glasses: [E2Glass], deck: [String], unlockedDrinks: [String],
                                     mods: E2RoundModifiers, random: E2Random, asm: E2Assumptions = .standard) -> (glasses: [E2Glass], deck: [String]) {
        var result = glasses
        var rest = deck
        for slot in result.indices where result[slot].consumed {
            let (asset, nextDeck) = takeDrinkFromDeck(data: data, deck: rest, unlockedDrinks: unlockedDrinks, mods: mods, random: random, asm: asm)
            rest = nextDeck
            result[slot] = serveGlass(data: data, drinkAsset: asset, id: slot, unlockedDrinks: unlockedDrinks, random: random)
        }
        return (result, rest)
    }

    // spec §3: 阿斯塔龙舌兰度数 = 梵当前醉意（bAlcoholFollowsBartender 数据已证实）
    static func followsBartenderAlcohol(data: E2GameData, glass: E2Glass, bartenderAlcohol: Double) -> Double {
        if data.drinkByAsset[glass.drinkAsset]?.alcoholFollowsBartender == true {
            return bartenderAlcohol
        }
        return glass.alcohol
    }

    // MARK: - spec §2: 战斗初始化与回合循环

    /// spec §2.1（A6 证伪）：掷骰子 1-6，≥4 玩家先手。仅战斗开始掷一次，整场不变。
    /// 注：GA_SkillEffect_FixCoinFlipResult 技能资产在语义目录中不存在（全目录 grep 无命中），不实现强制 6。
    public static func rollDice(_ random: E2Random) -> Int {
        1 + Int(clampRoll(random) * 6)
    }

    public static func newBattle(data: E2GameData, levelIndex: Int = 0, roundIndex: Int = 0,
                                 difficulty: E2Difficulty = .normal, random: E2Random = e2SystemRandom,
                                 asm: E2Assumptions = .standard) -> E2EngineState {
        // spec §2.1：骰子决定先手，全场一次
        let diceRoll = rollDice(random)
        let roundStarter: E2RoundStarter = diceRoll >= 4 ? .player : .bartender
        let mods = E2RoundModifiers.empty()
        let unlockedDrinks = data.initialUnlockedDrinks
        // spec §2.5：ShuffleDrinkDeck(5) 建堆 + 开局上 3 杯（1stCheers 循环 3 次 TakeDrinkFromDeck）
        var deck = buildDeck(data: data, unlockedDrinks: unlockedDrinks, mods: mods, random: random, asm: asm)
        let dealt = dealTable(data: data, deck: deck, unlockedDrinks: unlockedDrinks, mods: mods, random: random, asm: asm)
        deck = dealt.deck
        return E2EngineState(
            phase: .playDrinkToBoard,
            difficulty: difficulty,
            levelIndex: levelIndex,
            roundIndex: roundIndex,
            turnCount: 1,
            playerAlcohol: 0, // spec §2.9：玩家醉意每场清零
            bartenderAlcohol: 0,
            playerLimitBase: data.initialAlcoholMax,
            bartenderLimit: computeBartenderLimit(data: data, levelIndex: levelIndex, roundIndex: roundIndex, difficulty: difficulty),
            coins: 0,
            glasses: dealt.glasses,
            playerGlassIds: [],
            bartenderGlassIds: [],
            unlockedDrinks: unlockedDrinks,
            hand: buildInitialHand(data: data, level: 1, asm: asm, random: random),
            skillRankUps: [:],
            ownedSouls: [],
            keyItems: [],
            levelWinCount: 0,
            tpTrack: 0,
            modifiers: mods,
            proposedRules: [],
            proposedChangeCost: 0,
            pendingTrick: .empty(),
            nextRoundBuffs: .empty(),
            soulOffers: [],
            diceRoll: diceRoll,
            roundStarter: roundStarter,
            isFirstCheer: true,
            waitingOn: nil,
            drinkDeck: deck,
            rerollCount: 0,
            famRuleChangeCount: 0,
            tpCardOptions: [],
            discardReturnPhase: nil,
            lastBattleLost: false,
            winner: nil,
            unlockedEndings: [],
            messages: [],
            log: ["ダイスの目：\(diceRoll)（\(roundStarter == .player ? "玩家" : "梵")先手）"],
            negaPulse: E2NegaPulseState(enabled: asm.negaPulseEnabled, minAlcohol: asm.negaPulseMinAlcohol)
        )
    }

    /// reverse §3（GetCoinChangeFamRuleCost 已逆向✅）：
    /// 重掷费用 = floor(coinMult1 × coinMult2 × max(0, rerollCount − freeN) × RerollCostBase)，线性递增。
    /// freeN = 免费重掷次数（native 兜底默认 10 —— asm.freeRerollDefault；灵魂 FreeChangeCountBonus 累加）。
    /// A1 裁决：L1 RerollCostBase=0 → 乘法自然归零恒免费，无需特判。
    public static func rerollCost(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let freeN = max(0, asm.freeRerollDefault + freeChangeCount(data: data, state: state))
        let count = max(0, max(0, state.rerollCount) - freeN)
        let raw = max(0, Double(count) * rerollCostBase(data: data, state: state, asm: asm))
        let cost = (raw * finiteOrOne(asm.coinMult2) * finiteOrOne(asm.coinMult1)).rounded(.down)
        return min(max(cost, 0), 2147483647)
    }

    /// 重掷费用基数：关卡数据已证实（L2=20/L3=30/L4=40/L5=50，L5 round11+ 覆写 60）；L1 无 base（A1 仍未定）
    public static func rerollCostBase(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let idx = min(state.roundIndex, level.rounds.count - 1)
        if level.rounds.indices.contains(idx), level.rounds[idx].rerollCostBaseOverride > 0 {
            return level.rounds[idx].rerollCostBaseOverride
        }
        return level.rerollCostBase ?? asm.a1_level1RerollCost
    }

    /// spec §2.2（字节码裁决）：重掷实体行为 = ShuffleDrinkDeck(5) + TakeDrinkFromDeck + AddGlassToBoard
    /// —— 一次一杯换杯（实现补充假设：随机选桌面一杯替换，被换下的酒随机插回牌堆）。
    /// 扣费 AddCoin(-cost) → rerollCount+1 → 重算费用。钱不够禁按（返回原状态+日志）。
    public static func rerollBoard(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .playDrinkToBoard else { return state }
        let costValue = rerollCost(data: data, state: state, asm: asm)
        let cost = Int(costValue)
        if state.coins < cost {
            var denied = state
            denied.log.append("重掷失败：硬币不足（需 \(formatNumber(costValue))）") // spec §2.2 钱不够禁按
            return denied
        }
        // reverse §3：免费次数按 rerollCount − freeN 计数消费，无需单独扣减 buff 字段
        // ShuffleDrinkDeck(5)：重洗整堆
        var deck = state.drinkDeck
        shuffleInPlace(&deck, random: random)
        let (asset, rest) = takeDrinkFromDeck(data: data, deck: deck, unlockedDrinks: state.unlockedDrinks,
                                              mods: state.modifiers, random: random, asm: asm)
        deck = rest
        // 随机换桌面一杯
        let openSlots = state.glasses.filter { !$0.consumed }.map { $0.id }
        let slot = openSlots.isEmpty ? 0 : pickRandom(openSlots, random: random)
        if let replaced = state.glasses.first(where: { $0.id == slot }) {
            deck = addDrinkToDeckRandom(deck: deck, drinkAsset: replaced.drinkAsset, random: random)
        }
        var glasses = state.glasses
        for i in glasses.indices where glasses[i].id == slot {
            glasses[i] = serveGlass(data: data, drinkAsset: asset, id: slot, unlockedDrinks: state.unlockedDrinks, random: random)
        }
        var next = state
        next.glasses = glasses
        next.drinkDeck = deck
        next.coins = state.coins - cost
        next.rerollCount = state.rerollCount + 1
        next.log.append("重掷换掉 \(slot + 1) 号杯，费用 \(formatNumber(costValue))")
        return next
    }

    /// reverse §6（CalcDrinkDeckBonus 已逆向✅，0x4de9e50）：
    /// v = Σ杯酒精 + 5×特殊杯数；
    /// 同酒精值杯数×2 ≥ 总杯数 → trunc(v × 1.5)（"同酒过半"）；
    /// 全部相同 → v × 2（"全同酒"，不叠加 ×1.5，jump table 单槽覆盖）；
    /// 再 floor × 双费用乘区（finite_or_1）。
    /// 实现注：Σ杯酒精取 baseAlcohol（上桌时原始度数，native 读 drink 资产 +0x4c）。
    /// 🟡 ratio槽==3（×2）与"全同"的对应为逆向推断（reverse §6 标注），按"全部相同"实现。
    public static func calcDrinkDeckBonus(data: E2GameData, glasses: [E2Glass], asm: E2Assumptions = .standard) -> Double {
        let active = glasses.filter { !$0.consumed }
        if active.isEmpty { return 0 }
        var v: Double = 0
        var counts: [Int: Int] = [:]
        for g in active {
            v += g.baseAlcohol
            if data.drinkByAsset[g.drinkAsset]?.isSpecial == true { v += 5 }
            let key = Int((g.baseAlcohol * 100).rounded()) // 度数为 Double，按 1/100 精度归并（数据均为整数度）
            counts[key, default: 0] += 1
        }
        let maxSame = counts.values.max() ?? 0
        let total = active.count
        if maxSame == total {
            v = v * 2 // 全同酒 ×2（不叠加 ×1.5）
        } else if maxSame * 2 >= total {
            v = (v * 1.5).rounded(.towardZero) // 同酒过半 ×1.5（trunc）
        }
        if v <= 0 { return 0 }
        let result = (v * finiteOrOne(asm.coinMult1) * finiteOrOne(asm.coinMult2)).rounded(.down)
        return min(max(result, 0), 2147483647)
    }

    /// spec §2.2→2.3：Accept 上桌 → 结算桌面构成奖励 → 进入出牌阶段。
    /// 先手已在战斗开始由骰子决定（§2.1），此处不再掷硬币（A6 证伪）。
    public static func acceptBoard(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .playDrinkToBoard else { return state }
        let bonus = calcDrinkDeckBonus(data: data, glasses: state.glasses, asm: asm)
        var next = state
        next.phase = .selectTrickCard
        next.coins = state.coins + Int(bonus)
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.log.append("接受桌面\(bonus > 0 ? "，构成奖励 +\(formatNumber(bonus)) 硬币（CalcDrinkDeckBonus 占位）" : "")")
        return next
    }

    // MARK: - spec §2.1：ping-pong 选杯

    /// 玩家本轮需选杯数（双杯双饮 2，碎杯跳过 0）
    public static func playerPickQuota(state: E2EngineState) -> Int {
        if state.pendingTrick.skipPlayerSelect { return 0 }
        return state.pendingTrick.doubleDrink ? 2 : 1
    }

    /// 梵本轮需选杯数（错乱之钟 2）
    public static func bartenderPickQuota(state: E2EngineState) -> Int {
        state.pendingTrick.madnessBell ? 2 : 1
    }

    /// spec §2.1（字节码裁决）：本轮第一杯谁先选。
    /// 1stCheers 固定玩家先选一杯（CustomDeck→1stCheers）；之后按骰子先手。
    /// 实现注：骰子与 1stCheers 的关系裁决存疑——采用「第一场第一杯玩家先选，之后按骰子先手」（asm.firstCheerPlayerFirst）。
    public static func roundFirstPicker(state: E2EngineState, asm: E2Assumptions = .standard) -> E2RoundStarter {
        if state.isFirstCheer && asm.firstCheerPlayerFirst { return .player }
        return state.roundStarter
    }

    /// spec §2.1 ping-pong：已选数量少的一方先选；平手由本轮先手决定。
    public static func nextPicker(state: E2EngineState, asm: E2Assumptions = .standard) -> E2RoundStarter? {
        let pq = playerPickQuota(state: state)
        let bq = bartenderPickQuota(state: state)
        let pDone = state.playerGlassIds.count >= pq
        let bDone = state.bartenderGlassIds.count >= bq
        if pDone && bDone { return nil }
        if pDone { return .bartender }
        if bDone { return .player }
        if state.playerGlassIds.count < state.bartenderGlassIds.count { return .player }
        if state.bartenderGlassIds.count < state.playerGlassIds.count { return .bartender }
        return roundFirstPicker(state: state, asm: asm)
    }

    /// spec §2.1（A2 证实）：酒保选杯 RandomIntegerInRange(0, len-1) 均匀随机，无权重/读心/难度调节。
    public static func bartenderPickOne(state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        let available = state.glasses.filter {
            !$0.consumed && !state.playerGlassIds.contains($0.id) && !state.bartenderGlassIds.contains($0.id)
        }
        if available.isEmpty { return state }
        let pick = pickRandom(available, random: random)
        var next = state
        next.bartenderGlassIds.append(pick.id)
        return next
    }

    /// 进入选杯阶段（出牌结束或强制转选杯时调用）。
    /// 引擎自动推进梵的回合（均匀随机），直到轮到玩家或双方选齐锁定。
    public static func enterGlassSelection(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                           asm: E2Assumptions = .standard) -> E2EngineState {
        var next = state
        next.phase = .selectGlass
        // 碎杯破局：玩家配额 0 时玩家视为已完成
        while true {
            guard let picker = nextPicker(state: next, asm: asm) else {
                next.waitingOn = nil
                return lockSelections(data: data, state: next, random: random, asm: asm)
            }
            if picker == .bartender {
                let before = next.bartenderGlassIds.count
                next.waitingOn = .bartender
                next = bartenderPickOne(state: next, random: random)
                if next.bartenderGlassIds.count == before { break } // 无杯可选，防死循环
                continue
            }
            next.waitingOn = .player // 等玩家 selectGlass
            return next
        }
        next.waitingOn = nil
        return lockSelections(data: data, state: next, random: random, asm: asm)
    }

    /// 旧 API 兼容：一次性为梵选满配额（测试/工具用）
    public static func bartenderPick(state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        let quota = bartenderPickQuota(state: state)
        var next = state
        while next.bartenderGlassIds.count < quota {
            let before = next.bartenderGlassIds.count
            next = bartenderPickOne(state: next, random: random)
            if next.bartenderGlassIds.count == before { break }
        }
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
        // reverse §11 码8：费用检查复用 GetTrickUseCoinCost（递增税制闭环）
        if state.modifiers.trickTax && state.coins < Int(trickUseCoinCost(state: state, asm: asm)) {
            return "诡计税：硬币不足"
        }
        return nil
    }

    /// reverse §4（GetTrickUseCoinCost 已逆向✅）：诡计税 = 已用卡数 > 0 时
    /// floor(coinMult × trickTaxBase × 已用卡数)，未用卡 = 0 —— 递增税制，A17"每卡固定10"证伪。
    /// 🟡 trickTaxBase 数据资产字段（obj+0x1c）未在语义目录直存，默认 1.0。
    public static func trickUseCoinCost(state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        if state.trickUseCount <= 0 { return 0 }
        return max(0, (finiteOrOne(asm.coinMult1) * finiteOrOne(asm.trickTaxBase) * Double(state.trickUseCount)).rounded(.down))
    }

    /// spec §4: 使用主动卡。targetGlassId 为目标杯（查验/恶魔的祝福/天堂地狱/碎杯破局）。
    /// 每张卡按 rank（A9 醉意阈值判定）实现真实语义。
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

        // reverse §4（A17 证伪，递增税制）：税 = floor(coinMult × taxBase × 已用卡数)，用卡前结算；
        // 用卡后 trickUseCount +1 → 下一张更贵
        let tax = state.modifiers.trickTax ? Int(trickUseCoinCost(state: state, asm: asm)) : 0

        var next = state
        next.coins = state.coins - tax
        next.trickUseCount = state.trickUseCount + 1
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

            // spec §4 双杯双饮：选两杯喝（SelectGlassTwice 标记，减半概率由 ReduceAlcoholResultRandom 提供）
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
                for _ in 0..<drunkCount {
                    if next.hand.count < handLimit(data: data, state: next, asm: asm) {
                        next.hand.append(E2HandCard(asset: liverAsset, remainingTurns: 2, faceDown: false))
                    }
                }
                next.log.append("兴奋剂：获得 \(drunkCount) 张恶魔之肝")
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

        // reverse §23：每张诡卡的本场使用计数（trick[+0xac] 实证，key=卡 asset）
        next.trickUseCounts[card.asset] = (next.trickUseCounts[card.asset] ?? 0) + 1

        // A11/END06 自灭（CS_EVENT_END06_00 实证「1 試合で 3 回」；native reverse §23：
        // 阈值 min(16, SelfDestructUseCount=3)，trick 归属资产 = DA_MainGameRule.SelfDestructTrick 数据已证实）。
        // 超用 → 醉意上限压到 0 → IsTrickOveruseSelfDestructPending 检出（[+0x12c]≤0 实证）。
        // 🟡 压上限中间链路未完全展开，保守实现：超用即压 playerLimitBase 到 0 并置 pending，
        // 当次用卡直接终局结算（原作触发点在次轮グラス選択の頭 —— 触发时机简化，次数阈值实证）。
        let uses = next.trickUseCounts[card.asset] ?? 0
        if card.asset == asm.cooldownTrickAsset {
            next.cooldownUseCount = uses
        }
        let selfDestructTrick = data.selfDestructTrickAsset ?? asm.cooldownTrickAsset
        if asm.a11_selfDestructEnabled && card.asset == selfDestructTrick
            && uses >= min(16, data.selfDestructUseCount > 0 ? data.selfDestructUseCount : asm.cooldownSelfDestructCount) {
            let ending = "T_ENDING_050"
            if !next.unlockedEndings.contains(ending) { next.unlockedEndings.append(ending) }
            next.playerLimitBase = 0 // reverse §23：超用惩罚 —— 醉意上限压到 0（🟡 中间链路近似）
            next.selfDestructPending = true
            next.phase = .gameOver
            next.winner = .goddess
            next.lastBattleLost = true
            next.log.append("冷静第 \(uses) 次使用——醉意上限归零，冰锥自灭！END_050 SELF-POLLUTION（A11/§23 实证链）")
            return next
        }

        // spec §2.3/§4 bForceMoveToSelectGlass：用后直接进入选杯，不可再出卡（出牌循环终止）
        if skill.forceMoveToSelectGlass {
            return enterGlassSelection(data: data, state: next, random: random, asm: asm)
        }
        // spec §2.3（字节码裁决 Restart V2）：否则一回合可出多张卡 —— 保持 selectTrickCard 阶段，
        // 由玩家显式 passTrick 或无可用卡（trickUseError 全失败）时进入选杯。
        // IsTrickOveruseSelfDestructPending 为 native（§11-9），低优先未实现（asm.a11_selfDestructEnabled）。
        return next
    }

    /// spec §2.3→2.1：玩家显式 pass，结束出牌进入 ping-pong 选杯
    public static func passTrick(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                 asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .selectTrickCard else { return state }
        return enterGlassSelection(data: data, state: state, random: random, asm: asm)
    }

    /// spec §2.1（字节码裁决）：ping-pong 玩家选杯。
    /// 一方选完即检查双方是否齐：齐 → 锁定结算（SelectedGlassBoth）；未齐 → 自动推进梵的回合，轮到玩家则等待。
    public static func selectGlass(data: E2GameData, state: E2EngineState, glassId: Int,
                                   random: E2Random = e2SystemRandom, asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .selectGlass, state.waitingOn == .player else { return state }
        guard let glass = state.glasses.first(where: { $0.id == glassId }), !glass.consumed else { return state }
        if state.playerGlassIds.contains(glassId) || state.bartenderGlassIds.contains(glassId) { return state }

        var next = state
        next.playerGlassIds.append(glassId)
        // 玩家选完一杯 → 继续 ping-pong：自动执行梵的回合直至锁定或再次轮到玩家
        return continuePingPong(data: data, state: next, random: random, asm: asm)
    }

    /// ping-pong 推进循环：梵出手自动化，玩家出手交还 UI
    static func continuePingPong(data: E2GameData, state: E2EngineState, random: E2Random, asm: E2Assumptions) -> E2EngineState {
        var next = state
        while true {
            guard let picker = nextPicker(state: next, asm: asm) else {
                next.waitingOn = nil
                return lockSelections(data: data, state: next, random: random, asm: asm)
            }
            if picker == .bartender {
                let before = next.bartenderGlassIds.count
                next.waitingOn = .bartender
                next = bartenderPickOne(state: next, random: random)
                if next.bartenderGlassIds.count == before {
                    next.waitingOn = nil
                    return lockSelections(data: data, state: next, random: random, asm: asm) // 无杯可选兜底
                }
                continue
            }
            next.waitingOn = .player
            return next
        }
    }

    /// spec §2.1 SelectedGlassBoth：双方选齐锁定，进入 Cheer 结算（OnGlassSelected → SetSelectionEnabled(false)，出牌无回路）
    static func lockSelections(data: E2GameData, state: E2EngineState, random: E2Random, asm: E2Assumptions = .standard) -> E2EngineState {
        resolveCheer(data: data, state: state, random: random, asm: asm)
    }

    // MARK: - spec §2.4 Cheer 结算核心（字节码裁决：A3 证伪，顺序结算）

    /// spec §2.4（字节码裁决，严格按序实现）：
    /// 1. 取杯求和：每杯醉意 = trunc(杯度数 × EffectToDrink.Multiplier)，逐杯累加，每人最多 2 杯
    ///    （实现注：per-glass EffectToDrink 倍率体系在本引擎以 modifiers.magnitude 占位——native 黑盒 §11-1/§11-11）
    /// 2. 先 Apply Drink Bartender（一次调用传整批）→ IsBustedBartender
    /// 3. 演出间隔（引擎无计时，略）
    /// 4. 后 Apply Drink Player → IsBustedPlayer；且 IsBustedBartender OR= 梵 native bBusted
    ///    （呕吐之吻转移等导致玩家结算补判梵 —— 字节码确认的 OR 语义）
    /// 5. Busted 分派：玩家爆优先判、双倒最内层 —— 玩家爆+梵爆 → BustBoth；仅玩家 → BustPlayer；仅梵 → BustBartender
    /// 6. 无人爆 → Back to Deck()：喝过的酒随机插回牌堆（spec §2.5，不消失）
    public static func resolveCheer(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                    asm: E2Assumptions = .standard) -> E2EngineState {
        let mods = state.modifiers
        let limit = playerLimit(data: data, state: state)

        let playerGlasses = state.playerGlassIds.compactMap { id in state.glasses.first(where: { $0.id == id }) }
        let bartenderGlasses = state.bartenderGlassIds.compactMap { id in state.glasses.first(where: { $0.id == id }) }

        // ---- 第一步：Apply Drink Bartender（先梵后玩家） ----
        var bartenderSum: Double = 0
        for g in bartenderGlasses {
            // 每杯 trunc(alcohol × multiplier) 逐杯累加（spec §2.4 字节码 [12318-13132]）
            bartenderSum += (followsBartenderAlcohol(data: data, glass: g, bartenderAlcohol: state.bartenderAlcohol) * mods.magnitude).rounded(.towardZero)
        }
        // spec §5 恶魔谕令：梵喝酒降醉意
        if mods.famDrinkReducesAlcohol { bartenderSum = -bartenderSum }
        var bartenderAlcohol = max(0, state.bartenderAlcohol + bartenderSum)
        var bartenderBust = bartenderAlcohol >= state.bartenderLimit
        // spec §5 终杯宣告：只能被超醉（上限+10）打倒，否则恢复到上限-6（实现注：恢复时机在 native Drink() 内，此处结算时应用）
        if bartenderBust && mods.overkillOnlyFinish && bartenderAlcohol < state.bartenderLimit + 10 {
            bartenderBust = false
            bartenderAlcohol = max(0, state.bartenderLimit - 6)
        }

        // ---- 第二步：Apply Drink Player（reverse §29 统一效果变换链，✅ 第四轮逆向） ----
        // 每杯独立走 int→int 变换链（修正 v2.1 的「总额叠加」错误实现——native 是 per-glass 变换后逐杯累加）。
        // 变换器收集：被动卡 OffsetAlcoholResult（恶魔之肝/烂醉）+ 双杯双饮减免（ReduceAlcoholResultRandom）。
        // 聚合语义（✅ 汇编直读，🟡 实机验证待做）：未消耗杯 max 聚合（只增不减）/ 已消耗杯串联覆盖，
        // 由 asm.drinkGlassesUseMaxAggregation 裁决喝下杯的路径归属（见 assumptions 注释）。
        // Multiplier 不进链（reverse §29 ✅：倍率 baked 进整数底数 —— 恶魔的祝福/SelectGlass_MultiplyAlcohol
        // 已是 g.alcohol 整数乘法；mods.magnitude 为轮级规则修饰沿用「乘进杯底数」实现）。
        var passiveTransforms: [E2AlcoholTransform] = []
        for handCard in state.hand {
            guard let def = data.playerSkillByAsset[handCard.asset], def.passive else { continue }
            let offset = def.ranks.first?.effects.first(where: { $0.effectClass.contains("OffsetAlcoholResult") })?.params["value"]?.e2Number ?? 0
            if offset != 0 { passiveTransforms.append(.offset(offset)) }
        }
        if state.pendingTrick.doubleDrink && state.pendingTrick.doubleDrinkHalveChance > 0 {
            // reverse §29：ReduceAlcoholResultRandom 是链内变换器（per-glass），
            // 修正 v2.1 的「总额减半」错误实现 —— 每杯独立判定。
            passiveTransforms.append(.halveChance(state.pendingTrick.doubleDrinkHalveChance))
        }
        let useMaxAggregation = asm.drinkGlassesUseMaxAggregation

        var playerSum: Double = 0
        var tpGained: Double = 0
        for g in playerGlasses {
            let def = data.drinkByAsset[g.drinkAsset]
            var alcohol: Double
            if def?.ignorePerGlassAlcoholEffects == true {
                // spec §3 水免疫单杯效果（数据已证实）：跳过整个变换链；倍率为轮级规则修饰仍应用（实现注）
                alcohol = (g.baseAlcohol * mods.magnitude).rounded(.towardZero)
            } else {
                let base = (followsBartenderAlcohol(data: data, glass: g, bartenderAlcohol: state.bartenderAlcohol) * mods.magnitude).rounded(.towardZero)
                alcohol = applyAlcoholTransforms(baseAlcohol: base, transforms: passiveTransforms, consumed: !useMaxAggregation, random: random)
            }
            playerSum += alcohol
            // spec §2.8（A8 证实）：TP 累加在 native Drink() 内，推测按酒 TP 1-3 字段 —— 按此实现（asm.tpPerGlass）
            // reverse §28 裁决：TP 纯整数加法无任何倍率，不存在 TP 加倍（原任务书误读）。
            if asm.tpPerGlass { tpGained += def?.tp ?? 0 }
        }

        // ---- reverse §28（✅ 第四轮破解）：NegaPulse 演出武装（ArmForDrinkAnimation → 门函数 0x4df8d60） ----
        // 门：enabled && alcoholSum >= minAlcohol(=DA_NegaPulse.MinAlcohol=5，与 Drink() 烈酒标志 5 互证)。
        // 双倍规则 tag 命中时蓝图传 alcoholSum=0 → 演出静默（不是 TP 加倍！TP 加倍机制不存在 —— §28 裁决）。
        // 🟡 tag 具体规则归属仍在蓝图层未还原，本引擎按「度数倍率规则（magnitude>1）生效」作为隐藏开关近似（推断·低置信）；
        // alcoholSum 取玩家本轮饮量（呕吐之吻转移前的杯变换和，推断·低置信）。纯视觉：只写状态供 UI 播放。
        var negaPulse = state.negaPulse
        let alcoholSum = mods.magnitude > 1 ? 0 : max(0, playerSum)
        if mods.magnitude > 1 && playerSum > 0 {
            negaPulse.suppressedCount += 1
        }
        if negaPulse.enabled && alcoholSum >= negaPulse.minAlcohol {
            negaPulse.fireCount += 1
            negaPulse.lastMagnitude = max(0, alcoholSum)
        }

        // spec §5 梵的祝福：不喝度数比梵更高的酒则玩家上限 -10
        var playerLimitPenalty: Double = 0
        if mods.playerMaxDownUnlessStronger && !playerGlasses.isEmpty && !bartenderGlasses.isEmpty {
            let playerBest = playerGlasses.map { followsBartenderAlcohol(data: data, glass: $0, bartenderAlcohol: state.bartenderAlcohol) }.max() ?? 0
            let bartenderBest = bartenderGlasses.map { followsBartenderAlcohol(data: data, glass: $0, bartenderAlcohol: state.bartenderAlcohol) }.max() ?? 0
            if playerBest <= bartenderBest { playerLimitPenalty = 10 }
        }

        // spec §4 呕吐之吻：本回合上升的全部醉意转移给梵 —— 玩家结算时可能补判梵（字节码 OR 语义的来源之一）
        var transfer: Double = 0
        if state.pendingTrick.pukeyKiss && playerSum > 0 {
            transfer = playerSum
            playerSum = 0
            // 补判梵：转移后重新检查梵爆杯（spec §2.4: IsBustedBartender OR= 梵.DrinkerStatus.bBusted）
            if !bartenderBust {
                let afterTransfer = max(0, bartenderAlcohol + transfer)
                if afterTransfer >= state.bartenderLimit {
                    if mods.overkillOnlyFinish && afterTransfer < state.bartenderLimit + 10 {
                        bartenderAlcohol = max(0, state.bartenderLimit - 6)
                    } else {
                        bartenderBust = true
                        bartenderAlcohol = afterTransfer
                    }
                } else {
                    bartenderAlcohol = afterTransfer
                }
            }
        }

        let playerAlcohol = max(0, state.playerAlcohol + playerSum)
        let playerLimitFinal = max(1, limit - playerLimitPenalty)
        let playerBust = playerAlcohol >= playerLimitFinal

        // ---- 酒杯回收：spec §2.5 Back to Deck —— 双方喝掉的每杯 AddDrinkToDeckRandom 随机插回牌堆 ----
        let consumedIds = state.playerGlassIds + state.bartenderGlassIds
        var glasses = state.glasses
        for i in glasses.indices where consumedIds.contains(glasses[i].id) {
            glasses[i].consumed = true
            glasses[i].revealed = true
        }
        var deck = state.drinkDeck
        for id in consumedIds {
            if let g = state.glasses.first(where: { $0.id == id }) {
                deck = addDrinkToDeckRandom(deck: deck, drinkAsset: g.drinkAsset, random: random)
            }
        }

        // ---- spec §2.6（字节码裁决）：被动收集技能卡 —— 仅玩家喝下的酒产卡，双杯独立 ----
        var hand = state.hand
        var logs: [String] = []
        let currentLimit = handLimit(data: data, state: state, asm: asm)
        // reverse §10（A10 裁决✅）：满手后新抽技能静默丢弃不入牌；
        // AllowOverLimit 路径（TP 3选1/灵魂注入等）可绕过，超限后走弃牌流程
        func pushCard(_ asset: String, allowOverLimit: Bool) {
            if !allowOverLimit && hand.count >= currentLimit {
                logs.append("手牌已满（上限 \(currentLimit)）：「\(data.playerSkillByAsset[asset]?.name ?? asset)」被丢弃")
                return
            }
            let def = data.playerSkillByAsset[asset]
            hand.append(E2HandCard(asset: asset, remainingTurns: def?.passive == true ? 2 : nil, faceDown: false))
        }
        func pushOverLimit(_ asset: String) { pushCard(asset, allowOverLimit: true) }
        for g in playerGlasses {
            guard let def = data.drinkByAsset[g.drinkAsset] else { continue }
            // 1. reverse §5+§9（GetAdditionalSkillRandom 已逆向✅）：轮盘赌加权抽 —— 必抽一张（无百分比空门）；
            //    每多一张同名卡在手，权重 × HandCountDrawDecay^张数（DA 0.7，pow 底数 clamp [0.01,1]，A4 裁决为真）；
            //    totalWeight ≤ 0 时均匀随机兜底。
            if !def.additionalSkills.isEmpty {
                let entries: [(skill: String, weight: Double)] = def.additionalSkills
                    .filter { data.playerSkillByAsset[$0.skill] != nil }
                    .map { entry in
                        let skill = data.playerSkillByAsset[entry.skill]!
                        let baseWeight = max(0, entry.weight)
                        // reverse §9：decay 缺失按 1.0（不衰减，native "if v0 >= 1.0: return weight"）
                        let decay = min(1, max(0.01, skill.handCountDrawDecay ?? 1))
                        let dups = hand.filter { $0.asset == entry.skill }.count
                        let weight = dups == 0 ? baseWeight : baseWeight * pow(decay, Double(dups))
                        return (skill: entry.skill, weight: weight)
                    }
                if !entries.isEmpty {
                    let totalWeight = entries.reduce(0.0) { $0 + $1.weight }
                    var pick: String
                    if totalWeight <= 0 {
                        pick = entries[min(entries.count - 1, Int(clampRoll(random) * Double(entries.count)))].skill // 均匀随机兜底
                    } else {
                        var roll = clampRoll(random) * totalWeight
                        var picked: String? = nil
                        for entry in entries {
                            roll -= entry.weight
                            if roll < 0 { picked = entry.skill; break }
                        }
                        pick = picked ?? entries[entries.count - 1].skill
                    }
                    let beforeLen = hand.count
                    pushCard(pick, allowOverLimit: false)
                    if hand.count > beforeLen {
                        logs.append("被动收集：喝下「\(def.name)」获得「\(data.playerSkillByAsset[pick]?.name ?? pick)」")
                    }
                }
            }
            // 2. AdditionalSpecialSkill 非空 → 必给，无概率（spec §2.6；同受手牌上限约束 —— reverse §10）
            if let special = def.additionalSpecialSkill, data.playerSkillByAsset[special] != nil {
                let beforeLen = hand.count
                pushCard(special, allowOverLimit: false)
                if hand.count > beforeLen {
                    logs.append("特殊附带：获得「\(data.playerSkillByAsset[special]?.name ?? special)」")
                }
            }
        }
        // 3. DrawCardEffects（卡效果注入的抽卡，如碎杯破局/重置一饮附加查验）：全量加入后清空（spec §2.6 Array_Clear）
        //    同受手牌上限约束（reverse §10 静默丢弃）；TP 3选1/灵魂注入属 AllowOverLimit 路径不受影响
        for bonus in state.pendingTrick.pendingDrawBonuses {
            for _ in 0..<bonus.count {
                if clampRoll(random) * 100 < bonus.chance {
                    pushCard(bonus.asset, allowOverLimit: false)
                    logs.append("附加抽卡：获得查验")
                }
            }
        }
        // spec §6 灵魂下一轮 DrawSkillItemCandidates
        for cand in state.nextRoundBuffs.drawSkillItemCandidates {
            for _ in 0..<cand.count {
                pushOverLimit(cand.skill)
                logs.append("灵魂加持：获得候选卡")
            }
        }
        // spec §4 呕吐之吻：下次抽牌后手牌清空/仅剩查验
        if let replacements = state.pendingTrick.pukeyKissReplacements {
            hand = replacements.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
            logs.append(!hand.isEmpty ? "呕吐之吻：手牌仅剩 \(hand.count) 张查验" : "呕吐之吻：手牌清空")
        }

        // 被动卡 2 回合消失（数据已证实 AutoRemoveRemainTurn=2）：本轮饮酒结算后计数衰减
        hand = agePassiveCards(hand)

        var log = state.log
        log.append("Cheer：梵先饮 \(bartenderSum >= 0 ? "+" : "")\(formatNumber(bartenderSum)) → \(formatNumber(bartenderAlcohol))/\(formatNumber(state.bartenderLimit))；玩家后饮 \(playerSum >= 0 ? "+" : "")\(formatNumber(playerSum)) → \(formatNumber(playerAlcohol))/\(formatNumber(playerLimitFinal))")
        if transfer > 0 { log.append("呕吐之吻：\(formatNumber(transfer)) 醉意转移给梵") }
        if playerLimitPenalty > 0 { log.append("梵的祝福：玩家上限 -10") }
        log.append(contentsOf: logs)

        var base = state
        base.playerAlcohol = playerAlcohol
        base.bartenderAlcohol = bartenderAlcohol
        base.negaPulse = negaPulse
        // reverse §20.1：本场饮酒量饱和累加（反向修正如冷静的 −8 不扣减已喝总量 —— 按增量正向累计，推断·低置信）
        let consumedWide = Int64(state.battleAlcoholConsumed) + Int64(max(0, playerSum))
        base.battleAlcoholConsumed = Int(max(Int64(0), min(Int64(Int32.max), consumedWide)))
        base.playerLimitBase = max(1, state.playerLimitBase - playerLimitPenalty)
        base.glasses = glasses
        base.drinkDeck = deck
        base.hand = hand
        base.tpTrack = state.tpTrack + tpGained
        base.isFirstCheer = false // 1stCheers 首杯已消费（spec §2.1）
        base.waitingOn = nil
        base.pendingTrick.pendingDrawBonuses = [] // spec §2.6 Array_Clear
        base.pendingTrick.pukeyKissReplacements = nil
        base.log = log

        // ---- spec §2.4 第 8 步：Busted 检查分派 —— 玩家爆优先判、双倒最内层（严格按字节码嵌套方向） ----
        if playerBust {
            // reverse §21 LP 消费场景之一（推断·中置信，native 消费点未证实）：「爆杯免败」——
            // 有残机时扣 1 LP 免除本场败北，醉意压回上限的半数以下继续战斗。
            // 依据：reverse §21「DecreaseLP 无脑减 1、LP>0 判定在调用方」+ 残机街机语义。
            // 双倒（梵同时爆杯）不免败 —— 免的是「玩家单方醉倒」，推断·低置信。
            if !bartenderBust && state.lp > 0 && asm.lpRevivesOnBust {
                var revived = base
                revived.lp = state.lp - 1
                revived.playerAlcohol = max(0, (playerLimitFinal / 2).rounded(.down))
                revived.winner = nil
                revived.log.append("爆杯！残机 -1（剩 \(state.lp - 1)）免除败北，醉意压回 \(formatNumber(revived.playerAlcohol))")
                if revived.hand.count > handLimit(data: data, state: revived, asm: asm) {
                    revived.phase = .discardMode
                    revived.discardReturnPhase = .ruleProposal
                    return revived
                }
                return proposeRules(data: data, state: revived, random: random)
            }
            // spec §6.5 END05：超醉（≥上限+10，推断·低置信阈值）败北 —— 楼梯摔死抽选资格标记
            let overkill = playerAlcohol >= playerLimitFinal + asm.overkillThreshold
            if bartenderBust {
                // BustBoth：双倒平手
                return finishGame(data: data, base, winner: .draw, asm: asm, overkill: overkill)
            }
            // BustPlayer：失败
            return finishGame(data: data, base, winner: .goddess, asm: asm, overkill: overkill)
        }
        if bartenderBust {
            // reverse §20.1/§20.4：XP 结算 + 升级写值 —— 胜利必弹成长画面（CS 注释实证）。
            // XP = 本场饮酒量 1:1；跨级连升；六参数按表增量写入（含醉意基础上限与 LP）。
            let xp = settleBattleXP(data: data, state: base, showGrowthScreen: true)
            let base2 = xp.state
            // spec §2.10 BustBartender：胜利 + CalcVictoryCoinReward（§11-2 native 黑盒占位）+ 继续/离开选择
            let reward = victoryReward(state: base2, asm: asm) // reverse §2：醉意取结算后值
            // 呕吐之吻转移爆杯判定（CS_EVENT_GoddessFragment_00 实证「ピューキーキスを使ったラウンドで勝つ」）。
            let kissFinish = transfer > 0 && state.pendingTrick.pukeyKiss
            // 超醉胜利判定（EVE_080 依据，CS_EVENT_080_00 实证：LEVEL3 以降 overkill 勝利）
            let overkillWin = state.levelIndex >= 2 && bartenderAlcohol >= state.bartenderLimit + asm.overkillThreshold
            var next = base2
            next.coins = state.coins + Int(reward)
            next.winner = .player
            next.levelWinCount = state.levelWinCount + 1
            next.lastBattleLost = false
            if overkillWin {
                next.searchMeta.overkillWins += 1
                // CS_EVENT_080_00 实证 @SetFamInRoom true：超醉胜利后梵闭门不出
                // —— 探索中吧台凳不可坐、房门交互点出现。消除途径：「出来た」/ 一夜情翌晨谈。
                next.famInRoom = true
                next.log.append("梵摇摇晃晃地躲进了自己的房间——房门从里面锁上了（@SetFamInRoom true，CS_EVENT_080_00 实证）")
            }
            next.log.append("梵醉倒！胜利奖励 +\(formatNumber(reward)) 硬币（CalcVictoryCoinReward 占位）")
            // 女神碎片吐出（CS_EVENT_GoddessFragment_00 实证链）：引擎层直接入 keyItems，事件经触发器排队
            if kissFinish && !next.keyItems.contains(asm.goddessFragmentKey) {
                next.keyItems.append(asm.goddessFragmentKey)
                next.fragmentJustSpat = true
                next.log.append("呕吐之吻终结：梵吐出了女神的碎片！（EVE_GoddessFragment 实证链）")
            }
            // LEVEL4 最终胜利 → 命运选择待决（CS_EVENT_230_00 实证：3 勝目のあと運命を選ぶ → END_080/090）
            if state.levelIndex == 3 && next.levelWinCount >= 3 {
                next.fateChoicePending = true
            }
            // 数据已证实（KeyItemsReturnedOnWin）：本关胜场达标后归还被没收的钥匙。
            // 只从 confiscatedKeys 恢复 —— 从未被没收（即从未拥有过）的钥匙不凭空发放。
            let curLevel = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
            for entry in curLevel.keyItemsReturnedOnWin where next.levelWinCount >= entry.levelWinCount {
                let returned = entry.keyItems.filter { next.confiscatedKeys.contains($0) && !next.keyItems.contains($0) }
                if !returned.isEmpty {
                    next.keyItems.append(contentsOf: returned)
                    next.confiscatedKeys.removeAll { returned.contains($0) }
                    next.log.append("钥匙归还：\(returned.joined(separator: "、"))（本关胜利 \(next.levelWinCount) 场）")
                }
            }
            // spec §2.8（A8 证实并精确化）：ChoiseSkillItem 检查 TotalTP==3 → 清零 + 免费 3 选 1 技能卡
            // 存疑点：字节码仅此一处检查，推测 TP 仅在胜利结算时结算（spec §2.8）
            if next.tpTrack >= 3 {
                next.phase = .tpCardChoice
                next.tpTrack = 0
                next.tpCardOptions = drawTpCardOptions(data: data, random: random)
                next.log.append("梵诡 TP 满 3：免费 3 选 1 技能卡")
                return next
            }
            next.phase = .continueOrLeave
            // spec §2.6：手牌超限 → EnterDiscardMode 强制弃牌
            if next.hand.count > handLimit(data: data, state: next, asm: asm) {
                next.phase = .discardMode
                next.discardReturnPhase = .continueOrLeave
            }
            return next
        }

        // 未分胜负：进入规则提案（spec §2.7 SuggestChangeRules —— DrawCard 已是被动收集，无主动抽牌阶段）
        var next = base
        next.winner = nil
        if next.hand.count > handLimit(data: data, state: next, asm: asm) {
            // spec §2.6 手牌超限：先强制弃牌，再回到规则提案
            next.phase = .discardMode
            next.discardReturnPhase = .ruleProposal
            return next
        }
        return proposeRules(data: data, state: next, random: random)
    }

    /// 被动卡回合衰减：remainingTurns-1，归零消失（spec §4，数据 AutoRemoveRemainTurn=2）
    public static func agePassiveCards(_ hand: [E2HandCard]) -> [E2HandCard] {
        hand.compactMap { h in
            guard let remaining = h.remainingTurns else { return h }
            let aged = remaining - 1
            return aged > 0 ? E2HandCard(asset: h.asset, remainingTurns: aged, faceDown: h.faceDown) : nil
        }
    }

    /// reverse §2（CalcVictoryCoinReward 已逆向✅，A16 正式证伪）：
    /// 胜利硬币 = floor(coinMult × (双方醉意和 + min(5, X)))，再 clamp int32。
    /// 🟡 X 语义未定（native [+0x2d0][+0xd0]，疑为剩余回合/连击类计数；对象缺失兜底 5、上限 5）
    /// —— 保守按 native 兜底 5 实现（asm.victoryBonusDefault）。
    /// 🟡 coinMult 为通用费用乘区（finite_or_1），无双倍规则叠加证据；
    /// 灵魂 coinGainedMultiplier 属本引擎灵魂层修饰，叠乘保留。
    public static func victoryReward(state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let x = min(asm.victoryBonusCap, asm.victoryBonusDefault)
        // reverse §2：双方醉意读取的是结算后 DrinkerStatus[+0x124] —— 调用方须传结算后状态
        let total = (state.playerAlcohol + state.bartenderAlcohol) * asm.coinMult1 + x * asm.coinMult1
        let floored = max(0, total.rounded(.down))
        return (floored * state.nextRoundBuffs.coinGainedMultiplier).rounded()
    }

    /// spec §2.8（A15 证实 3 候选）：TP 免费 3 选 1 的候选抽取 —— 加权在 native，占位按 randomDrawRate 加权取 3 张不重复主动卡
    public static func drawTpCardOptions(data: E2GameData, random: E2Random = e2SystemRandom) -> [String] {
        let pool = data.playerSkills
            .filter { !$0.passive && $0.randomDrawRate > 0 }
            .map { (asset: $0.asset, weight: $0.randomDrawRate) }
        var options: [String] = []
        var rest = pool
        while options.count < 3 && !rest.isEmpty {
            let pickedAsset = pickWeighted(rest.map { ($0.asset, $0.weight) }, random: random)
            options.append(pickedAsset)
            if let idx = rest.firstIndex(where: { $0.asset == pickedAsset }) {
                rest.remove(at: idx)
            }
        }
        return options
    }

    /// spec §2.8：TP 满 3 免费 3 选 1 —— 选定后加入手牌，随后进入继续/离开选择
    public static func chooseTpCard(data: E2GameData, state: E2EngineState, index: Int,
                                    asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .tpCardChoice else { return state }
        guard state.tpCardOptions.indices.contains(index) else { return state }
        let asset = state.tpCardOptions[index]
        let def = data.playerSkillByAsset[asset]
        var next = state
        next.hand.append(E2HandCard(asset: asset, remainingTurns: def?.passive == true ? 2 : nil, faceDown: false))
        next.tpCardOptions = []
        next.phase = .continueOrLeave
        next.log.append("梵诡选卡：获得「\(def?.name ?? asset)」")
        if next.hand.count > handLimit(data: data, state: next, asm: asm) {
            next.phase = .discardMode
            next.discardReturnPhase = .continueOrLeave
        }
        return next
    }

    /// spec §2.6（字节码裁决）：手牌超限强制弃牌 —— EnterDiscardMode 等待 OnDiscardConfirmed。
    /// 玩家手动弃牌弃到上限内；上限数值在 native（A10 仍未定，占位 asm.a10_handLimitBase）。
    public static func discardCards(data: E2GameData, state: E2EngineState, indexes: [Int],
                                    random: E2Random = e2SystemRandom, asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .discardMode else { return state }
        var unique: [Int] = []
        for i in indexes where i >= 0 && i < state.hand.count && !unique.contains(i) {
            unique.append(i)
        }
        if unique.isEmpty { return state }
        let hand = state.hand.enumerated().filter { !unique.contains($0.offset) }.map { $0.element }
        var next = state
        next.hand = hand
        next.log.append("弃牌：弃掉 \(unique.count) 张")
        if hand.count <= handLimit(data: data, state: next, asm: asm) {
            // 弃到上限内 → 回到原流程（ruleProposal 时重新生成提案）
            let returnPhase = next.discardReturnPhase ?? .ruleProposal
            next.discardReturnPhase = nil
            if returnPhase == .ruleProposal {
                return proposeRules(data: data, state: next, random: random)
            }
            next.phase = returnPhase
            return next
        }
        return next
    }

    static func finishGame(data: E2GameData, _ state: E2EngineState, winner: E2Winner, asm: E2Assumptions, overkill: Bool = false) -> E2EngineState {
        // reverse §20.1：败北/平手也结算 XP 与升级写值 —— native AddBattleXP 与胜负无关是纯累加（实证），
        // 败北侧走 ApplyGameOverGrowth（❌ 内部未展开）；CS 注释「败北不弹成长画面」仅指画面
        // —— XP 照加、参数照升，growthReport 不弹（推断·中置信）。
        var next = settleBattleXP(data: data, state: state, showGrowthScreen: false).state
        // spec §8 + (A18): 结局解锁点沿用原型
        let ending = winner == .draw ? asm.a18_endingDraw : asm.a18_endingLose
        next.phase = .gameOver
        next.winner = winner
        // spec §2.9：玩家失败 —— 标记以在再战时为梵保留 trunc(×0.1) 醉意
        if winner == .goddess { next.lastBattleLost = true }
        // spec §6.5 END05：超醉败北资格（overkill 时累计，仅败北计数 —— 平手不计入超醉败北，推断）
        if winner == .goddess && overkill {
            next.lastDefeatWasOverkill = true
            next.searchMeta.overkillDefeats += 1
        } else {
            next.lastDefeatWasOverkill = false
        }
        if !next.unlockedEndings.contains(ending) {
            next.unlockedEndings.append(ending)
        }
        next.log.append(winner == .draw ? "双双醉倒，平手" : "玩家醉倒，失败\(winner == .goddess && overkill ? "（超醉 overkill）" : "")")
        return next
    }

    // MARK: - spec §2.7 女神规则提案（字节码裁决：A5 证伪，Accept/付费 Change 两键）

    /// reverse §15（GetFamRuleChangeCost 已逆向✅🟡）：换规则费用 =
    /// floor(当前提案条目自带 ChangeCost × coinMult1 × coinMult2)。
    /// DA 实测：单规则 50-300，combo 140-350 —— 不是统一常数。
    /// 🟡 "换的次数越多越贵"递增细则未完全确认（[+0x678] 计数参与但乘法结构 🟡）
    /// —— 保守实现仅条目价 × 乘区，不加次数递增。
    /// 双规则提案取两者 max（🟡 实现补充：native 对组合按 combo 条目价，此处无双规则条目时兜底）。
    public static func famRuleChangeCost(data: E2GameData, state: E2EngineState, asm: E2Assumptions = .standard) -> Double {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        var entryCost: Double? = nil
        if state.proposedRules.count >= 2 {
            // 组合提案：查 combo 条目 ChangeCost
            let a = state.proposedRules[0]
            let b = state.proposedRules[1]
            if let combo = level.famSkillCombos.first(where: {
                ($0.skillA == a && $0.skillB == b) || ($0.skillA == b && $0.skillB == a)
            }) {
                entryCost = combo.changeCost
            }
        }
        if entryCost == nil {
            let costs = state.proposedRules.compactMap { r in
                level.famSkillItems.first(where: { $0.skill == r })?.changeCost
            }
            entryCost = costs.max() ?? asm.famRuleChangeFallbackCost
        }
        return max(0, ((entryCost ?? 0) * finiteOrOne(asm.coinMult1) * finiteOrOne(asm.coinMult2)).rounded(.down))
    }

    /// reverse §13（SelectRandomFamSkillItem + 连携 已逆向✅🟡）：
    /// 1. 候选权重 = entryWeight × scalingMult（FamAlcoholHalfDouble → 梵醉意过半权重 ×2）
    ///    —— 醉意百分比门槛检查（ruleAvail）的 [+0x150] 归属 🟡 未确认，保守不做门槛过滤
    /// 2. 连携判定：P(combo) = FamSkillComboBaseChance(L2=0.4) × 梵醉意比例，
    ///    与 [0,1) 均匀随机比较；触发 → 从 combos 加权抽（组合整体成提案）；未触发 → 单规则轮盘赌
    /// 每轮 Cheer 后自动提案（状态链 DrawCard → SuggestChangeRules）。
    public static func proposeRules(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom) -> E2EngineState {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let entries = level.famSkillItems.filter { data.famRuleByAsset[$0.skill] != nil }
        if entries.isEmpty {
            var next = state
            next.phase = .ruleProposal
            next.proposedRules = []
            next.proposedChangeCost = 0
            return next
        }

        // reverse §13：scalingMult —— HalfDouble 且梵醉意*2 ≥ 上限 → 权重 ×2
        let halfDrunk = state.bartenderAlcohol * 2 >= state.bartenderLimit
        let scaled: [(entry: E2FamSkillEntry, weight: Double)] = entries.map { entry in
            let mult: Double = entry.weightScaling == "FamAlcoholHalfDouble" && halfDrunk ? 2 : 1
            return (entry: entry, weight: max(0, entry.weight) * mult)
        }

        var rules: [String]
        // reverse §13：连携概率 = 基础率 × 梵醉意比例（clamp01）
        let comboChance = min(1, max(0, level.famSkillComboBaseChance ?? 0))
        let drunkRatio = state.bartenderLimit > 0
            ? min(1, max(0, state.bartenderAlcohol / state.bartenderLimit))
            : 0
        let combos = level.famSkillCombos.filter { c in
            !c.randomPair && c.skillA != nil && c.skillB != nil
                && data.famRuleByAsset[c.skillA!] != nil && data.famRuleByAsset[c.skillB!] != nil
        }
        if comboChance * drunkRatio > clampRoll(random) && !combos.isEmpty {
            let combo = pickWeighted(combos.map { ($0, $0.weight) }, random: random)
            rules = [combo.skillA!, combo.skillB!]
        } else {
            rules = [pickWeighted(scaled.map { ($0.entry, $0.weight) }, random: random).skill]
        }

        var next = state
        next.phase = .ruleProposal
        next.proposedRules = rules
        next.log.append("女神提案规则：\(rules.map { data.famRuleByAsset[$0]?.name ?? $0 }.joined(separator: " + "))")
        next.proposedChangeCost = famRuleChangeCost(data: data, state: next)
        return next
    }

    /// spec §2.7（字节码裁决）：Accept —— 只有 Accept 路径有 ApplyFamSkill。
    /// 修饰作用于下一轮（A12 持续一轮仍未定，占位）
    public static func acceptRuleProposal(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                          asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .ruleProposal else { return state }
        var next = state
        next.modifiers = compileModifiers(data: data, rules: state.proposedRules)
        return startRound(data: data, state: next, random: random, asm: asm)
    }

    /// spec §2.7（字节码裁决，A5 证伪）：Change —— 没有免费拒绝路径，只有付费更换。
    /// PayFamRuleChangeCost() 扣硬币（native §11-6，占位 famRuleChangeCost）→ 重新提案；
    /// 钱不够（GetCoin() < GetFamRuleChangeCost()）禁按 —— 返回原状态+日志。
    public static func changeRuleProposal(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                          asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .ruleProposal else { return state }
        let costValue = famRuleChangeCost(data: data, state: state, asm: asm)
        let cost = Int(costValue)
        if state.coins < cost {
            var denied = state
            denied.log.append("换规则失败：硬币不足（需 \(formatNumber(costValue))）")
            return denied
        }
        var paid = state
        paid.coins = state.coins - cost
        paid.famRuleChangeCount = state.famRuleChangeCount + 1
        paid.log.append("付费更换规则 -\(cost) 硬币")
        return proposeRules(data: data, state: paid, random: random)
    }

    // MARK: - 下一轮开始

    /// spec §2 循环回到 PlayDrinkToBoard：
    /// - 补杯（A7 pattern 补 3 杯一批）
    /// - 应用本轮规则修饰（A12 持续一轮）：Bottle 已在 candidatePool、Card 族即时处理手牌
    /// - 阿斯塔龙舌兰：梵醉意减半
    /// - 清理 pendingTrick 与灵魂下一轮一次性 buff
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

        // spec §2.5（字节码裁决）：补满 3 杯一批 —— 空位从牌堆顶补
        let refilled = refillGlasses(data: data, glasses: next.glasses, deck: next.drinkDeck,
                                     unlockedDrinks: next.unlockedDrinks, mods: mods, random: random, asm: asm)

        next.phase = .playDrinkToBoard
        next.turnCount = next.turnCount + 1
        next.glasses = refilled.glasses
        next.drinkDeck = refilled.deck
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

    // MARK: - spec §2.10/§8: 胜利后继续/离开

    /// 开启一场新战斗（连战/下一轮/再战共用）：重掷骰子（spec §2.1）、1stCheers 复位、
    /// 玩家醉意每场清零（spec §2.9 数据证实 SetCurrentAlcohol(0)）、重建牌堆上 3 杯
    /// spec §6.5 探索模式桥接：败北再战（同关同轮）需要复用 openBattle —— 包内内部入口
    public static func openBattleExposed(data: E2GameData, state: E2EngineState, levelIndex: Int, roundIndex: Int,
                                         bartenderAlcohol: Double, random: E2Random, asm: E2Assumptions, logMsg: String) -> E2EngineState {
        openBattle(data: data, state: state, levelIndex: levelIndex, roundIndex: roundIndex,
                   bartenderAlcohol: bartenderAlcohol, random: random, asm: asm, logMsg: logMsg)
    }

    static func openBattle(data: E2GameData, state: E2EngineState, levelIndex: Int, roundIndex: Int,
                           bartenderAlcohol: Double, random: E2Random, asm: E2Assumptions, logMsg: String) -> E2EngineState {
        let diceRoll = rollDice(random)
        let roundStarter: E2RoundStarter = diceRoll >= 4 ? .player : .bartender
        let mods = E2RoundModifiers.empty()
        var deck = buildDeck(data: data, unlockedDrinks: state.unlockedDrinks, mods: mods, random: random, asm: asm)
        let dealt = dealTable(data: data, deck: deck, unlockedDrinks: state.unlockedDrinks, mods: mods, random: random, asm: asm)
        deck = dealt.deck
        var next = state
        next.phase = .playDrinkToBoard
        next.levelIndex = levelIndex
        next.roundIndex = roundIndex

        // 数据已证实（KeyItemsLostOnLevelStart）：进入新关卡首场没收该关列出的钥匙，记入 confiscatedKeys 待归还。
        // 该关胜场计数同步归零 —— KeyItemsReturnedOnWin 的 LevelWinCount 是本关门槛（L3 需 3 胜才还钥匙，
        // 若跨关累计则未进门已达标，语义不成立）。
        var confiscateLogs: [String] = []
        if levelIndex != state.levelIndex {
            next.levelWinCount = 0
            let lostKeys = (data.levels.indices.contains(levelIndex) ? data.levels[levelIndex] : data.levels[0]).keyItemsLostOnLevelStart
            let confiscatedNow = lostKeys.filter { next.keyItems.contains($0) }
            if !confiscatedNow.isEmpty {
                next.keyItems.removeAll { lostKeys.contains($0) }
                next.confiscatedKeys.append(contentsOf: confiscatedNow)
                confiscateLogs.append("钥匙被没收：\(confiscatedNow.joined(separator: "、"))")
            }
        }

        next.turnCount = 1
        // 「一杯つきあってよ」预约消费（CS_Search_BarDrink 注释实证：
        // @UseBarDrink で予約し CS_Battle_Start の @ApplyBattleStartBonus で入れる ——
        // 双方醉意 1・提案ゲージ 1 开局。预约存在时覆盖清零语义；量表本体未建模，仅日志呈现）。
        let reservation = state.barDrinkReserved
        next.playerAlcohol = reservation?.playerAlcohol ?? 0 // spec §2.9：玩家醉意每场清零（字节码证实）；BarDrink 预约覆盖（CS 实证）
        next.bartenderAlcohol = reservation.map { max(bartenderAlcohol, $0.bartenderAlcohol) } ?? bartenderAlcohol
        next.barDrinkReserved = nil
        next.bartenderLimit = computeBartenderLimit(data: data, levelIndex: levelIndex, roundIndex: roundIndex, difficulty: state.difficulty)
        next.modifiers = mods
        next.glasses = dealt.glasses
        next.drinkDeck = deck
        next.playerGlassIds = []
        next.bartenderGlassIds = []
        next.proposedRules = []
        next.proposedChangeCost = 0
        next.diceRoll = diceRoll
        next.roundStarter = roundStarter
        next.isFirstCheer = true
        next.waitingOn = nil
        next.rerollCount = 0
        next.famRuleChangeCount = 0
        // reverse §4：诡计税计数随每场重置（🟡 native count 归属回合/场次未定，保守按场）
        next.trickUseCount = 0
        // reverse §20.1 +0x258：本场饮酒量每场清零；totalXP/playerLevel/lp 跨场保留（成长属 meta 层持久）
        next.battleAlcoholConsumed = 0
        // reverse §23 trick[+0xac]：per-trick 使用计数随每场重置（「1 試合で 3 回」实证）
        next.trickUseCounts = [:]
        next.selfDestructPending = false
        next.growthReport = nil
        next.growthReportPending = false
        // 每场重置：自灭计数/碎片吐出瞬时标记（hellgate/fate/recall 待决为探索态标志不清）
        next.cooldownUseCount = 0
        next.fragmentJustSpat = false
        // 一夜情瞬时演出标志同属每场清零（morningTalkPending 为探索态待决，跨场保留与 hellgate 同口径）
        next.oneNightJustNow = false
        next.lustSoulJustLiberated = false
        next.lussuriaJustReached = false
        next.tpCardOptions = []
        next.discardReturnPhase = nil
        next.pendingTrick = .empty()
        next.winner = nil
        next.log.append(logMsg)
        next.log.append(contentsOf: confiscateLogs)
        if let reservation {
            next.log.append("一杯つきあってよ 生效：双方开局醉意 \(formatNumber(reservation.playerAlcohol))、提案ゲージ \(reservation.ruleProposalGauge)（CS_Search_BarDrink 实证）")
        }
        next.log.append("ダイスの目：\(diceRoll)（\(roundStarter == .player ? "玩家" : "梵")先手）")
        return next
    }

    /// spec §2.10 BustBartender：继续喝（OnSelectDrinkCoutinue，Ending ID 6）——
    /// 梵醉意清零（spec §2.9 胜利语义 SetCurrentAlcohol(0)），玩家醉意随新战斗清零
    public static func chooseContinue(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                      asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .continueOrLeave else { return state }
        let levelRoundCount = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex].rounds.count : 1
        let isFinalRound = state.roundIndex >= levelRoundCount - 1
        let nextRoundIndex = isFinalRound ? state.roundIndex : state.roundIndex + 1 // 无尽/同轮重战占位（实现补充假设）
        let newLimit = computeBartenderLimit(data: data, levelIndex: state.levelIndex, roundIndex: nextRoundIndex, difficulty: state.difficulty)
        return openBattle(data: data, state: state, levelIndex: state.levelIndex, roundIndex: nextRoundIndex,
                          bartenderAlcohol: 0, random: random, asm: asm,
                          logMsg: "选择继续喝：梵醉意清零，以新上限 \(formatNumber(newLimit)) 重新入局")
    }

    /// spec §2.10 BustBartender：离开酒吧（OnSelectGoOutBar，Ending ID 5）—— 进入灵魂酒吧（spec §6）
    public static func chooseLeave(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                   asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .continueOrLeave else { return state }
        // spec §6.5：探索模式开启（默认）时进入探索（原作结构：战斗→探索→契约在探索中进行）；
        // 关闭时走旧版灵魂酒吧（降级/调试路径，保持向后兼容）。
        if asm.searchModeEnabled {
            return E2SearchEngine.enterSearch(data: data, state: state, outcome: .win, random: random, asm: asm)
        }
        let offers = drawSoulOffers(data: data, state: state, appearOn: "Win", random: random, asm: asm)
        var next = state
        next.phase = .soulBar
        next.soulOffers = offers
        next.log.append("离开酒吧，进入灵魂酒吧")
        return next
    }

    /// spec §2.9（字节码裁决）：失败后再战 —— DecreseFamAlcohol()：
    /// 梵保留 trunc(AlcoholCurrent × 0.1) 醉意（玩家失败后梵大幅醒酒），玩家醉意清零。
    /// DecreaseLP 扣命属 meta 层，未实现。
    public static func retryAfterDefeat(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                        asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .gameOver, state.winner == .goddess else { return state }
        // spec §6.5：探索模式开启（默认）时，败北后不直接再战 —— 进入败北探索
        // （CS_Search_StartFromLose，厕所侧出生）；旧版立即再战保留为降级路径。
        if asm.searchModeEnabled {
            return E2SearchEngine.enterSearch(data: data, state: state, outcome: .lose, random: random, asm: asm)
        }
        // reverse §21 LP 消费（推断·低置信，默认关闭 asm.lpCostsRetry）：再战扣 1 残机；耗尽则不可再战。
        if asm.lpCostsRetry && state.lp <= 0 {
            var denied = state
            denied.log.append("残机耗尽——无法再战（终局）")
            return denied
        }
        let withCost = asm.lpCostsRetry ? decreaseLP(state: state) : state
        let carried = (withCost.bartenderAlcohol * 0.1).rounded(.towardZero)
        var next = openBattle(data: data, state: withCost, levelIndex: withCost.levelIndex, roundIndex: withCost.roundIndex,
                              bartenderAlcohol: carried, random: random, asm: asm,
                              logMsg: "失败再战：梵保留 \(formatNumber(carried)) 醉意（trunc ×0.1）\(asm.lpCostsRetry ? "，残机 -1（剩 \(withCost.lp)）" : "")")
        next.lastBattleLost = false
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
        // 色欲之魂解放门（CS_EVENT_090_00 实证：「解放すると、セーブデータを初期化するまで
        // 探索に色欲の魂が出る（DA_Soul_*_Lust01〜05 の出現条件「前提となる解放 ID」= LustSoul）」）。
        // 数据侧 Lust 灵魂的前置字段在解析管道中为空（未登记 —— 缺失标注），按 CS 一手注释实现此门。
        if soulAsset.contains("_Lust") && !state.searchMeta.lustSoulLiberated { return false }
        return true
    }

    /// spec §6 (A15): 获胜后灵魂酒吧 3 候选，按 drawWeight 加权，符合条件过滤，bGuaranteedWhenAvailable 必出现。
    /// reverse §25 灵魂种类（SoulVariety 7→13 数据已证实）：候选池按等级表种类数截断
    /// （消费点推断·低置信 —— 「种类」读作出场魂池广度；截断序按语义目录序，确定性）。
    public static func drawSoulOffers(data: E2GameData, state: E2EngineState, appearOn: String,
                                      random: E2Random, asm: E2Assumptions = .standard) -> [String] {
        let variety = soulVarietyForLevel(data: data, level: state.playerLevel)
        let pool0 = data.souls.filter {
            soulAvailable(data: data, soulAsset: $0.asset, state: state)
                && ($0.appearOn == nil || $0.appearOn == appearOn)
        }
        let capped = Array(pool0.prefix(max(1, variety)))
        let eligible = capped.isEmpty ? pool0 : capped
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
        // reverse §25 灵魂容量（SoulCapacity 3→7 数据已证实）：持有数达容量不可再契约
        // （消费点推断·中置信 —— 「容量」最直接的读法即持有上限；native 未见直接证据）
        let capacity = soulCapacityForLevel(data: data, level: state.playerLevel)
        if state.ownedSouls.count >= capacity {
            var denied = state
            denied.log.append("灵魂容量已满（\(capacity)），无法契约")
            return denied
        }
        var next = applySoulContract(data: data, state: state, soulAsset: soulAsset)
        next.soulOffers = state.soulOffers.filter { $0 != soulAsset }
        return next
    }

    /// spec §6: 契约效果应用（阶段无关的纯效果层 —— 灵魂酒吧与探索模式共用）。
    /// AcquireEffect 即得 + PassiveEffect 常驻 + NextRoundEffect 下一轮。调用方负责前置校验。
    public static func applySoulContract(data: E2GameData, state: E2EngineState, soulAsset: String) -> E2EngineState {
        guard let soul = data.soulByAsset[soulAsset] else { return state }

        var next = state
        next.coins = state.coins - soul.requiredCoin
        next.ownedSouls.append(soulAsset)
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
        return advanceToNextBattle(data: data, state: state, random: random, asm: asm)
    }

    /// spec §1/§2.10: 战斗后推进到下一局（探索模式与灵魂酒吧共用的关卡推进逻辑）。
    /// 已是最后关卡则直接返回 victory 状态（spec §8/A18）。
    public static func advanceToNextBattle(data: E2GameData, state: E2EngineState, random: E2Random = e2SystemRandom,
                                           asm: E2Assumptions = .standard) -> E2EngineState {
        let level = data.levels.indices.contains(state.levelIndex) ? data.levels[state.levelIndex] : data.levels[0]
        let isFinalRoundOfLevel = state.roundIndex >= level.rounds.count - 1

        var nextLevelIndex = state.levelIndex
        var nextRoundIndex = state.roundIndex + 1
        if isFinalRoundOfLevel {
            // spec §1 晋级条件：钥匙/批准/胜场（数据已证实）
            if data.levels.indices.contains(state.levelIndex + 1) {
                let nextLevel = data.levels[state.levelIndex + 1]
                let hasKeys = nextLevel.advanceKeyItems.allSatisfy { state.keyItems.contains($0) }
                let scriptOk = true // 实现注：脚本批准属剧情层（bRequireScriptApproval 如 L3），引擎默认放行，剧情层自行把关
                let winCountOk = nextLevel.requiredLevelWinCount == nil || state.levelWinCount >= (nextLevel.requiredLevelWinCount ?? 0)
                if hasKeys && scriptOk && winCountOk {
                    nextLevelIndex = state.levelIndex + 1
                    nextRoundIndex = 0
                } else {
                    nextRoundIndex = state.roundIndex // 条件不足：重战本轮（实现补充假设）
                }
            } else {
                // 已是最后关卡（L5 无尽 99 连胜挑战）：CS_EVENT_CHALLENGE_100_00 实证
                // 「LEVEL5 の最終勝利 → END_100 A TOAST TO HELL」—— L5 第 99 胜即终局，
                // 原作无 99 胜后无限循环的证据（無尽収场侦察结论，见 docs/剧情事件侦察.md §6）。
                var next = state
                next.phase = .victory
                next.winner = .player
                if !next.unlockedEndings.contains(asm.a18_endingWinHard) {
                    next.unlockedEndings.append(asm.a18_endingWinHard)
                }
                next.log.append("99 连胜达成——END_100 A TOAST TO HELL！")
                return next
            }
        }

        return openBattle(data: data, state: state, levelIndex: nextLevelIndex, roundIndex: nextRoundIndex,
                          bartenderAlcohol: 0, random: random, asm: asm,
                          logMsg: "进入关卡 \(nextLevelIndex + 1) 第 \(nextRoundIndex + 1) 轮")
    }
}

// MARK: - 结局分流分支点（CS 脚本实证链；详细触发映射见 docs/剧情事件侦察.md）—— 对照 TS engine.ts

extension Engine2 {

    /// 诅咒之魂Ⅰ~Ⅲ集齐判定（END03 分流条件 —— CS_EVENT_END02_00 IF HasEscapeSpecialSoul 实证）
    public static func hasAllCursedSouls(state: E2EngineState, asm: E2Assumptions = .standard) -> Bool {
        asm.cursedSoulAssets.allSatisfy { state.ownedSouls.contains($0) }
    }

    /// 内部：到达结局的公共结算 —— gameOver 形式收尾（原作 @ShowEnding → 成長画面で終了）
    private static func reachEnding(_ state: E2EngineState, endingId: String, logMsg: String) -> E2EngineState {
        var next = state
        next.phase = .gameOver
        next.winner = .player // 脱出/关门系结局非败北 —— 标 player 供 UI 区分（推断·实现补充）
        next.search = nil
        next.hellgateChoicePending = false
        next.hellRecallPending = false
        next.fateChoicePending = false
        if !next.unlockedEndings.contains(endingId) {
            next.unlockedEndings.append(endingId)
        }
        next.log.append(logMsg)
        return next
    }

    /// EVE_120 地狱之门选择支（CS_EVENT_120_00 实证：LEVEL3 最終勝利後、鍵 2 つ持ちでスツール）。
    ///  - continue：続きがしたい → 正常晋级战斗
    ///  - door：扉を開けたい → 脱出。集齐诅咒之魂Ⅰ~Ⅲ → END_030 COCYTUS 分流（IF HasEscapeSpecialSoul 实证），否则 END_020
    ///  - closeHell：地獄を閉じたい → EVE_200 回想链（选项条件：碎片 OR END_020 已达成 —— PAF-766 实证）
    ///  - explore：探索を続ける → 回到探索
    public static func hellgateChoice(data: E2GameData, state: E2EngineState, choice: E2HellgateChoice,
                                      random: E2Random = e2SystemRandom, asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.phase == .exploring, state.hellgateChoicePending else { return state }
        switch choice {
        case .explore:
            var next = state
            next.hellgateChoicePending = false
            next.log.append("「再想想吧。」——继续探索（EVE_120 選択「探索を続ける」）")
            return next
        case .continueBattle:
            var base = state
            base.search = nil
            base.hellgateChoicePending = false
            var next = advanceToNextBattle(data: data, state: base, random: random, asm: asm)
            next.log.append("「让我们继续吧。」（EVE_120 選択「続きがしたい」）")
            return next
        case .door:
            let cocytus = hasAllCursedSouls(state: state, asm: asm)
            return cocytus
                ? reachEnding(state, endingId: asm.endingCocytus, logMsg: "门扉开启——诅咒之魂缠身！END_030 COCYTUS（END03 分流实证）")
                : reachEnding(state, endingId: asm.a18_endingWinNormal, logMsg: "门扉开启，重返繁星之下。END_020 RIVEDER LE STELLE")
        case .closeHell:
            let canClose = state.keyItems.contains(asm.goddessFragmentKey) || state.unlockedEndings.contains(asm.a18_endingWinNormal)
            guard canClose else { return state }
            var next = state
            next.hellgateChoicePending = false
            next.hellRecallPending = true
            next.search = nil
            next.log.append("「我想关闭地狱。」——EVE_200 回想开始")
            return next
        }
    }

    /// EVE_200 回想后的耐魂判定与去向（CS_EVENT_200_00 IF SoulEnduresRecall / CS_EVENT_220_00 实证）。
    ///  - 无碎片（灵魂没承受）→ END_070（END08）
    ///  - 有碎片 → 二择：endNow → 直坠 END_070（原作 CASE ResultIndex == 2 实证）；proceed → 升 LEVEL4
    /// SoulEnduresRecall 的 native 判定细节未见数据 —— 按「碎片=承受」实现（推断·中置信）。
    public static func hellRecallChoice(data: E2GameData, state: E2EngineState, choice: E2HellRecallChoice,
                                        random: E2Random = e2SystemRandom, asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.hellRecallPending else { return state }
        let endures = state.keyItems.contains(asm.goddessFragmentKey)
        if !endures {
            return reachEnding(state, endingId: asm.endingHellWithin,
                               logMsg: "灵魂没能承受住回想——END_070 BEHOLD, HELL IS WITHIN YOU（END08 实证）")
        }
        if choice == .endNow {
            return reachEnding(state, endingId: asm.endingHellWithin,
                               logMsg: "即使承受住了，你还是选择直面内心的地狱。END_070（EVE_220 二择实证）")
        }
        var base = state
        base.hellRecallPending = false
        base.search = nil
        var next = advanceToNextBattle(data: data, state: base, random: random, asm: asm)
        next.log.append("灵魂承受住了回想——LEVEL4 开幕（EVE_220 实证链）")
        return next
    }

    /// LEVEL4 最终胜利后的命运选择（CS_EVENT_230_00 实证：EVE_240 後「封闭地狱 / 继续地狱」）。
    ///  - seal → END_080 GODDESS REGAINED（END09；无 StaffRoll —— 实证注释）
    ///  - continueHell → END_090 PARADISE LOST（END10；唯一带 StaffRoll+EPILOGUE —— 实证注释）
    public static func fateChoice(data: E2GameData, state: E2EngineState, choice: E2FateChoice,
                                  asm: E2Assumptions = .standard) -> E2EngineState {
        guard state.fateChoicePending else { return state }
        return choice == .seal
            ? reachEnding(state, endingId: asm.endingGoddessRegained, logMsg: "你选择了封闭地狱。END_080 GODDESS REGAINED（END09 实证）")
            : reachEnding(state, endingId: asm.endingParadiseLost, logMsg: "你选择了继续地狱。END_090 PARADISE LOST——职员表与尾声献给你（END10 实证）")
    }
}

/// EVE_120 选择支枚举（对照 TS hellgateChoice 参数）
public enum E2HellgateChoice {
    case continueBattle, door, closeHell, explore
}

/// EVE_220 回想后二择枚举（对照 TS hellRecallChoice 参数）
public enum E2HellRecallChoice {
    case endNow, proceed
}

/// EVE_240 命运二择枚举（对照 TS fateChoice 参数）
public enum E2FateChoice {
    case seal, continueHell
}
