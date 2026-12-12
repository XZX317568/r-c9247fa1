//
//  Engine2Types.swift
//  GameCore2 — 1:1 port of src/engine2/types.ts.
//
//  Type naming uses the `E2` prefix because GameCore2 is compiled into the
//  same module as the v1 GameCore sources (see project.yml) and must not
//  collide with v1 type names.
//
//  Numeric parity note: TS uses `number` everywhere. Alcohol/limit values
//  are ported as Double (halving/flooring semantics preserved explicitly);
//  counts, indexes, ranks and coins stay Int.
//

import Foundation

public typealias E2Random = () -> Double

/// Default production randomness — the TS equivalent is `Math.random`.
public func e2SystemRandom() -> Double {
    Double.random(in: 0..<1)
}

// MARK: - 静态数据类型（语义目录正则化后）

public struct E2SkillEffect: Equatable {
    /// 例: 'BP_SkillEffect_SelectGlass_CheckGlassAlcohol_C'
    public var effectClass: String
    /// camelCase 参数表（如 randomPercent / multiply / value）
    public var params: [String: AnyCodable]

    public init(effectClass: String, params: [String: AnyCodable]) {
        self.effectClass = effectClass
        self.params = params
    }
}

public struct E2SkillRank: Equatable {
    public var rank: Int
    public var description: String
    public var effects: [E2SkillEffect]

    public init(rank: Int, description: String, effects: [E2SkillEffect]) {
        self.rank = rank
        self.description = description
        self.effects = effects
    }
}

public struct E2PlayerSkillDef: Equatable {
    public var asset: String
    public var id: Int
    public var name: String
    public var requiredAlcohol: Double
    /// spec §4 (A9): rank 阈值表
    public var rankRequiredAlcohol: [Double]
    public var rankOffsetFromAlcoholMax: Bool
    public var randomDrawRate: Double
    /// spec §2 (A4): 手牌衰减系数，nil 不衰减
    public var handCountDrawDecay: Double?
    public var forceMoveToSelectGlass: Bool
    public var requiresUnopenedGlass: Bool
    public var skillType: String
    public var isSpecial: Bool
    /// 被动卡（恶魔之肝/烂醉）：打不出的 BuffDebuff
    public var passive: Bool
    public var ranks: [E2SkillRank]

    public init(asset: String, id: Int, name: String, requiredAlcohol: Double,
                rankRequiredAlcohol: [Double], rankOffsetFromAlcoholMax: Bool,
                randomDrawRate: Double, handCountDrawDecay: Double?,
                forceMoveToSelectGlass: Bool, requiresUnopenedGlass: Bool,
                skillType: String, isSpecial: Bool, passive: Bool, ranks: [E2SkillRank]) {
        self.asset = asset
        self.id = id
        self.name = name
        self.requiredAlcohol = requiredAlcohol
        self.rankRequiredAlcohol = rankRequiredAlcohol
        self.rankOffsetFromAlcoholMax = rankOffsetFromAlcoholMax
        self.randomDrawRate = randomDrawRate
        self.handCountDrawDecay = handCountDrawDecay
        self.forceMoveToSelectGlass = forceMoveToSelectGlass
        self.requiresUnopenedGlass = requiresUnopenedGlass
        self.skillType = skillType
        self.isSpecial = isSpecial
        self.passive = passive
        self.ranks = ranks
    }
}

public struct E2DrinkSkillEntry: Equatable {
    public var skill: String
    public var weight: Double

    public init(skill: String, weight: Double) {
        self.skill = skill
        self.weight = weight
    }
}

public struct E2DrinkDef: Equatable {
    public var asset: String
    public var id: Int
    public var name: String
    public var alcohol: Double
    public var tp: Double
    public var drawOnlyByTransform: Bool
    public var ignorePerGlassAlcoholEffects: Bool
    public var isSpecial: Bool
    public var alcoholFollowsBartender: Bool
    public var additionalSpecialSkill: String?
    /// 喝酒后概率获得技能卡权重表
    public var additionalSkills: [E2DrinkSkillEntry]

    public init(asset: String, id: Int, name: String, alcohol: Double, tp: Double,
                drawOnlyByTransform: Bool, ignorePerGlassAlcoholEffects: Bool,
                isSpecial: Bool, alcoholFollowsBartender: Bool,
                additionalSpecialSkill: String?, additionalSkills: [E2DrinkSkillEntry]) {
        self.asset = asset
        self.id = id
        self.name = name
        self.alcohol = alcohol
        self.tp = tp
        self.drawOnlyByTransform = drawOnlyByTransform
        self.ignorePerGlassAlcoholEffects = ignorePerGlassAlcoholEffects
        self.isSpecial = isSpecial
        self.alcoholFollowsBartender = alcoholFollowsBartender
        self.additionalSpecialSkill = additionalSpecialSkill
        self.additionalSkills = additionalSkills
    }
}

public struct E2FamRuleDef: Equatable {
    public var asset: String
    public var id: Int
    public var name: String
    /// spec §5: 'Rule' / 'Bottle' / 'Card' 三族（nil 归入概率/其他）
    public var category: String?
    public var description: String
    /// BCS/GA 能力类名列表（数据驱动修饰器分发依据）
    public var abilityClasses: [String]
    /// spec §5 (A13): 倍率/强度系数
    public var eventMagnitude: Double?

    public init(asset: String, id: Int, name: String, category: String?,
                description: String, abilityClasses: [String], eventMagnitude: Double?) {
        self.asset = asset
        self.id = id
        self.name = name
        self.category = category
        self.description = description
        self.abilityClasses = abilityClasses
        self.eventMagnitude = eventMagnitude
    }
}

public struct E2TransformRule: Equatable {
    public var sourceDrink: String
    public var targetDrink: String
    public var rate: Double
    public var requireTargetUnlocked: Bool

    public init(sourceDrink: String, targetDrink: String, rate: Double, requireTargetUnlocked: Bool) {
        self.sourceDrink = sourceDrink
        self.targetDrink = targetDrink
        self.rate = rate
        self.requireTargetUnlocked = requireTargetUnlocked
    }
}

public struct E2DeckPattern: Equatable {
    public var strongCount: Int
    public var weakCount: Int
    public var weight: Double

    public init(strongCount: Int, weakCount: Int, weight: Double) {
        self.strongCount = strongCount
        self.weakCount = weakCount
        self.weight = weight
    }
}

public struct E2LevelRound: Equatable {
    public var roundIndex: Int
    public var famAlcoholMax: Double
    public var rerollCostBaseOverride: Double

    public init(roundIndex: Int, famAlcoholMax: Double, rerollCostBaseOverride: Double) {
        self.roundIndex = roundIndex
        self.famAlcoholMax = famAlcoholMax
        self.rerollCostBaseOverride = rerollCostBaseOverride
    }
}

public struct E2FamSkillEntry: Equatable {
    public var skill: String
    public var weight: Double
    public var changeCost: Double
    /// reverse §13：HalfDouble → 梵醉意过半时权重 ×2（原生 typeProb case2）
    public var weightScaling: String // "None" | "FamAlcoholHalfDouble"

    public init(skill: String, weight: Double, changeCost: Double, weightScaling: String = "None") {
        self.skill = skill
        self.weight = weight
        self.changeCost = changeCost
        self.weightScaling = weightScaling
    }
}

public struct E2FamSkillCombo: Equatable {
    public var skillA: String?
    public var skillB: String?
    public var weight: Double
    public var randomPair: Bool
    /// reverse §15：combo 条目自带换规则费用（DA 140-350）
    public var changeCost: Double

