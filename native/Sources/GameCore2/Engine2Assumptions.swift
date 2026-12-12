//
//  Engine2Assumptions.swift
//  GameCore2 — 1:1 port of src/engine2/assumptions.ts (v2.1 字节码裁决版).
//
//  已证伪的假设移除；仍为假设/黑盒的部分全部集中在此，可配置可替换。
//  每条注明来源（spec docs/engine-v2-spec.md §x / 裁决 A# / 实现补充假设）。
//

import Foundation

/// v2.1 假设汇总。所有魔法数禁止散写在引擎逻辑里，必须从这里取。
public struct E2Assumptions {

    // MARK: - 字节码裁决后「仍未定」的假设（native 黑盒占位）

    /// A1: L1 无 RerollCostBase —— native GetCoinChangeFamRuleCost 对 base=0 的处理未知（§11-3）。
    /// 占位：L1 重掷费用基数 0。
    public var a1_level1RerollCost: Double = 0

    /// 重掷费用递增曲线占位（§11-3 native 黑盒）：cost = base × (rerollCount + 1)，线性递增。
    /// 实现注：字节码有一处 +5 死代码非权威，线性 base×(count+1) 为最接近的可实现形式。
    public var rerollCostLinearGrowth: Bool = true

    /// 牌堆规模占位（实现补充假设）：字节码只见 ShuffleDrinkDeck(5)+TakeDrinkFromDeck，
    /// 牌堆容量未知。取 4 批 × 3 杯 = 12 张。
    public var deckBatchCount: Int = 4

    /// 重掷行为占位（实现补充假设）：字节码为「ShuffleDrinkDeck(5)+TakeDrinkFromDeck+AddGlassToBoard 一次一杯」，
    /// 即每次重掷随机换掉桌面一杯；被换下的酒随机插回牌堆。
    public var rerollReplacesOneGlass: Bool = true

    /// A4: 酒后抽卡权重 RandomDrawRate/HandCountDrawDecay —— 全在 native GetAdditionalSkillRandom（§11-8）。
    /// 占位：酒的 AdditionalSkills 权重和视为百分比（数据 70+20+10=100），roll<sum 命中按权重抽、否则空手。
    public var a4_drinkDrawWeightIsPercent: Bool = true

    /// A10: 手牌上限数值在 native（§11-8）。超限强制弃牌机制已证实。占位 4。
    public var a10_handLimitBase: Int = 4

    /// A11: 自毁（冷静连用 3 次烧毁）—— IsTrickOveruseSelfDestructPending 存在已证实，计数语义在 native（§11-9）。
    /// 低优先实现：false = 仅记录计数不触发。
    public var a11_selfDestructEnabled: Bool = false

    /// A12: 规则效果持续轮数 —— native ApplyFamSkill 黑盒。占位：持续一轮。
    public var a12_ruleDurationOneRound: Bool = true

    /// A13: EventMagnitude 无消费算术（结构体恒为 0）。占位：倍率系数。
    public var a13_magnitudeIsMultiplier: Bool = true

    /// A14: 灵魂 PassiveEffect 加法叠加 —— 灵魂系统不在本批 GA 蓝图内。占位：加法。
    public var a14_passiveAdditive: Bool = true

    /// A15: 灵魂酒吧 3 候选（3 选 1 证实；加权在 native；灵魂酒吧是否同机制未直接证实）
    public var a15_soulOfferCount: Int = 3
    public var a15_soulDefaultWeight: Double = 1

    /// A16: 胜利硬币公式 —— native CalcVictoryCoinReward() 一次算（§11-2），
    /// 占位公式 40+level×15+round×10「证伪风险高」，仅供测试闭环。
    public var a16_rewardBase: Double = 40
    public var a16_rewardPerLevel: Double = 15
    public var a16_rewardPerRound: Double = 10

    /// A17: 诡计税税率 —— native GetTrickUseCoinCost（§11-7）。占位每卡 10 硬币。
    public var a17_trickTaxPerCard: Int = 10

    /// 换规则费用（§11-6 native 黑盒 GetFamRuleChangeCost）：占位基础 10 硬币起，
    /// 每次更换递增 cost = base × (famRuleChangeCount + 1)。
    public var famRuleChangeCostBase: Double = 10

    /// 上桌桌面构成奖励 CalcDrinkDeckBonus（§11-4 native 黑盒）：
    /// 占位公式 = 特殊酒数量 × perSpecial + 同度数对数 × perPair。
    public var drinkDeckBonusPerSpecialDrink: Double = 5
    public var drinkDeckBonusPerSameAlcoholPair: Double = 3

