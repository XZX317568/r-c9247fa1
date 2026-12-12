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

  /** A9: rank 由醉意阈值解锁 —— 判定应在 native CanUseTrick（§11-7）。
   *  占位：玩家当前醉意 ≥ rankRequiredAlcohol[rank] 即解锁；呕吐之吻为 OffsetFromAlcoholMax（数据已证实）。 */
  a9_rankMode: 'threshold' as const,

  /** A11: 自毁（冷静 1 场 3 次 → END06/END_050）—— CS_EVENT_END06_00 注释实证
   *  「1 試合で 3 回，2026-11-04 ユーザーと決定」+ IsTrickOveruseSelfDestructPending 存在已证实。
   *  已实现：true = 第 3 次使用冷静直接结算 END06 败北。 */
  a11_selfDestructEnabled: true,

  /** A12: 规则效果持续轮数 —— native ApplyFamSkill 黑盒。占位：持续一轮。 */
  a12_ruleDurationOneRound: true,

  /** A13: EventMagnitude 无消费算术（结构体恒为 0）。占位：倍率系数。 */
  a13_magnitudeIsMultiplier: true,

  /** A14: 灵魂 PassiveEffect 加法叠加 —— 灵魂系统不在本批 GA 蓝图内。占位：加法。 */
  a14_passiveAdditive: true,

  /** A15: 灵魂酒吧 3 候选（3 选 1 证实；加权在 native；灵魂酒吧是否同机制未直接证实） */
  a15_soulOfferCount: 3,
  a15_soulDefaultWeight: 1,

  /** A17 已证伪（reverse §4）：诡计税为递增制 floor(coinMult × taxBase × 已用卡数)。
   *  trickTaxBase 数据资产字段未在语义目录直存（🟡 obj+0x1c），默认 1.0。 */
  trickTaxBase: 1,
  /** reverse §3/§2：通用费用乘区（native finite_or_1：<0 或非有限按 1.0 计，🟡 语义为难度/规则修正）。
   *  语义目录无直存字段，默认 1.0 —— 公式本身已逆向证实，倍率来源待实机对照。 */
  coinMult1: 1,
  coinMult2: 1,
  /** reverse §3：免费重掷次数 —— native 从 GameState 读取（对象缺失兜底 10，"慷慨"语义）。
   *  引擎无 meta 层字段，采用 native 兜底默认 10；灵魂 FreeChangeCountBonus 在其上累加。 */
  freeRerollDefault: 10,

  /** reverse §15：换规则费用 = 条目自带 ChangeCost × 双乘区（🟡 次数递增细则未完全确认，
   *  保守实现：仅条目价 × 乘区，不计次数递增 —— 递增方向已证实但乘法结构 🟡）。
   *  提案无对应条目时的兜底价。 */
  famRuleChangeFallbackCost: 50,

  /** reverse §2：胜利硬币 = floor(coinMult × (双方醉意和 + min(5, X)))，X 语义 🟡
   *  （疑为剩余回合/连击类计数），对象缺失时 native 按 5 计 —— 此处同。 */
  victoryBonusDefault: 5,
  victoryBonusCap: 5,

  /** TP 累加（§2.8：native Drink() 内推测按酒的 TP 1-3 跨回合累计）。
   *  占位：玩家喝酒时按酒 tp 字段累加 tpTrack，满 3 在胜利结算触发免费 3 选 1 并清零。
   *  reverse §28 裁决✅：TP 全链纯整数加法，无任何倍率 —— 原「TP 加倍」机制不存在
   *  （逆向任务书误读），引擎不得实现任何 TP 加倍逻辑。 */
  tpPerGlass: true,

  // ---------- reverse §28/§29（第四轮逆向 2026-12-13）效果链与 NegaPulse ----------

  /** reverse §29（✅ 汇编直读，🟡 实机验证待做）：未消耗杯效果聚合 = 最大值聚合（只增不减）
   *  —— `cmp eax,edi; jle skip` 序列直读，多个正增益效果取最强者而非叠加；
   *  负向变换（恶魔之肝/减免）在 max 路径上对未消耗杯恒为惰性（永远不 > base）。
   *  已消耗杯路径为串联覆盖（逐个变换直取最后值）。
   *  🟡「未消耗」标注本身的语义存疑（reverse §29 标注，+0x54 疑为已消耗/开杯标志——
   *  喝下的杯物理上正是「被消耗」的，若按「消耗杯走串联」理解则负向效果生效、
   *  与恶魔之肝/双杯双饮的设计语义一致）。本引擎按「任务书字面口径」默认走 max 路径，
   *  此开关可反转裁决（false = 喝下的杯按已消耗走串联覆盖路径）。 */
  drinkGlassesUseMaxAggregation: true,

  /** reverse §28（✅ 直读 + DA_NegaPulse uexp 参数）：NegaPulse 负脉冲演出 —— 纯视觉，
   *  无任何玩法数值产出（TP 加倍证伪）。触发门 = enabled && alcoholSum >= minAlcohol；
   *  双倍规则 tag（本引擎：度数倍率规则 magnitude>1 生效时，推断·低置信归属——
   *  🟡 tag 具体规则归属仍在蓝图层未还原）命中时传 alcoholSum=0 → 演出静默。 */
  negaPulseEnabled: true,
  /** DA_NegaPulse.MinAlcohol=5（uexp 前缀 int 区疑读 🟡，与 Drink() 烈酒标志 [+0x1a1] 的 5 互证） */
  negaPulseMinAlcohol: 5,
  /** reverse §28 演出包络（✅ uexp 浮点直读）：attack/hold/release 三段秒数 + 几何衰减参数。
   *  原作是材质后期效果（M_PP_NegaPulse 三轨道涟漪），2D 适配 = 屏幕暗脉冲/泛红涟漪 overlay，
   *  视觉近似非精确还原（标注）。 */
  negaPulseEnvelope: { attack: 0.435, hold: 0.07, release: 0.835, layerDelay: 0.677, layerDecay: 0.3, maxLayers: 3 },

  /** A18: 结局解锁点 —— 继续=Ending 6 / 离开=Ending 5 证实（WB_Ending_Kari 参数）；
   *  其余结局 id 按原作 @ShowEnding 资产名实证对齐（CS_EVENT_ENDxx_00 脚本
   *  `@ShowEnding ASSET(T_ENDING_0x0)`，见各 END 台本）。 */
  a18_endingDraw: 'T_ENDING_000',
  a18_endingLose: 'T_ENDING_010',
  a18_endingWinNormal: 'T_ENDING_020',
  a18_endingWinHard: 'T_ENDING_100',
  /** END_030 极寒冰狱（COCYTUS）：集齐诅咒之魂Ⅰ~Ⅲ后「开门」分流（CS_EVENT_END02_00 IF HasEscapeSpecialSoul 实证） */
  endingCocytus: 'T_ENDING_030',
  /** END_070 心生地狱：EVE_200 回想灵魂没承受 / EVE_220 直坠（CS_EVENT_END08_00 实证） */
  endingHellWithin: 'T_ENDING_070',
  /** END_080 女神重临：EVE_230 后选「封闭地狱」（CS_EVENT_END09_00 实证） */
  endingGoddessRegained: 'T_ENDING_080',
  /** END_090 失乐园：EVE_230 后选「继续地狱」，唯一带 StaffRoll+EPILOGUE（CS_EVENT_END10_00 实证） */
  endingParadiseLost: 'T_ENDING_090',
  /** 诅咒之魂资产名（END03 分流判定 —— DA_Soul_Unique_Ice01~03 语义目录实测） */
  cursedSoulAssets: ['DA_Soul_Unique_Ice01', 'DA_Soul_Unique_Ice02', 'DA_Soul_Unique_Ice03'],
  /** 女神碎片钥匙资产（CS_EVENT_GoddessFragment_00 / HasKey(KEY_GODDESS_FRAGMENT) 实证） */
  goddessFragmentKey: 'DA_KeyItem_GoddessFragment',
  /** 白银/黄金钥匙资产（EVE_120 双钥判定 —— advanceKeyItems 数据链） */
  keyItemSilver: 'DA_KeyItem_Silver',
  keyItemGold: 'DA_KeyItem_Gold',
  /** 「冷静」（アイスピック/COOLDOWN）卡资产 —— END06 自灭计数对象（CS_EVENT_END06_00 实证） */
  cooldownTrickAsset: 'DA_SkillItemV2_0003',
  /** 呕吐之吻卡资产 —— 女神碎片吐出的胜利方式判定（CS_EVENT_GoddessFragment_00 实证） */
  pukeyKissTrickAsset: 'DA_SkillItemV2_0009',
  /** END06 自灭触发次数（CS 注释实证「1 試合で 3 回，2026-11-04 ユーザーと決定」；
   *  native reverse §23：min(16, DA_MainGameRule.SelfDestructUseCount=3) —— 数据驱动优先，此为兜底） */
  cooldownSelfDestructCount: 3,

  /** reverse §21 LP 消费场景（推断·中置信 —— native 消费点未证实，「LP>0 判定在调用方」实证）：
   *  爆杯免败 —— 玩家单方醉倒且残机 >0 时，扣 1 LP 免除败北、醉意压回上限半数继续战斗。 */
  lpRevivesOnBust: true,
  /** reverse §21 LP 消费场景（推断·低置信，默认关闭）：败北再战消耗 1 残机。
   *  默认 false —— L1 表值 LP=0（数据已证实），若再战强制耗残机则 L1 玩家一败即终局，
   *  与原作「失败后 continue 再战」的常规循环矛盾（reverse §21 注：消费点在调用方蓝图层，未证实）。
   *  摔死免死（END05 抽中时残机免死）已实现于 useDoorToBar —— 推断·低置信消费点。 */
  lpCostsRetry: false,
  /** reverse §21 LP 消费场景（推断·低置信）：END05 楼梯摔死抽中时，残机 >0 则扣 1 免死继续回吧台。 */
  lpSavesFromTripDeath: true,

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
  /** ⚠️ 证据矛盾如实记录（2026-12-12 评审指出）：CS_EVENT_END05_00 脚本注释写
   *  「確率はゲームルールの…（仮 1%）」，而 CS_Search_DoorToBar 注释写「未到達 50% / 到達後 5%」。
   *  两份都是一手脚本证据、数值差 5~50 倍。裁决：保留 DoorToBar 值（判定地点与脚本归属一致——
   *  END05 注释的「仮 1%」是台本草案阶段的暂定值，DoorToBar 是实际判定点的实现注释），
   *  矛盾不隐藏，后续有 GA/游戏规则数据证据时再收敛。 */
  tripDeathRateFirst: 0.5,
  tripDeathRateAfter: 0.05,
  /** 超醉阈值偏移：玩家醉意 ≥ 上限 + 此值 视为 overkill（与终杯宣告 +10 口径对齐，推断·低置信） */
  overkillThreshold: 10,
  /** END05 结局 id（占位——原作 END_040 DARLING DIED 系列，CS 注释写 END05 台本） */
  endingTripDeath: 'T_ENDING_040',
  /** 三联画集齐结局 END_060 PANDORA'S BOX（CS_Search_Painting_* 注释证实触发链） */
  endingPandora: 'T_ENDING_060',

  /** 探索随机灵魂点数（推断·低置信：无字节码证据，取 3 与灵魂酒吧 3 候选同量级） */
  searchRandomSoulCount: 3,

  // ---------- 「一杯つきあってよ」（CS_Search_BarDrink 实证链） ----------

  /** 陪酒后双方开局醉意（CS_Search_BarDrink 注释实证：
   *  「次の試合はプレイヤー・ファムの酔い度 1、提案ゲージ 1 から始まる（@UseBarDrink で予約し、
   *  CS_Battle_Start の @ApplyBattleStartBonus で入れる）」——数值 1 一手脚本证据·高置信）。 */
  barDrinkBonusAlcohol: 1,
  /** 陪酒后开局提案ゲージ（同上注释实证 =1）。引擎无提案量表本体（native 黑盒），
   *  记录于预约并在开局消费日志呈现（不驱动规则提案逻辑 —— 标注：量表消费语义未还原）。 */
  barDrinkBonusGauge: 1,
};

export type Assumptions = typeof ASSUMPTIONS;