    public init(skillA: String?, skillB: String?, weight: Double, randomPair: Bool, changeCost: Double = 0) {
        self.skillA = skillA
        self.skillB = skillB
        self.weight = weight
        self.randomPair = randomPair
        self.changeCost = changeCost
    }
}

/// 关卡 BGM 分档条目（battleBgmByAlcohol）
public struct E2BgmRule: Equatable {
    public var minAlcohol: Double
    public var sound: String

    public init(minAlcohol: Double, sound: String) {
        self.minAlcohol = minAlcohol
        self.sound = sound
    }
}

/// 本关胜利场数达标后归还的钥匙（数据已证实：KeyItemsReturnedOnWin，L3 为 3 胜归还 Silver+Gold）
public struct E2KeyItemsReturnedOnWin: Equatable {
    public var levelWinCount: Int
    public var keyItems: [String]

    public init(levelWinCount: Int, keyItems: [String]) {
        self.levelWinCount = levelWinCount
        self.keyItems = keyItems
    }
}

public struct E2LevelDef: Equatable {
    public var asset: String
    public var rounds: [E2LevelRound]
    public var rerollCostBase: Double?
    public var advanceKeyItems: [String]
    public var requireScriptApproval: Bool
    public var requiredLevelWinCount: Int?
    public var famSkillItems: [E2FamSkillEntry]
    public var famSkillComboBaseChance: Double?
    public var famSkillCombos: [E2FamSkillCombo]
    /// 按梵醉意分档的牌局 BGM（minAlcohol 升序，取最后一个不超过当前醉意的条目）
    public var battleBgmByAlcohol: [E2BgmRule]
    /// 灵魂酒吧（探索）BGM
    public var searchBgm: String?
    /// 进入该关时没收的钥匙（数据已证实：KeyItemsLostOnLevelStart，L3 没收 Silver+Gold）
    public var keyItemsLostOnLevelStart: [String]
    /// 本关胜场达标后归还的钥匙（数据已证实：KeyItemsReturnedOnWin）
    public var keyItemsReturnedOnWin: [E2KeyItemsReturnedOnWin]

    public init(asset: String, rounds: [E2LevelRound], rerollCostBase: Double?,
                advanceKeyItems: [String], requireScriptApproval: Bool,
                requiredLevelWinCount: Int?, famSkillItems: [E2FamSkillEntry],
                famSkillComboBaseChance: Double?, famSkillCombos: [E2FamSkillCombo],
                battleBgmByAlcohol: [E2BgmRule] = [], searchBgm: String? = nil,
                keyItemsLostOnLevelStart: [String] = [],
                keyItemsReturnedOnWin: [E2KeyItemsReturnedOnWin] = []) {
        self.asset = asset
        self.rounds = rounds
        self.rerollCostBase = rerollCostBase
        self.advanceKeyItems = advanceKeyItems
        self.requireScriptApproval = requireScriptApproval
        self.requiredLevelWinCount = requiredLevelWinCount
        self.famSkillItems = famSkillItems
        self.famSkillComboBaseChance = famSkillComboBaseChance
        self.famSkillCombos = famSkillCombos
        self.battleBgmByAlcohol = battleBgmByAlcohol
        self.searchBgm = searchBgm
        self.keyItemsLostOnLevelStart = keyItemsLostOnLevelStart
        self.keyItemsReturnedOnWin = keyItemsReturnedOnWin
    }
}

// MARK: - 灵魂定义（spec §6 三层结构）

public struct E2SoulAppearCondition: Equatable {
    public var requiredSoulIDs: [String]?
    public var minGameLevel: Int?
    public var allowedGameLevels: [Int]?
    public var requiredLevelWinCount: Int?
    public var requiredUnlockedSpecialDrinkCount: Int?

    public init(requiredSoulIDs: [String]? = nil, minGameLevel: Int? = nil,
                allowedGameLevels: [Int]? = nil, requiredLevelWinCount: Int? = nil,
                requiredUnlockedSpecialDrinkCount: Int? = nil) {
        self.requiredSoulIDs = requiredSoulIDs
        self.minGameLevel = minGameLevel
        self.allowedGameLevels = allowedGameLevels
        self.requiredLevelWinCount = requiredLevelWinCount
        self.requiredUnlockedSpecialDrinkCount = requiredUnlockedSpecialDrinkCount
    }
}

public struct E2SoulAcquireEffect: Equatable {
    public var grantKeyItems: [String]
    public var rankUpSkillItems: [String]
    public var rankUpTo: Int?
    public var unlockDrinks: [String]

    public init(grantKeyItems: [String] = [], rankUpSkillItems: [String] = [],
                rankUpTo: Int? = nil, unlockDrinks: [String] = []) {
        self.grantKeyItems = grantKeyItems
        self.rankUpSkillItems = rankUpSkillItems
        self.rankUpTo = rankUpTo
        self.unlockDrinks = unlockDrinks
    }
}

public struct E2SoulPassiveEffect: Equatable {
    public var handLimitBonus: Int?
    public var alcoholMaxBonus: Double?
    public var freeChangeCountBonus: Int?

    public init(handLimitBonus: Int? = nil, alcoholMaxBonus: Double? = nil, freeChangeCountBonus: Int? = nil) {
        self.handLimitBonus = handLimitBonus
        self.alcoholMaxBonus = alcoholMaxBonus
        self.freeChangeCountBonus = freeChangeCountBonus
    }
}

public struct E2SkillWeight: Equatable {
    public var skill: String
    public var weight: Double

    public init(skill: String, weight: Double) {
        self.skill = skill
        self.weight = weight
    }
}

public struct E2DrinkRateBoost: Equatable, Codable {
    public var drink: String
    public var boost: Double

    public init(drink: String, boost: Double) {
        self.drink = drink
        self.boost = boost
    }
}

public struct E2SoulNextRoundEffect: Equatable {
    public var requiredAlcoholOffset: Double?
    public var drawSkillItemCount: Int?
    public var drawSkillItemCandidates: [E2SkillWeight]
    public var alcoholMaxBonus: Double?
    public var coinGainedMultiplier: Double?
    public var freeChangeCountBonus: Int?
    public var specialDrinkRateBoosts: [E2DrinkRateBoost]

    public init(requiredAlcoholOffset: Double? = nil, drawSkillItemCount: Int? = nil,
                drawSkillItemCandidates: [E2SkillWeight] = [], alcoholMaxBonus: Double? = nil,
                coinGainedMultiplier: Double? = nil, freeChangeCountBonus: Int? = nil,
                specialDrinkRateBoosts: [E2DrinkRateBoost] = []) {
        self.requiredAlcoholOffset = requiredAlcoholOffset
        self.drawSkillItemCount = drawSkillItemCount
        self.drawSkillItemCandidates = drawSkillItemCandidates
        self.alcoholMaxBonus = alcoholMaxBonus
        self.coinGainedMultiplier = coinGainedMultiplier
        self.freeChangeCountBonus = freeChangeCountBonus
        self.specialDrinkRateBoosts = specialDrinkRateBoosts
    }
}