    /// TP 累加（§2.8：native Drink() 内推测按酒的 TP 1-3 跨回合累计）。
    /// 占位：玩家喝酒时按酒 tp 字段累加 tpTrack，满 3 在胜利结算触发免费 3 选 1 并清零。
    public var tpPerGlass: Bool = true

    /// A18: 结局解锁点 —— 继续=Ending 6 / 离开=Ending 5 证实（WB_Ending_Kari 参数）；
    /// 其余结局占位沿用原型。
    public var a18_endingDraw: String = "T_ENDING_000"
    public var a18_endingLose: String = "T_ENDING_010"
    public var a18_endingWinNormal: String = "T_ENDING_020"
    public var a18_endingWinHard: String = "T_ENDING_100"

    // MARK: - 实现补充假设（字节码无直接证据的小决策）

    /// 弱酒阈值（≤ 此度数算弱杯，用于 DrinkDeckPatterns 强/弱分类）
    public var weakAlcoholThreshold: Double = 2
    /// 开局手牌（原型沿用：查验+双杯双饮）
    public var initialHand: [String] = ["DA_SkillItemV2_0001", "DA_SkillItemV2_0002"]
    /// 错乱之钟 randomPercent 为成功率（rank3=100 必定成功的描述可证实）
    public var madnessBellPercentIsSuccess: Bool = true
    /// 天堂地狱正面=水 / 反面=地狱生命之水
    public var heavenHellHeadsIsWater: Bool = true
    /// 规则提案被接受后作用于下一轮
    public var ruleAppliesToNextRound: Bool = true
    /// 1stCheers 不确定性（§2.1）：骰子决定正常循环先手，但开局第一杯玩家固定先选。
    /// 实现：每场战斗第一轮选杯玩家固定先选，之后按骰子先手。
    public var firstCheerPlayerFirst: Bool = true
    /// 特殊酒混入强池的基础概率（炼狱七宗罪 ×2）
    public var specialDrinkBaseChance: Double = 0.25

    // MARK: - spec §6.5 探索模式（2D 适配；触发语义凡推断均在此标注）

    /// 探索模式开关：true = 战斗胜利/败北后进入探索（默认路径）；false = 旧版直接 soulBar / 立即再战（降级路径）
    public var searchModeEnabled: Bool = true

    /// 探索次数上限（DA_MainGameRule MaxSearchAvailableCount=4 数据已证实）。
    /// 恢复语义（推断·中置信）：每次进入探索重置为 4 —— SearchAvailableCountDenominator=5
    /// 精确语义未知（native 黑盒），记录不做消费（占位理解：总池 5 中取 4 可用）。
    public var searchMaxActions: Int = 4

    /// 探索次数消耗表（CS 注释直接证实「使わない」的点为 0，其余推断·低置信为 1）
    public var searchCostInspect: Int = 1
    public var searchCostFreePoints: [String] = ["KeyItemSilver", "KeyItemGold", "KeyItemGoddessFragment",
        "PaintingBar", "PaintingToilet", "PaintingFamRoom", "Rabbit", "DoorToToilet", "FamRoomExit", "Stool"]

    /// 楼梯摔死（END05 / END_040 系）：超醉败北后从厕所回吧台时抽选。
    /// 概率（CS_Search_DoorToBar 注释证实「確率はゲームルール」但数值未在解析数据中找到 —— 按注释实现并标注：未到達 50% / 到達後 5%）
    public var tripDeathRateFirst: Double = 0.5
    public var tripDeathRateAfter: Double = 0.05
    /// 超醉阈值偏移：玩家醉意 ≥ 上限 + 此值 视为 overkill（推断·低置信）
    public var overkillThreshold: Double = 10
    /// END05 结局 id（占位 —— 原作 END_040 DARLING DIED 系列）
    public var endingTripDeath: String = "T_ENDING_END05"
    /// 三联画集齐结局 END_060 PANDORA'S BOX（CS_Search_Painting_* 注释证实触发链）
    public var endingPandora: String = "T_ENDING_END060"

    /// 探索随机灵魂点数（推断·低置信：无字节码证据，取 3 与灵魂酒吧 3 候选同量级）
    public var searchRandomSoulCount: Int = 3

    public init() {}

    /// TS `ASSUMPTIONS` 默认值单例
    public static let standard = E2Assumptions()
}
