// spec 全文：字节码未证实的部分统一集中在此文件，全部可配置可替换。
// 每一处引用见 engine.ts 注释中的 // spec §x (A#) 标注。

/**
 * 假设 A1–A18 汇总（spec docs/engine-v2-spec.md）。
 * 所有魔法数禁止散写在引擎逻辑里，必须从这里取。
 */
export const ASSUMPTIONS = {
  /** A1: L1 无 RerollCostBase —— 取费用 0（免费重掷） */
  a1_level1RerollCost: 0,

  /** A2: 酒保选杯算法未知 —— 均匀随机 */
  a2_bartenderUniformRandom: true,

  /** A3: Cheer 双方同时结算，爆杯判定在双方结算后统一进行 */
  a3_simultaneousCheerResolution: true,

  /** A4: 抽卡按 RandomDrawRate 加权；手牌每多一张该卡，其权重乘 HandCountDrawDecay（数据 0.7）。
   *  handCountDrawDecay 为 null 的卡不衰减。 */
  a4_defaultDrawCountPerTurn: 1,

  /** A5: 玩家可接受或拒绝女神规则提案，拒绝则无修饰 */
  a5_rejectMeansNoModifier: true,

  /** A6: 每轮开局掷硬币决定谁先选杯 */
  a6_coinFlipEveryRound: true,

  /** A7: 发杯模板（数据已证实存在于 DA_DeckTemplate00-03，但不在语义目录内，此处补录）：
   *  模板00: 3强3弱 权重60 / 模板01: 4强2弱 权重40 / 模板02: 5强1弱 / 模板03: 6强 */
  a7_deckTemplates: [
    { strongCount: 3, weakCount: 3, weight: 60 },
    { strongCount: 4, weakCount: 2, weight: 40 },
    { strongCount: 5, weakCount: 1, weight: 20 },
    { strongCount: 6, weakCount: 0, weight: 10 },
  ] as { strongCount: number; weakCount: number; weight: number }[],

  /** A7 补充：DrinkDeckPatterns（3 杯型）为每轮补杯批次的强弱组合 —— 实现中用于空位补杯 */
  a7_refillBatchSize: 3,

  /** A8: TP 轨道仅记录，不强制行为（梵诡进度待证实） */
  a8_tpTrackOnly: true,

  /** A9: 玩家当前醉意 ≥ rankRequiredAlcohol[rank] 即解锁对应 rank，每张卡独立判定。
   *  呕吐之舌为 OffsetFromAlcoholMax 模式：醉意 ≥ 上限 + 阈值（负值偏移）。 */
  a9_rankMode: 'threshold' as const,

  /** A10: 手牌上限 4（原型沿用值），灵魂 HandLimitBonus 加法加成 */
  a10_handLimitBase: 4,

  /** A11: 自毁卡（冷静）每张最多连用 selfDestructUseCount（数据 3）次后烧毁 —— 语义存疑，低优先实现。
   *  实现选择：单场战斗中每打出一张冷静计数一次，累计 3 次的同名卡在打第 3 次时仍生效（计数仅记录）。 */
  a11_selfDestructEnabled: false,

  /** A12: 女神规则效果持续一轮 */
  a12_ruleDurationOneRound: true,

  /** A13: EventMagnitude 为倍率/强度系数（双倍 ×2、三倍 ×3 与描述一致） */
  a13_magnitudeIsMultiplier: true,

  /** A14: 灵魂 PassiveEffect 加法叠加 */
  a14_passiveAdditive: true,

  /** A15: 获胜进入灵魂酒吧出现 3 个候选，按 drawWeight 加权，符合 AppearCondition 过滤 */
  a15_soulOfferCount: 3,
  /** A15 补充：drawWeight 为 null 的灵魂使用的基础权重 */
  a15_soulDefaultWeight: 1,

  /** A16: 胜利奖励占位公式 40 + level×15 + round×10（字节码未证实，标注占位） */
  a16_rewardBase: 40,
  a16_rewardPerLevel: 15,
  a16_rewardPerRound: 10,

  /** A17: 诡计税税率占位 —— 每用一张主动卡 10 硬币 */
  a17_trickTaxPerCard: 10,

  /** A18: 结局解锁点沿用原型 —— 双倒 T_ENDING_000、失败 T_ENDING_010、通关 T_ENDING_020/100 */
  a18_endingDraw: 'T_ENDING_000',
  a18_endingLose: 'T_ENDING_010',
  a18_endingWinNormal: 'T_ENDING_020',
  a18_endingWinHard: 'T_ENDING_100',

  /** 实现补充假设：弱酒阈值（≤ 此度数算弱杯，用于模板发杯强/弱分类） */
  weakAlcoholThreshold: 2,
  /** 实现补充假设：开局手牌（查验+双杯双饮，原型沿用） */
  initialHand: ['DA_SkillItemV2_0001', 'DA_SkillItemV2_0002'],
  /** 实现补充假设：错乱之钟 randomPercent 为成功率（100% 必定成功的描述可证实） */
  madnessBellPercentIsSuccess: true,
  /** 实现补充假设：天堂地狱正面=水 / 反面=地狱生命之水 */
  heavenHellHeadsIsWater: true,
  /** 实现补充假设：规则提案出现时机为每轮结束时，被接受后作用于下一轮 */
  ruleAppliesToNextRound: true,
};

export type Assumptions = typeof ASSUMPTIONS;