public struct E2SoulDef: Equatable {
    public var asset: String
    public var id: String
    public var name: String
    public var requiredCoin: Int
    public var drawWeight: Double?
    public var appearOn: String? // 'Win' | 'Lose' | nil
    public var guaranteedWhenAvailable: Bool
    public var appearCondition: E2SoulAppearCondition
    public var acquireEffect: E2SoulAcquireEffect
    public var passiveEffect: E2SoulPassiveEffect
    public var nextRoundEffect: E2SoulNextRoundEffect
    /// 灵魂卡绘 flipbook 资产名（PF_GHOST_*，源自 DA_Soul.IconFlipbook）
    public var iconFlipbook: String?
    /// 酒吧菜单头像 flipbook 资产名（源自 DA_Soul.MenuIconFlipbook）
    public var menuIconFlipbook: String?
    /// spec §6.5 探索模式：固定出现点候选（数据已证实，如 WallMirror/ToiletMirror；空 = 随机点）
    public var fixedSpotCandidates: [String]
    /// 契约时播放的获取台本（数据已证实：白银/黄金钥匙魂为 CS_Search_GetKey_*）
    public var acquireScript: String?

    public init(asset: String, id: String, name: String, requiredCoin: Int,
                drawWeight: Double?, appearOn: String?, guaranteedWhenAvailable: Bool,
                appearCondition: E2SoulAppearCondition, acquireEffect: E2SoulAcquireEffect,
                passiveEffect: E2SoulPassiveEffect, nextRoundEffect: E2SoulNextRoundEffect,
                iconFlipbook: String? = nil, menuIconFlipbook: String? = nil,
                fixedSpotCandidates: [String] = [], acquireScript: String? = nil) {
        self.asset = asset
        self.id = id
        self.name = name
        self.requiredCoin = requiredCoin
        self.drawWeight = drawWeight
        self.appearOn = appearOn
        self.guaranteedWhenAvailable = guaranteedWhenAvailable
        self.appearCondition = appearCondition
        self.acquireEffect = acquireEffect
        self.passiveEffect = passiveEffect
        self.nextRoundEffect = nextRoundEffect
        self.iconFlipbook = iconFlipbook
        self.menuIconFlipbook = menuIconFlipbook
        self.fixedSpotCandidates = fixedSpotCandidates
        self.acquireScript = acquireScript
    }
}

/// reverse §20（DT_PlayerLevelStatus 数据已证实）：玩家等级行。
/// xpToThisLevel 为「本级累计需求增量」——native 逐行累加生成累计表（row[+8] 普通 / row[+0xc] 困难，
/// 困难列为负时回退普通列，reverse §20.2 实证）。
public struct E2PlayerLevelRow: Equatable, Codable {
    public var level: Int
    public var xpToThisLevel: Int
    public var xpToThisLevelHard: Int
    public var alcoholMax: Int
    public var trickCount: Int
    public var handLimit: Int
    public var lp: Int
    public var soulCapacity: Int
    public var soulVariety: Int

    public init(level: Int, xpToThisLevel: Int, xpToThisLevelHard: Int, alcoholMax: Int,
                trickCount: Int, handLimit: Int, lp: Int, soulCapacity: Int, soulVariety: Int) {
        self.level = level
        self.xpToThisLevel = xpToThisLevel
        self.xpToThisLevelHard = xpToThisLevelHard
        self.alcoholMax = alcoholMax
        self.trickCount = trickCount
        self.handLimit = handLimit
        self.lp = lp
        self.soulCapacity = soulCapacity
        self.soulVariety = soulVariety
    }
}

/// reverse §20.4 GetLevelUpParamDiff：升级前后六参数差分（成长画面数据源）
public struct E2LevelUpParamDiff: Equatable, Codable {
    public struct ParamRange: Equatable, Codable {
        public var from: Int
        public var to: Int
        public init(from: Int, to: Int) {
            self.from = from
            self.to = to
        }
    }
    public var fromLevel: Int
    public var toLevel: Int
    public var alcoholMax: ParamRange
    public var handLimit: ParamRange
    public var trickCount: ParamRange
    public var lp: ParamRange
    public var soulCapacity: ParamRange
    public var soulVariety: ParamRange

    public init(fromLevel: Int, toLevel: Int, alcoholMax: ParamRange, handLimit: ParamRange,
                trickCount: ParamRange, lp: ParamRange, soulCapacity: ParamRange, soulVariety: ParamRange) {
        self.fromLevel = fromLevel
        self.toLevel = toLevel
        self.alcoholMax = alcoholMax
        self.handLimit = handLimit
        self.trickCount = trickCount
        self.lp = lp
        self.soulCapacity = soulCapacity
        self.soulVariety = soulVariety
    }
}

// MARK: - 运行时状态

public struct E2Glass: Equatable, Codable {
    public var id: Int
    public var drinkAsset: String
    /// 当前结算度数（恶魔的祝福、双倍规则等修改后的动态值）
    public var alcohol: Double
    /// 原始度数
    public var baseAlcohol: Double
    public var revealed: Bool
    public var consumed: Bool
    /// 特殊附带技能（路西法苦艾酒等特殊酒）。
    /// v2.1 注：普通 AdditionalSkills 抽卡已改为喝酒时被动抽取（spec §2.6），不再上桌预抽。
    public var specialSkill: String?

    public init(id: Int, drinkAsset: String, alcohol: Double, baseAlcohol: Double,
                revealed: Bool, consumed: Bool, specialSkill: String?) {
        self.id = id
        self.drinkAsset = drinkAsset
        self.alcohol = alcohol
        self.baseAlcohol = baseAlcohol
        self.revealed = revealed
        self.consumed = consumed
        self.specialSkill = specialSkill
    }
}

/// spec §5: 规则修饰系统 —— 当轮叠加的数据驱动修饰器
public struct E2RoundModifiers: Equatable, Codable {
    /// 双倍/三倍：硬币与度数倍率
    public var magnitude: Double
    /// 恶魔谕令：梵喝酒降醉意
    public var famDrinkReducesAlcohol: Bool
    /// 终杯宣告：需超醉（上限+10）才能打倒梵
    public var overkillOnlyFinish: Bool
    /// 梵的祝福：不喝比梵更高度数的酒则上限-10
    public var playerMaxDownUnlessStronger: Bool
    /// 诡计税：用卡耗硬币
    public var trickTax: Bool
    /// 脑雾：用卡醉意需求+20
    public var brainFog: Bool
    /// 限制：只能用这一种卡（nil 不限制）
    public var lockedTrickType: String?
    /// 障眼洗牌：手牌背面朝上随机排列
    public var blindShuffle: Bool
    /// 禁止：被禁用的手牌 index 列表
    public var sealedHandIndexes: [Int]
    /// 炼狱七宗罪：特殊酒概率 ×2
    public var specialDrinkRateMultiplier: Double
    /// Bottle 混入候选池的额外酒
    public var extraPoolDrinks: [String]
    /// 殊死一搏：候选池只留 ≥5 度
    public var suddenDeath: Bool
    /// 末日决战：候选池只剩水/地狱生命之水
    public var armageddon: Bool
    /// 本轮回生效的规则资产（展示/调试）
    public var activeRules: [String]

    public init(magnitude: Double, famDrinkReducesAlcohol: Bool, overkillOnlyFinish: Bool,
                playerMaxDownUnlessStronger: Bool, trickTax: Bool, brainFog: Bool,
                lockedTrickType: String?, blindShuffle: Bool, sealedHandIndexes: [Int],
                specialDrinkRateMultiplier: Double, extraPoolDrinks: [String],
                suddenDeath: Bool, armageddon: Bool, activeRules: [String]) {
        self.magnitude = magnitude
        self.famDrinkReducesAlcohol = famDrinkReducesAlcohol
        self.overkillOnlyFinish = overkillOnlyFinish
        self.playerMaxDownUnlessStronger = playerMaxDownUnlessStronger
        self.trickTax = trickTax
        self.brainFog = brainFog
        self.lockedTrickType = lockedTrickType
        self.blindShuffle = blindShuffle
        self.sealedHandIndexes = sealedHandIndexes
        self.specialDrinkRateMultiplier = specialDrinkRateMultiplier
        self.extraPoolDrinks = extraPoolDrinks
        self.suddenDeath = suddenDeath
        self.armageddon = armageddon
        self.activeRules = activeRules
    }

