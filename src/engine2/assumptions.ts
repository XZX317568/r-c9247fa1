// v2.1 字节码裁决版：已证伪的假设移除；仍为假设/黑盒的部分全部集中在此，可配置可替换。
// 每条注明来源（spec §x / 裁决 A# / 实现补充假设）。
// spec docs/engine-v2-spec.md v2.1（唯一事实来源）

export const ASSUMPTIONS = {
  // ---------- 字节码裁决后「仍未定」的假设（native 黑盒占位） ----------

  /** A1: L1 无 RerollCostBase —— native GetCoinChangeFamRuleCost 对 base=0 的处理未知（§11-3）。
   *  占位：L1 重掷费用基数 0。 */
  a1_level1RerollCost: 0,

  /** 重掷费用递增曲线占位（§11-3 native 黑盒）：cost = base × (rerollCount + 1)，线性递增。
   *  实现注：字节码有一处 +5 死代码非权威，线性 base×(count+1) 为最接近的可实现形式。 */
  rerollCostLinearGrowth: true,

  /** 牌堆规模占位（实现补充假设）：字节码只见 ShuffleDrinkDeck(5)+TakeDrinkFromDeck，
   *  牌堆容量未知。取 4 批 × 3 杯 = 12 张。 */
  deckBatchCount: 4,

  /** 重掷行为占位（实现补充假设）：字节码为「ShuffleDrinkDeck(5)+TakeDrinkFromDeck+AddGlassToBoard 一次一杯」，
   *  即每次重掷随机换掉桌面一杯；被换下的酒随机插回牌堆。 */
  rerollReplacesOneGlass: true,

  /** A4: 酒后抽卡权重 RandomDrawRate/HandCountDrawDecay —— 全在 native GetAdditionalSkillRandom（§11-8）。
   *  占位：酒的 AdditionalSkills 权重和视为百分比（数据 70+20+10=100），roll<sum 命中按权重抽、否则空手。 */
  a4_drinkDrawWeightIsPercent: true,

  /** A9: rank 由醉意阈值解锁 —— 判定应在 native CanUseTrick（§11-7）。
   *  占位：玩家当前醉意 ≥ rankRequiredAlcohol[rank] 即解锁；呕吐之吻为 OffsetFromAlcoholMax（数据已证实）。 */
  a9_rankMode: 'threshold' as const,

  /** A10: 手牌上限数值在 native（§11-8）。超限强制弃牌机制已证实。占位 4。 */
  a10_handLimitBase: 4,

  /** A11: 自毁（冷静连用 3 次烧毁）—— IsTrickOveruseSelfDestructPending 存在已证实，计数语义在 native（§11-9）。
   *  低优先实现：false = 仅记录计数不触发。 */
  a11_selfDestructEnabled: false,

  /** A12: 规则效果持续轮数 —— native ApplyFamSkill 黑盒。占位：持续一轮。 */
  a12_ruleDurationOneRound: true,

  /** A13: EventMagnitude 无消费算术（结构体恒为 0）。占位：倍率系数。 */
  a13_magnitudeIsMultiplier: true,

  /** A14: 灵魂 PassiveEffect 加法叠加 —— 灵魂系统不在本批 GA 蓝图内。占位：加法。 */
  a14_passiveAdditive: true,

  /** A15: 灵魂酒吧 3 候选（3 选 1 证实；加权在 native；灵魂酒吧是否同机制未直接证实） */
  a15_soulOfferCount: 3,
  a15_soulDefaultWeight: 1,

  /** A16: 胜利硬币公式 —— native CalcVictoryCoinReward() 一次算（§11-2），
   *  占位公式 40+level×15+round×10「证伪风险高」，仅供测试闭环。 */
  a16_rewardBase: 40,
  a16_rewardPerLevel: 15,
  a16_rewardPerRound: 10,

  /** A17: 诡计税税率 —— native GetTrickUseCoinCost（§11-7）。占位每卡 10 硬币。 */
  a17_trickTaxPerCard: 10,

  /** 换规则费用（§11-6 native 黑盒 GetFamRuleChangeCost）：占位基础 10 硬币起，
   *  每次更换递增 cost = base × (famRuleChangeCount + 1)。 */
  famRuleChangeCostBase: 10,

  /** 上桌桌面构成奖励 CalcDrinkDeckBonus（§11-4 native 黑盒）：
   *  占位公式 = 特殊酒数量 × perSpecial + 同度数对数 × perPair。 */
  drinkDeckBonus: {
    perSpecialDrink: 5,
    perSameAlcoholPair: 3,
  },

  /** TP 累加（§2.8：native Drink() 内推测按酒的 TP 1-3 跨回合累计）。
   *  占位：玩家喝酒时按酒 tp 字段累加 tpTrack，满 3 在胜利结算触发免费 3 选 1 并清零。 */
  tpPerGlass: true,

  /** A18: 结局解锁点 —— 继续=Ending 6 / 离开=Ending 5 证实（WB_Ending_Kari 参数）；
   *  其余结局占位沿用原型。 */
  a18_endingDraw: 'T_ENDING_000',
  a18_endingLose: 'T_ENDING_010',
  a18_endingWinNormal: 'T_ENDING_020',
  a18_endingWinHard: 'T_ENDING_100',

  // ---------- 实现补充假设（字节码无直接证据的小决策） ----------

  /** 弱酒阈值（≤ 此度数算弱杯，用于 DrinkDeckPatterns 强/弱分类） */
  weakAlcoholThreshold: 2,
  /** 开局手牌（原型沿用：查验+双杯双饮） */
  initialHand: ['DA_SkillItemV2_0001', 'DA_SkillItemV2_0002'],
  /** 错乱之钟 randomPercent 为成功率（rank3=100 必定成功的描述可证实） */
  madnessBellPercentIsSuccess: true,
  /** 天堂地狱正面=水 / 反面=地狱生命之水 */
  heavenHellHeadsIsWater: true,
  /** 规则提案被接受后作用于下一轮 */
  ruleAppliesToNextRound: true,
  /** 1stCheers 不确定性（§2.1）：骰子决定正常循环先手，但开局第一杯玩家固定先选。
   *  实现：每场战斗第一轮选杯玩家固定先选，之后按骰子先手。 */
  firstCheerPlayerFirst: true,
  /** 特殊酒混入强池的基础概率（炼狱七宗罪 ×2） */
  specialDrinkBaseChance: 0.25,

  // ---------- spec §6.5 探索模式（2D 适配；触发语义凡推断均在此标注） ----------

  /** 探索模式开关：true = 战斗胜利/败北后进入探索（默认路径，2D 适配）；
   *  false = 旧版直接 soulBar / 立即再战（降级与回归测试路径） */
  searchModeEnabled: true,

  /** 探索次数上限（DA_MainGameRule MaxSearchAvailableCount=4 数据已证实）。
   *  恢复语义（推断·中置信）：每次进入探索重置为 4 —— 原作 CS_Search_BarDrink 注释
   *  「探索回数は使わない」「探索回数・統計が増える」表明按次消耗+按段重置，分母
   *  SearchAvailableCountDenominator=5 的精确语义未知（native 黑盒），
   *  记录于此不做消费（占位理解：总池 5 中取 4 可用）。 */
  searchMaxActions: 4,

  /** 探索次数消耗表（CS 注释直接证实「使わない」的点为 0，其余推断·低置信为 1）：
   *  - 钥匙展示/画/兔子：0（CS 明文证实不消耗）
   *  - 场景内移动/导航门：0（推断——原作自由行走无消耗证据）
   *  - 书堆/其他调查点：1（推断·低置信——MaxSearchAvailableCount 的消费点无直接数据） */
  searchCostInspect: 1,
  searchCostFreePoints: ['KeyItemSilver', 'KeyItemGold', 'KeyItemGoddessFragment', 'PaintingBar', 'PaintingToilet', 'PaintingFamRoom', 'Rabbit', 'DoorToToilet', 'FamRoomExit', 'Stool'],

  /** 楼梯摔死（END05 / END_040 系）：超醉败北后从厕所回吧台时抽选。
   *  概率（CS_Search_DoorToBar 注释证实「確率はゲームルール」但数值未在解析数据中找到——
   *  按注释实现并标注：未到達 50% / 到達後 5%） */
  tripDeathRateFirst: 0.5,
  tripDeathRateAfter: 0.05,
  /** 超醉阈值偏移：玩家醉意 ≥ 上限 + 此值 视为 overkill（与终杯宣告 +10 口径对齐，推断·低置信） */
  overkillThreshold: 10,
  /** END05 结局 id（占位——原作 END_040 DARLING DIED 系列，CS 注释写 END05 台本） */
  endingTripDeath: 'T_ENDING_END05',
  /** 三联画集齐结局 END_060 PANDORA'S BOX（CS_Search_Painting_* 注释证实触发链） */
  endingPandora: 'T_ENDING_END060',

  /** 探索随机灵魂点数（推断·低置信：无字节码证据，取 3 与灵魂酒吧 3 候选同量级） */
  searchRandomSoulCount: 3,
};

export type Assumptions = typeof ASSUMPTIONS;
