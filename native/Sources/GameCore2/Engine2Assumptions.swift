//
//  Engine2Assumptions.swift
//  GameCore2 — 1:1 port of src/engine2/assumptions.ts.
//
//  spec 全文：字节码未证实的部分统一集中在此文件，全部可配置可替换。
//  每一处引用见 Engine2.swift 注释中的 spec §x (A#) 标注。
//

import Foundation

/// 假设 A1–A18 汇总（spec docs/engine-v2-spec.md）。
/// 所有魔法数禁止散写在引擎逻辑里，必须从这里取。
public struct E2Assumptions {
    /// A1: L1 无 RerollCostBase —— 取费用 0（免费重掷）
    public var a1_level1RerollCost: Double = 0

    /// A2: 酒保选杯算法未知 —— 均匀随机
    public var a2_bartenderUniformRandom: Bool = true

    /// A3: Cheer 双方同时结算，爆杯判定在双方结算后统一进行
    public var a3_simultaneousCheerResolution: Bool = true

    /// A4: 基础每轮抽卡数
    public var a4_defaultDrawCountPerTurn: Int = 1

    /// A5: 玩家可接受或拒绝女神规则提案，拒绝则无修饰
    public var a5_rejectMeansNoModifier: Bool = true

    /// A6: 每轮开局掷硬币决定谁先选杯
    public var a6_coinFlipEveryRound: Bool = true

    /// A7: 发杯模板（数据已证实存在于 DA_DeckTemplate00-03，此处补录）：
    /// 模板00: 3强3弱 权重60 / 模板01: 4强2弱 权重40 / 模板02: 5强1弱 / 模板03: 6强
    public var a7_deckTemplates: [E2DeckPattern] = [
        E2DeckPattern(strongCount: 3, weakCount: 3, weight: 60),
        E2DeckPattern(strongCount: 4, weakCount: 2, weight: 40),
        E2DeckPattern(strongCount: 5, weakCount: 1, weight: 20),
        E2DeckPattern(strongCount: 6, weakCount: 0, weight: 10),
    ]

    /// A7 补充：DrinkDeckPatterns（3 杯型）为每轮补杯批次的强弱组合
    public var a7_refillBatchSize: Int = 3

    /// A8: TP 轨道仅记录，不强制行为
    public var a8_tpTrackOnly: Bool = true

    /// A10: 手牌上限 4（原型沿用值），灵魂 HandLimitBonus 加法加成
    public var a10_handLimitBase: Int = 4

    /// A11: 自毁卡实现开关（语义存疑，低优先实现）
    public var a11_selfDestructEnabled: Bool = false

    /// A12: 女神规则效果持续一轮
    public var a12_ruleDurationOneRound: Bool = true

    /// A13: EventMagnitude 为倍率/强度系数
    public var a13_magnitudeIsMultiplier: Bool = true

    /// A14: 灵魂 PassiveEffect 加法叠加
    public var a14_passiveAdditive: Bool = true

    /// A15: 获胜进入灵魂酒吧出现 3 个候选，按 drawWeight 加权
    public var a15_soulOfferCount: Int = 3
    /// A15 补充：drawWeight 为 nil 的灵魂使用的基础权重
    public var a15_soulDefaultWeight: Double = 1

    /// A16: 胜利奖励占位公式 40 + level×15 + round×10
    public var a16_rewardBase: Double = 40
    public var a16_rewardPerLevel: Double = 15
    public var a16_rewardPerRound: Double = 10

    /// A17: 诡计税税率占位 —— 每用一张主动卡 10 硬币
    public var a17_trickTaxPerCard: Int = 10

    /// A18: 结局解锁点沿用原型
    public var a18_endingDraw: String = "T_ENDING_000"
    public var a18_endingLose: String = "T_ENDING_010"
    public var a18_endingWinNormal: String = "T_ENDING_020"
    public var a18_endingWinHard: String = "T_ENDING_100"

    /// 实现补充假设：弱酒阈值（≤ 此度数算弱杯）
    public var weakAlcoholThreshold: Double = 2
    /// 实现补充假设：开局手牌（查验+双杯双饮，原型沿用）
    public var initialHand: [String] = ["DA_SkillItemV2_0001", "DA_SkillItemV2_0002"]
    /// 实现补充假设：错乱之钟 randomPercent 为成功率
    public var madnessBellPercentIsSuccess: Bool = true
    /// 实现补充假设：天堂地狱正面=水 / 反面=地狱生命之水
    public var heavenHellHeadsIsWater: Bool = true
    /// 实现补充假设：规则提案出现时机为每轮结束时，被接受后作用于下一轮
    public var ruleAppliesToNextRound: Bool = true

    public init() {}

    /// TS `ASSUMPTIONS` 默认值单例
    public static let standard = E2Assumptions()
}