    /// TS `emptyModifiers()`
    public static func empty() -> E2RoundModifiers {
        E2RoundModifiers(
            magnitude: 1,
            famDrinkReducesAlcohol: false,
            overkillOnlyFinish: false,
            playerMaxDownUnlessStronger: false,
            trickTax: false,
            brainFog: false,
            lockedTrickType: nil,
            blindShuffle: false,
            sealedHandIndexes: [],
            specialDrinkRateMultiplier: 1,
            extraPoolDrinks: [],
            suddenDeath: false,
            armageddon: false,
            activeRules: []
        )
    }
}

public struct E2HandCard: Equatable, Codable {
    public var asset: String
    /// 被动卡剩余回合数（AutoRemoveRemainTurn=2，数据已证实）
    public var remainingTurns: Int?
    /// 障眼洗牌时为 true（背面朝上）
    public var faceDown: Bool

    public init(asset: String, remainingTurns: Int?, faceDown: Bool) {
        self.asset = asset
        self.remainingTurns = remainingTurns
        self.faceDown = faceDown
    }
}

public struct E2DrawBonus: Equatable, Codable {
    public var asset: String
    public var count: Int
    public var chance: Double

    public init(asset: String, count: Int, chance: Double) {
        self.asset = asset
        self.count = count
        self.chance = chance
    }
}

public struct E2PendingTrick: Equatable, Codable {
    /// 双杯双饮：玩家需选两杯
    public var doubleDrink: Bool
    /// 双杯双饮减半概率（0-100，0 无）
    public var doubleDrinkHalveChance: Double
    /// 错乱之钟：梵喝两杯
    public var madnessBell: Bool
    /// 碎杯破局：跳过玩家选杯
    public var skipPlayerSelect: Bool
    /// 呕吐之吻：本回合醉意增量转移给梵
    public var pukeyKiss: Bool
    /// 呕吐之吻：下次抽牌后手牌替换为查验列表（空数组=清空）
    public var pukeyKissReplacements: [String]?
    /// 碎杯破局/重置一饮：抽牌时额外查验卡及其触发概率
    public var pendingDrawBonuses: [E2DrawBonus]

    public init(doubleDrink: Bool, doubleDrinkHalveChance: Double, madnessBell: Bool,
                skipPlayerSelect: Bool, pukeyKiss: Bool, pukeyKissReplacements: [String]?,
                pendingDrawBonuses: [E2DrawBonus]) {
        self.doubleDrink = doubleDrink
        self.doubleDrinkHalveChance = doubleDrinkHalveChance
        self.madnessBell = madnessBell
        self.skipPlayerSelect = skipPlayerSelect
        self.pukeyKiss = pukeyKiss
        self.pukeyKissReplacements = pukeyKissReplacements
        self.pendingDrawBonuses = pendingDrawBonuses
    }

    public static func empty() -> E2PendingTrick {
        E2PendingTrick(
            doubleDrink: false,
            doubleDrinkHalveChance: 0,
            madnessBell: false,
            skipPlayerSelect: false,
            pukeyKiss: false,
            pukeyKissReplacements: nil,
            pendingDrawBonuses: []
        )
    }
}

public enum E2Phase: String, Equatable, Codable {
    case playDrinkToBoard   // spec §2.2 上酒（可重掷/接受）
    case selectTrickCard    // spec §2.3 出卡（可连出多张，pass 进选杯）
    case selectGlass        // spec §2.1 ping-pong 选杯（waitingOn 指示轮到谁）
    case discardMode        // spec §2.6 手牌超限强制弃牌
    case ruleProposal       // spec §2.7 女神规则提案（Accept/付费 Change 两键）
    case tpCardChoice       // spec §2.8 TP 满 3 免费 3 选 1 技能卡
    case soulBar            // spec §6 灵魂酒吧（胜利后；探索模式关闭时的降级路径）
    case exploring          // spec §6.5 探索模式（战斗胜利/败北后的酒吧探索）
    case continueOrLeave    // spec §2.10/§8 BustBartender 继续/离开选择
    case gameOver
    case victory
}

public enum E2Winner: String, Equatable, Codable {
    case player, goddess, draw
}

public enum E2Difficulty: String, Equatable, Codable {
    case normal, hard
}

public enum E2RoundStarter: String, Equatable, Codable {
    case player, bartender
}

public struct E2DrawCandidate: Equatable, Codable {
    public var skill: String
    public var weight: Double
    public var count: Int

    public init(skill: String, weight: Double, count: Int) {
        self.skill = skill
        self.weight = weight
        self.count = count
    }
}

/// 灵魂 NextRoundEffect 激活状态（仅限下一轮）
public struct E2NextRoundBuffs: Equatable, Codable {
    public var requiredAlcoholOffset: Double
    public var alcoholMaxBonus: Double
    public var freeChangeCountBonus: Int
    public var coinGainedMultiplier: Double
    public var drawSkillItemCandidates: [E2DrawCandidate]
    public var specialDrinkRateBoosts: [E2DrinkRateBoost]

    public init(requiredAlcoholOffset: Double, alcoholMaxBonus: Double,
                freeChangeCountBonus: Int, coinGainedMultiplier: Double,
                drawSkillItemCandidates: [E2DrawCandidate],
                specialDrinkRateBoosts: [E2DrinkRateBoost]) {
        self.requiredAlcoholOffset = requiredAlcoholOffset
        self.alcoholMaxBonus = alcoholMaxBonus
        self.freeChangeCountBonus = freeChangeCountBonus
        self.coinGainedMultiplier = coinGainedMultiplier
        self.drawSkillItemCandidates = drawSkillItemCandidates
        self.specialDrinkRateBoosts = specialDrinkRateBoosts
    }

    /// TS `emptyNextRoundBuffs()`
    public static func empty() -> E2NextRoundBuffs {
        E2NextRoundBuffs(
            requiredAlcoholOffset: 0,
            alcoholMaxBonus: 0,
            freeChangeCountBonus: 0,
            coinGainedMultiplier: 1,
            drawSkillItemCandidates: [],
            specialDrinkRateBoosts: []
        )
    }
}

/// 「一杯つきあってよ」预约载荷（TS barDrinkReserved 镜像，CS_Search_BarDrink 实证数值）
public struct E2BarDrinkReservation: Equatable, Codable {
    public var playerAlcohol: Double
    public var bartenderAlcohol: Double
    public var ruleProposalGauge: Int
    public init(playerAlcohol: Double, bartenderAlcohol: Double, ruleProposalGauge: Int) {
        self.playerAlcohol = playerAlcohol
        self.bartenderAlcohol = bartenderAlcohol
        self.ruleProposalGauge = ruleProposalGauge
    }
}

public struct E2EngineState: Equatable, Codable {
    public var phase: E2Phase
    public var difficulty: E2Difficulty
    public var levelIndex: Int
    public var roundIndex: Int // 0-based 关卡内轮次
    public var turnCount: Int
    public var playerAlcohol: Double
    public var bartenderAlcohol: Double
    public var playerLimitBase: Double
    public var bartenderLimit: Double
    public var coins: Int
    public var glasses: [E2Glass]
    public var playerGlassIds: [Int]   // 玩家本轮选定的杯（双杯双饮为 2 个，跳过为空）
    public var bartenderGlassIds: [Int] // 梵本轮选定的杯（错乱之钟为 2 个）
    public var unlockedDrinks: [String]
    public var hand: [E2HandCard]
    /// 卡等 rank 覆写（灵魂 RankUpTo），key=skill asset
    public var skillRankUps: [String: Int]
    public var ownedSouls: [String]
    public var keyItems: [String]
    /// 进入关卡时被没收、待归还的钥匙（数据已证实：KeyItemsLostOnLevelStart/KeyItemsReturnedOnWin）
    public var confiscatedKeys: [String]
    public var levelWinCount: Int
    /// spec §3 (A8): TP 轨道，仅记录
    public var tpTrack: Double
    public var modifiers: E2RoundModifiers
    /// 待提案的规则（ruleProposal 阶段展示）
    public var proposedRules: [String]
    /// 提案的 changeCost
    public var proposedChangeCost: Double
    public var pendingTrick: E2PendingTrick
    public var nextRoundBuffs: E2NextRoundBuffs
    public var soulOffers: [String]
    /// spec §2.1（A6 证伪）：开局骰子 1-6，≥4 玩家先手。全场战斗只掷一次。
    public var diceRoll: Int
    /// spec §2.1：骰子决定的正常循环先手（1stCheers 首杯例外，见 isFirstCheer）
    public var roundStarter: E2RoundStarter
    /// spec §2.1 1stCheers：本场战斗第一轮选杯玩家固定先选一杯（实现注：与骰子关系的裁决存疑，见 asm.firstCheerPlayerFirst）
    public var isFirstCheer: Bool
    /// spec §2.1 ping-pong：选杯阶段当前轮到谁（UI 驱动依据）
    public var waitingOn: E2RoundStarter?
    /// spec §2.5：有序牌堆（酒资产），喝掉的酒随机插回（AddDrinkToDeckRandom），补杯从堆顶抽取
    public var drinkDeck: [String]
    /// spec §2.2：本场已重掷次数（费用递增输入）
    public var rerollCount: Int
    /// spec §2.7：本场换规则次数（费用递增输入，native GetFamRuleChangeCost 占位）
    public var famRuleChangeCount: Int
    /// reverse §4：本场已用诡卡数 —— 诡计税递增输入（未用卡=0 税）
    public var trickUseCount: Int
    /// reverse §10：玩家等级（DT_PlayerLevelStatus 表输入，跨场持久）
    public var playerLevel: Int
    /// reverse §20.1：累计经验 = 饮酒总量 1:1 饱和累加（AddBattleXP 实证，跨场持久）
    public var totalXP: Int
    /// reverse §20.1 +0x258：本场累计饮酒量（每场清零；native 归属两解读冲突见 reverse §26，
    /// 本引擎按「本场饮酒 = 本场 XP」实现 —— 与 CS_Battle_Win 传「この試合で飲んだ分」一致，推断·中置信）
    public var battleAlcoholConsumed: Int
    /// reverse §21：残机（LP）当前值（跨场持久；上限由等级表写入 —— 实证）
    public var lp: Int
    /// reverse §23：每张诡卡的本场使用计数（key=skill asset；trick[+0xac] 实证）
    public var trickUseCounts: [String: Int]
    /// reverse §23：自毁待发 —— 醉意上限被压 ≤ 0（IsTrickOveruseSelfDestructPending 实证语义；
    /// 🟡 压上限中间链路未展开，保守实现：超用即压 0 + pending）
    public var selfDestructPending: Bool
    /// reverse §20.4：升级参数差分（胜利后成长画面数据源）
    public var growthReport: E2LevelUpParamDiff?
    /// 胜利后成长画面待决（胜利必弹实证：CS 注释「勝利後は必ず成長画面」）
    public var growthReportPending: Bool
    /// spec §2.8：TP 满 3 时的 3 张候选技能卡（tpCardChoice 阶段展示）
    public var tpCardOptions: [String]
    /// discardMode 弃牌完成后返回的阶段（ruleProposal / continueOrLeave）
    public var discardReturnPhase: E2Phase?
    /// spec §2.9：玩家失败重战时梵保留 trunc(×0.1) 醉意 —— 记录上一场是否失败
    public var lastBattleLost: Bool
    public var winner: E2Winner?
    public var unlockedEndings: [String]
    public var messages: [String]
    public var log: [String]
    /// spec §6.5 探索模式状态（nil = 不在探索中；存档可续玩 ResumeSearchMode）
    public var search: E2SearchState?
    /// spec §6.5 探索模式跨段持久层
    public var searchMeta: E2SearchMeta
    /// spec §2.9 + END05：上一场败北是否为超醉（楼梯摔死抽选资格）
    public var lastDefeatWasOverkill: Bool
    /// A11/END06：本场「冷静」累计使用次数 —— CS_EVENT_END06_00 实证「1 試合で 3 回」自灭。每场战斗重置。
    public var cooldownUseCount: Int
    /// 本场胜利是否为呕吐之吻转移爆杯（女神碎片吐出资格 —— CS_EVENT_GoddessFragment_00 实证）。仅胜利瞬间为 true。
    public var fragmentJustSpat: Bool
    /// LEVEL4 最终胜利后的命运选择待决（CS_EVENT_230_00 实证：封闭地狱→END_080 / 继续地狱→END_090）
    public var fateChoicePending: Bool
    /// EVE_200 回想结束后的耐魂判定待决（CS_EVENT_200/220 实证：没承受→END_070；承受→二择）
    public var hellRecallPending: Bool
    /// EVE_120 地狱之门选择支待决（CS_EVENT_120_00 实证：L3 双钥坐凳）
    public var hellgateChoicePending: Bool
    /// 「一杯つきあってよ」预约（CS_Search_BarDrink 注释实证：@UseBarDrink で予約し
    /// CS_Battle_Start の @ApplyBattleStartBonus で入れる —— 次の試合双方醉意 1・提案ゲージ 1）
    public var barDrinkReserved: E2BarDrinkReservation?
    /// 梵闭门不出（CS_EVENT_080_00 实证：LEVEL3+ 超醉胜利 → @SetFamInRoom true）。
    /// 消除途径：房门「出来た」/ 一夜情翌晨谈（CS_EVENT_090_01 @SetFamInRoom false）。
    public var famInRoom: Bool
    /// 一夜情翌晨谈待决（CS_Search_FamRoomExit 实证：IF FamRoomMorningTalk → CS_EVENT_090_01）
    public var morningTalkPending: Bool
    /// 入房当夜标记（事件触发器输入：EVE_090_NIGHT/EVE_090_LUST —— transient 演出标志，每场清零）
    public var oneNightJustNow: Bool
    /// 入房当夜是否首次解放色欲之魂（EVE_090_035 + SYS_MEMO_150 演出输入）
    public var lustSoulJustLiberated: Bool
    /// END_010 LUSSURIA 达成瞬间标记（CS_EVENT_100_00 实证：第 3 次入房）。
    /// 结局 id T_ENDING_010 与移植原型 a18_endingLose 占位冲突如实标注（EVE_100 演出优先）。
    public var lussuriaJustReached: Bool
    /// reverse §28（✅ 触发门+演出全破解）：NegaPulse 负脉冲演出状态 —— 纯视觉系统，
    /// 无任何玩法数值产出（TP 加倍机制不存在，§28 裁决证伪）。
    /// 触发门（0x4df8d60 ✅ 直读）：enabled && alcoholSum >= minAlcohol（DA MinAlcohol=5）；
    /// 双倍规则 tag 命中时传 alcoholSum=0 → 演出静默（suppressedCount 计数）。
    public var negaPulse: E2NegaPulseState

    public init(phase: E2Phase, difficulty: E2Difficulty, levelIndex: Int, roundIndex: Int,
                turnCount: Int, playerAlcohol: Double, bartenderAlcohol: Double,
                playerLimitBase: Double, bartenderLimit: Double, coins: Int,
                glasses: [E2Glass], playerGlassIds: [Int], bartenderGlassIds: [Int],
                unlockedDrinks: [String], hand: [E2HandCard], skillRankUps: [String: Int],
                ownedSouls: [String], keyItems: [String], confiscatedKeys: [String] = [],
                levelWinCount: Int, tpTrack: Double,
                modifiers: E2RoundModifiers, proposedRules: [String], proposedChangeCost: Double,
                pendingTrick: E2PendingTrick, nextRoundBuffs: E2NextRoundBuffs, soulOffers: [String],
                diceRoll: Int, roundStarter: E2RoundStarter, isFirstCheer: Bool,
                waitingOn: E2RoundStarter?, drinkDeck: [String], rerollCount: Int,
                famRuleChangeCount: Int, tpCardOptions: [String], discardReturnPhase: E2Phase?,
                lastBattleLost: Bool, winner: E2Winner?, unlockedEndings: [String],
                messages: [String], log: [String],
                search: E2SearchState? = nil, searchMeta: E2SearchMeta = E2SearchMeta(),
                lastDefeatWasOverkill: Bool = false,
                trickUseCount: Int = 0, playerLevel: Int = 1,
                cooldownUseCount: Int = 0, fragmentJustSpat: Bool = false,
                fateChoicePending: Bool = false, hellRecallPending: Bool = false,
                hellgateChoicePending: Bool = false,
                totalXP: Int = 0, battleAlcoholConsumed: Int = 0, lp: Int = 0,
                trickUseCounts: [String: Int] = [:], selfDestructPending: Bool = false,
                growthReport: E2LevelUpParamDiff? = nil, growthReportPending: Bool = false,
                barDrinkReserved: E2BarDrinkReservation? = nil,
                famInRoom: Bool = false, morningTalkPending: Bool = false,
                oneNightJustNow: Bool = false, lustSoulJustLiberated: Bool = false,
                lussuriaJustReached: Bool = false,
                negaPulse: E2NegaPulseState = E2NegaPulseState()) {
        self.phase = phase
        self.difficulty = difficulty
        self.levelIndex = levelIndex
        self.roundIndex = roundIndex
        self.turnCount = turnCount
        self.playerAlcohol = playerAlcohol
        self.bartenderAlcohol = bartenderAlcohol
        self.playerLimitBase = playerLimitBase
        self.bartenderLimit = bartenderLimit
        self.coins = coins
        self.glasses = glasses
        self.playerGlassIds = playerGlassIds
        self.bartenderGlassIds = bartenderGlassIds
        self.unlockedDrinks = unlockedDrinks
        self.hand = hand
        self.skillRankUps = skillRankUps
        self.ownedSouls = ownedSouls
        self.keyItems = keyItems
        self.confiscatedKeys = confiscatedKeys
        self.levelWinCount = levelWinCount
        self.tpTrack = tpTrack
        self.modifiers = modifiers
        self.proposedRules = proposedRules
        self.proposedChangeCost = proposedChangeCost
        self.pendingTrick = pendingTrick
        self.nextRoundBuffs = nextRoundBuffs
        self.soulOffers = soulOffers
        self.diceRoll = diceRoll
        self.roundStarter = roundStarter
        self.isFirstCheer = isFirstCheer
        self.waitingOn = waitingOn
        self.drinkDeck = drinkDeck
        self.rerollCount = rerollCount
        self.famRuleChangeCount = famRuleChangeCount
        self.tpCardOptions = tpCardOptions
        self.discardReturnPhase = discardReturnPhase
        self.lastBattleLost = lastBattleLost
        self.winner = winner
        self.unlockedEndings = unlockedEndings
        self.messages = messages
        self.log = log
        self.search = search
        self.searchMeta = searchMeta
        self.lastDefeatWasOverkill = lastDefeatWasOverkill
        self.trickUseCount = trickUseCount
        self.playerLevel = playerLevel
        self.cooldownUseCount = cooldownUseCount
        self.fragmentJustSpat = fragmentJustSpat
        self.fateChoicePending = fateChoicePending
        self.hellRecallPending = hellRecallPending
        self.hellgateChoicePending = hellgateChoicePending
        self.totalXP = totalXP
        self.battleAlcoholConsumed = battleAlcoholConsumed
        self.lp = lp
        self.trickUseCounts = trickUseCounts
        self.selfDestructPending = selfDestructPending
        self.growthReport = growthReport
        self.growthReportPending = growthReportPending
        self.barDrinkReserved = barDrinkReserved
        self.famInRoom = famInRoom
        self.morningTalkPending = morningTalkPending
        self.oneNightJustNow = oneNightJustNow
        self.lustSoulJustLiberated = lustSoulJustLiberated
        self.lussuriaJustReached = lussuriaJustReached
        self.negaPulse = negaPulse
    }


    // 存档向后兼容：confiscatedKeys 为后加字段，旧存档缺失时解码为空数组而非整体失败
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = try c.decode(E2Phase.self, forKey: .phase)
        difficulty = try c.decode(E2Difficulty.self, forKey: .difficulty)
        levelIndex = try c.decode(Int.self, forKey: .levelIndex)
        roundIndex = try c.decode(Int.self, forKey: .roundIndex)
        turnCount = try c.decode(Int.self, forKey: .turnCount)
        playerAlcohol = try c.decode(Double.self, forKey: .playerAlcohol)
        bartenderAlcohol = try c.decode(Double.self, forKey: .bartenderAlcohol)
        playerLimitBase = try c.decode(Double.self, forKey: .playerLimitBase)
        bartenderLimit = try c.decode(Double.self, forKey: .bartenderLimit)
        coins = try c.decode(Int.self, forKey: .coins)
        glasses = try c.decode([E2Glass].self, forKey: .glasses)
        playerGlassIds = try c.decode([Int].self, forKey: .playerGlassIds)
        bartenderGlassIds = try c.decode([Int].self, forKey: .bartenderGlassIds)
        unlockedDrinks = try c.decode([String].self, forKey: .unlockedDrinks)
        hand = try c.decode([E2HandCard].self, forKey: .hand)
        skillRankUps = try c.decode([String: Int].self, forKey: .skillRankUps)
        ownedSouls = try c.decode([String].self, forKey: .ownedSouls)
        keyItems = try c.decode([String].self, forKey: .keyItems)
        confiscatedKeys = try c.decodeIfPresent([String].self, forKey: .confiscatedKeys) ?? []
        levelWinCount = try c.decode(Int.self, forKey: .levelWinCount)
        tpTrack = try c.decode(Double.self, forKey: .tpTrack)
        modifiers = try c.decode(E2RoundModifiers.self, forKey: .modifiers)
        proposedRules = try c.decode([String].self, forKey: .proposedRules)
        proposedChangeCost = try c.decode(Double.self, forKey: .proposedChangeCost)
        pendingTrick = try c.decode(E2PendingTrick.self, forKey: .pendingTrick)
        nextRoundBuffs = try c.decode(E2NextRoundBuffs.self, forKey: .nextRoundBuffs)
        soulOffers = try c.decode([String].self, forKey: .soulOffers)
        diceRoll = try c.decode(Int.self, forKey: .diceRoll)
        roundStarter = try c.decode(E2RoundStarter.self, forKey: .roundStarter)
        isFirstCheer = try c.decode(Bool.self, forKey: .isFirstCheer)
        waitingOn = try c.decodeIfPresent(E2RoundStarter.self, forKey: .waitingOn)
        drinkDeck = try c.decode([String].self, forKey: .drinkDeck)
        rerollCount = try c.decode(Int.self, forKey: .rerollCount)
        famRuleChangeCount = try c.decode(Int.self, forKey: .famRuleChangeCount)
        tpCardOptions = try c.decode([String].self, forKey: .tpCardOptions)
        discardReturnPhase = try c.decodeIfPresent(E2Phase.self, forKey: .discardReturnPhase)
        lastBattleLost = try c.decode(Bool.self, forKey: .lastBattleLost)
        winner = try c.decodeIfPresent(E2Winner.self, forKey: .winner)
        unlockedEndings = try c.decode([String].self, forKey: .unlockedEndings)
        messages = try c.decode([String].self, forKey: .messages)
        log = try c.decode([String].self, forKey: .log)
        // 存档向后兼容：探索模式字段为后加字段，旧存档缺失时按默认值解码
        search = try c.decodeIfPresent(E2SearchState.self, forKey: .search)
        searchMeta = try c.decodeIfPresent(E2SearchMeta.self, forKey: .searchMeta) ?? E2SearchMeta()
        lastDefeatWasOverkill = try c.decodeIfPresent(Bool.self, forKey: .lastDefeatWasOverkill) ?? false
        trickUseCount = try c.decodeIfPresent(Int.self, forKey: .trickUseCount) ?? 0
        playerLevel = try c.decodeIfPresent(Int.self, forKey: .playerLevel) ?? 1
        // 存档向后兼容：结局分流字段（2026-12-12 后加），旧档缺失按默认值解码
        cooldownUseCount = try c.decodeIfPresent(Int.self, forKey: .cooldownUseCount) ?? 0
        fragmentJustSpat = try c.decodeIfPresent(Bool.self, forKey: .fragmentJustSpat) ?? false
        fateChoicePending = try c.decodeIfPresent(Bool.self, forKey: .fateChoicePending) ?? false
        hellRecallPending = try c.decodeIfPresent(Bool.self, forKey: .hellRecallPending) ?? false
        hellgateChoicePending = try c.decodeIfPresent(Bool.self, forKey: .hellgateChoicePending) ?? false
        barDrinkReserved = try c.decodeIfPresent(E2BarDrinkReservation.self, forKey: .barDrinkReserved)
        // 存档向后兼容：一夜情线字段（2026-12-12 EVE_090/100 纵贯线后加），旧档缺失按默认值解码
        famInRoom = try c.decodeIfPresent(Bool.self, forKey: .famInRoom) ?? false
        morningTalkPending = try c.decodeIfPresent(Bool.self, forKey: .morningTalkPending) ?? false
        oneNightJustNow = try c.decodeIfPresent(Bool.self, forKey: .oneNightJustNow) ?? false
        lustSoulJustLiberated = try c.decodeIfPresent(Bool.self, forKey: .lustSoulJustLiberated) ?? false
        lussuriaJustReached = try c.decodeIfPresent(Bool.self, forKey: .lussuriaJustReached) ?? false
        // 存档向后兼容：成长系统字段（2026-12-13 后加），旧档缺失按默认值解码
        totalXP = try c.decodeIfPresent(Int.self, forKey: .totalXP) ?? 0
        battleAlcoholConsumed = try c.decodeIfPresent(Int.self, forKey: .battleAlcoholConsumed) ?? 0
        lp = try c.decodeIfPresent(Int.self, forKey: .lp) ?? 0
        trickUseCounts = try c.decodeIfPresent([String: Int].self, forKey: .trickUseCounts) ?? [:]
        selfDestructPending = try c.decodeIfPresent(Bool.self, forKey: .selfDestructPending) ?? false
        growthReport = try c.decodeIfPresent(E2LevelUpParamDiff.self, forKey: .growthReport)
        growthReportPending = try c.decodeIfPresent(Bool.self, forKey: .growthReportPending) ?? false
        // 存档向后兼容：NegaPulse 字段（reverse §28，2026-12-13 后加），旧档缺失按默认值解码
        negaPulse = try c.decodeIfPresent(E2NegaPulseState.self, forKey: .negaPulse) ?? E2NegaPulseState()
    }
}

/// reverse §28（✅ 第四轮逆向）：NegaPulse 负脉冲演出状态 —— 纯视觉系统。
/// 演出参数（uexp 浮点直读）：attack=0.435 / hold=0.07 / release=0.835 三段包络，
/// 层相位递减 0.677、几何衰减权重 0.3；原作材质后期效果 M_PP_NegaPulse，
/// 2D 适配 = 屏幕暗脉冲泛红涟漪 overlay（视觉近似非精确还原，标注）。
public struct E2NegaPulseState: Equatable, Codable {
    public var enabled: Bool
    public var minAlcohol: Double
    /// 演出已触发次数（UI 层观测其递增来播放脉冲动画 —— 喝酒动画结束后 StartPulse 的一次性事件镜像）
    public var fireCount: Int
    /// 最近一次触发的幅度（=alcoholSum，max 0 —— reverse §28 [+0x78]=max(0,magnitude) 直读）
    public var lastMagnitude: Double
    /// 双倍规则 tag 命中导致静默的次数（SelectInt(0, alcoholSum, hasTag) —— 演出隐藏非 TP 加倍）
    public var suppressedCount: Int

    public init(enabled: Bool = true, minAlcohol: Double = 5, fireCount: Int = 0,
                lastMagnitude: Double = 0, suppressedCount: Int = 0) {
        self.enabled = enabled
        self.minAlcohol = minAlcohol
        self.fireCount = fireCount
        self.lastMagnitude = lastMagnitude
        self.suppressedCount = suppressedCount
    }
}

// MARK: - spec §6.5 探索模式（2D 适配）类型

/// 场景页：吧台区 / 厕所走廊 / 梵房间（2D 适配，原作为 3D 第一人称自由行走）
public enum E2SearchScene: String, Equatable, Codable {
    case bar, toilet, famRoom
}

/// 本次探索由胜利还是败北触发（CS_Search_StartFromWin/Lose 对应）
public enum E2SearchOutcome: String, Equatable, Codable {
    case win = "Win"
    case lose = "Lose"
}

/// 灵魂在探索场景中的落点（FixedSpotCandidates 固定点或随机氛围点）
public struct E2SoulSpot: Equatable, Codable {
    public var soulAsset: String
    /// 交互点 id（原枚举 EBCS_SearchModeInteractPointID，如 WallMirror）或 2D 适配氛围点 id
    public var spotId: String
    public var scene: E2SearchScene
    public var fixed: Bool

    public init(soulAsset: String, spotId: String, scene: E2SearchScene, fixed: Bool) {
        self.soulAsset = soulAsset
        self.spotId = spotId
        self.scene = scene
        self.fixed = fixed
    }
}

/// 凳子选择的待决状态（CS_Serach_ConfirmFinishSearch → CS_Search_FamTalk_Normal 适配）
public struct E2StoolChoice: Equatable, Codable {
    /// 是否已入座（点开凳子后进入选择态）
    public var seated: Bool
    /// 「一杯つきあってよ」本次探索是否已用（探索 1 回に 1 度，数据可证实）
    public var barDrinkUsed: Bool

    public init(seated: Bool = false, barDrinkUsed: Bool = false) {
        self.seated = seated
        self.barDrinkUsed = barDrinkUsed
    }
}

public struct E2SearchState: Equatable, Codable {
    public var scene: E2SearchScene
    public var outcome: E2SearchOutcome
    /// 剩余探索次数（DA_MainGameRule MaxSearchAvailableCount=4 数据已证实）
    public var actionsLeft: Int
    /// 灵魂落点（进入探索时生成；契约后移除）
    public var soulSpots: [E2SoulSpot]
    public var sessionViewedPoints: [String]
    /// 兔子彩蛋：本次探索已触发
    public var rabbitFound: Bool
    /// 本次探索已读梵的资料（CS_EVENT_END07_00 @SetFamRoomDocumentsRead —— 会话旗标「その探索の間だけ」。
    /// 最终设计中该旗标不再门控 END_060（#864 移到吧台画确认），仅作阅读记录保留）
    public var famRoomDocumentsRead: Bool
    /// 一夜情翌晨态（CS_EVENT_090_00 实证：「翌朝: プレイヤーは部屋の中で目覚め」——
    /// 部屋の中を歩けるのはこの翌朝だけ）。true 时导航锁定，内扉 FamRoomExit 是唯一出口。
    public var morningAfterOneNight: Bool
    /// 翌晨书き置き已自动播过（CS_Search_FamRoomMemo 实证「読めるのは目覚めたときの 1 回だけ」）
    public var famRoomMemoShown: Bool
    public var stool: E2StoolChoice

    public init(scene: E2SearchScene, outcome: E2SearchOutcome, actionsLeft: Int,
                soulSpots: [E2SoulSpot], sessionViewedPoints: [String] = [],
                rabbitFound: Bool = false, famRoomDocumentsRead: Bool = false,
                morningAfterOneNight: Bool = false, famRoomMemoShown: Bool = false,
                stool: E2StoolChoice = E2StoolChoice()) {
        self.scene = scene
        self.outcome = outcome
        self.actionsLeft = actionsLeft
        self.soulSpots = soulSpots
        self.sessionViewedPoints = sessionViewedPoints
        self.rabbitFound = rabbitFound
        self.famRoomDocumentsRead = famRoomDocumentsRead
        self.morningAfterOneNight = morningAfterOneNight
        self.famRoomMemoShown = famRoomMemoShown
        self.stool = stool
    }

    // 存档向后兼容：famRoomDocumentsRead/morningAfterOneNight/famRoomMemoShown 为后加字段，旧档缺失解码为 false
    private enum CodingKeys: String, CodingKey {
        case scene, outcome, actionsLeft, soulSpots, sessionViewedPoints, rabbitFound, famRoomDocumentsRead
        case morningAfterOneNight, famRoomMemoShown, stool
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scene = try c.decode(E2SearchScene.self, forKey: .scene)
        outcome = try c.decode(E2SearchOutcome.self, forKey: .outcome)
        actionsLeft = try c.decode(Int.self, forKey: .actionsLeft)
        soulSpots = try c.decodeIfPresent([E2SoulSpot].self, forKey: .soulSpots) ?? []
        sessionViewedPoints = try c.decodeIfPresent([String].self, forKey: .sessionViewedPoints) ?? []
        rabbitFound = try c.decodeIfPresent(Bool.self, forKey: .rabbitFound) ?? false
        famRoomDocumentsRead = try c.decodeIfPresent(Bool.self, forKey: .famRoomDocumentsRead) ?? false
        morningAfterOneNight = try c.decodeIfPresent(Bool.self, forKey: .morningAfterOneNight) ?? false
        famRoomMemoShown = try c.decodeIfPresent(Bool.self, forKey: .famRoomMemoShown) ?? false
        stool = try c.decodeIfPresent(E2StoolChoice.self, forKey: .stool) ?? E2StoolChoice()
    }
}

/// 探索模式跨探索段持久层（存档可续玩：ResumeSearchMode 语义）
public struct E2SearchMeta: Equatable, Codable {
    /// 三联画已看（FamRoomPainting/ToiletPainting/BarPainting —— 数据可证实顺序解锁链）
    public var paintingsSeen: [String]
    /// 兔子已累计发现次数（收藏要素）
    public var rabbitTotalFound: Int
    /// 超醉（overkill）败北次数 —— TripDeath 楼梯摔死抽选资格（END05）
    public var overkillDefeats: Int
    /// 残机（LP）——仅记录不消耗（DecreaseLP 属 meta 层未实现，任务约束）
    public var lifePoints: Int
    /// 已累计探索段数（统计，SEARCH_COUNT 对应）
    public var searchSessions: Int
    /// LEVEL3+ 超醉胜利累计次数（EVE_080 触发依据 —— CS_EVENT_080_00 实证）
    public var overkillWins: Int
    /// 一夜情累计次数（CS_EVENT_090_00/100_00 实证：@RecordOneNight 计数，
    /// 第 3 次入房 → END_010 LUSSURIA「ゲームルールの回数（3 回）」）
    public var oneNightCount: Int
    /// 色欲之魂已解放（CS_EVENT_090_00 实证：@MarkTipAcquired ID=LustSoul ——
    /// 「解放すると…探索に色欲の魂が出る」。Lust 灵魂的「解放 ID 前置」在解析数据中
    /// 为空字段（未登记 —— 缺失标注），按 CS 一手注释实现此门）
    public var lustSoulLiberated: Bool

    public init(paintingsSeen: [String] = [], rabbitTotalFound: Int = 0,
                overkillDefeats: Int = 0, lifePoints: Int = 3, searchSessions: Int = 0,
                overkillWins: Int = 0, oneNightCount: Int = 0, lustSoulLiberated: Bool = false) {
        self.paintingsSeen = paintingsSeen
        self.rabbitTotalFound = rabbitTotalFound
        self.overkillDefeats = overkillDefeats
        self.lifePoints = lifePoints
        self.searchSessions = searchSessions
        self.overkillWins = overkillWins
        self.oneNightCount = oneNightCount
        self.lustSoulLiberated = lustSoulLiberated
    }

    // 存档向后兼容：overkillWins/oneNightCount/lustSoulLiberated 为后加字段，旧档缺失解码为默认值
    private enum CodingKeys: String, CodingKey {
        case paintingsSeen, rabbitTotalFound, overkillDefeats, lifePoints, searchSessions, overkillWins
        case oneNightCount, lustSoulLiberated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paintingsSeen = try c.decodeIfPresent([String].self, forKey: .paintingsSeen) ?? []
        rabbitTotalFound = try c.decodeIfPresent(Int.self, forKey: .rabbitTotalFound) ?? 0
        overkillDefeats = try c.decodeIfPresent(Int.self, forKey: .overkillDefeats) ?? 0
        lifePoints = try c.decodeIfPresent(Int.self, forKey: .lifePoints) ?? 3
        searchSessions = try c.decodeIfPresent(Int.self, forKey: .searchSessions) ?? 0
        overkillWins = try c.decodeIfPresent(Int.self, forKey: .overkillWins) ?? 0
        oneNightCount = try c.decodeIfPresent(Int.self, forKey: .oneNightCount) ?? 0
        lustSoulLiberated = try c.decodeIfPresent(Bool.self, forKey: .lustSoulLiberated) ?? false
    }
}
