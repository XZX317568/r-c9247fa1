// 引擎 v2 类型定义。数据驱动自 generated/semanticsCatalog.json。
// spec docs/engine-v2-spec.md

export type RandomFn = () => number;

// ---------- 静态数据类型（语义目录正则化后） ----------

export type SkillEffect = {
  /** 例: 'BP_SkillEffect_SelectGlass_CheckGlassAlcohol_C' 简化为类名 */
  effectClass: string;
  /** camelCase 参数表（如 randomPercent / multiply / value） */
  params: Record<string, unknown>;
};

export type SkillRank = {
  rank: number;
  description: string;
  effects: SkillEffect[];
};

export type PlayerSkillDef = {
  asset: string;
  id: number;
  name: string;
  requiredAlcohol: number;
  /** spec §4 (A9): rank 阈值表 */
  rankRequiredAlcohol: number[];
  rankOffsetFromAlcoholMax: boolean;
  randomDrawRate: number;
  /** spec §2 (A4): 手牌衰减系数，null 不衰减 */
  handCountDrawDecay: number | null;
  forceMoveToSelectGlass: boolean;
  requiresUnopenedGlass: boolean;
  skillType: 'ActiveSkill' | 'BuffDebuff' | string;
  isSpecial: boolean;
  /** 被动卡（恶魔之肝/烂醉）：打不出的 BuffDebuff */
  passive: boolean;
  ranks: SkillRank[];
};

export type DrinkDef = {
  asset: string;
  id: number;
  name: string;
  alcohol: number;
  tp: number;
  drawOnlyByTransform: boolean;
  ignorePerGlassAlcoholEffects: boolean;
  isSpecial: boolean;
  alcoholFollowsBartender: boolean;
  additionalSpecialSkill: string | null;
  /** 喝酒后概率获得技能卡权重表 */
  additionalSkills: { skill: string; weight: number }[];
};

export type FamRuleDef = {
  asset: string;
  id: number;
  name: string;
  /** spec §5: Rule / Bottle / Card 三族（null 归入概率/其他） */
  category: 'Rule' | 'Bottle' | 'Card' | null;
  description: string;
  /** BCS/GA 能力类名列表（数据驱动修饰器分发依据） */
  abilityClasses: string[];
  /** spec §5 (A13): 倍率/强度系数 */
  eventMagnitude: number | null;
};

export type TransformRule = {
  sourceDrink: string;
  targetDrink: string;
  rate: number;
  requireTargetUnlocked: boolean;
};

export type DeckPattern = { strongCount: number; weakCount: number; weight: number };

export type LevelRound = {
  roundIndex: number;
  famAlcoholMax: number;
  rerollCostBaseOverride: number;
};

export type FamSkillEntry = { skill: string; weight: number; changeCost: number };
export type FamSkillCombo = { skillA: string | null; skillB: string | null; weight: number; randomPair: boolean };

export type LevelDef = {
  asset: string;
  rounds: LevelRound[];
  rerollCostBase: number | null;
  advanceKeyItems: string[];
  requireScriptApproval: boolean;
  requiredLevelWinCount: number | null;
  famSkillItems: FamSkillEntry[];
  famSkillComboBaseChance: number | null;
  famSkillCombos: FamSkillCombo[];
};

export type SoulDef = {
  asset: string;
  id: string;
  name: string;
  requiredCoin: number;
  drawWeight: number | null;
  appearOn: 'Win' | 'Lose' | null;
  guaranteedWhenAvailable: boolean;
  appearCondition: {
    requiredSoulIDs?: string[];
    minGameLevel?: number;
    allowedGameLevels?: number[];
    requiredLevelWinCount?: number;
    requiredUnlockedSpecialDrinkCount?: number;
  };
  acquireEffect: {
    grantKeyItems?: string[];
    rankUpSkillItems?: string[];
    rankUpTo?: number;
    unlockDrinks?: string[];
  };
  passiveEffect: {
    handLimitBonus?: number;
    alcoholMaxBonus?: number;
    freeChangeCountBonus?: number;
  };
  nextRoundEffect: {
    requiredAlcoholOffset?: number;
    drawSkillItemCount?: number;
    drawSkillItemCandidates?: { skill: string; weight: number }[];
    alcoholMaxBonus?: number;
    coinGainedMultiplier?: number;
    freeChangeCountBonus?: number;
    specialDrinkRateBoosts?: { drink: string; boost: number }[];
  };
};

// ---------- 运行时状态 ----------

export type Glass = {
  id: number;
  drinkAsset: string;
  /** 当前结算度数（恶魔的祝福、双倍规则等修改后的动态值） */
  alcohol: number;
  /** 原始度数 */
  baseAlcohol: number;
  revealed: boolean;
  consumed: boolean;
  /** 喝酒后概率获得的技能卡（上桌时按权重表预抽，null 无） */
  attachedSkill: string | null;
  /** 特殊附带技能（路西法苦艾酒等特殊酒） */
  specialSkill: string | null;
};

/** spec §5: 规则修饰系统 —— 当轮叠加的数据驱动修饰器 */
export type RoundModifiers = {
  /** 双倍/三倍：硬币与度数倍率 */
  magnitude: number;
  /** 恶魔谕令：梵喝酒降醉意 */
  famDrinkReducesAlcohol: boolean;
  /** 终杯宣告：需超醉（上限+10）才能打倒梵 */
  overkillOnlyFinish: boolean;
  /** 梵的祝福：不喝比梵更高度数的酒则上限-10 */
  playerMaxDownUnlessStronger: boolean;
  /** 诡计税：用卡耗硬币 */
  trickTax: boolean;
  /** 脑雾：用卡醉意需求+20 */
  brainFog: boolean;
  /** 限制：只能用这一种卡（null 不限制） */
  lockedTrickType: string | null;
  /** 障眼洗牌：手牌背面朝上随机排列 */
  blindShuffle: boolean;
  /** 禁止：被禁用的手牌 index 列表 */
  sealedHandIndexes: number[];
  /** 炼狱七宗罪：特殊酒概率 ×2 */
  specialDrinkRateMultiplier: number;
  /** Bottle 混入候选池的额外酒 */
  extraPoolDrinks: string[];
  /** 殊死一搏：候选池只留 ≥5 度 */
  suddenDeath: boolean;
  /** 末日决战：候选池只剩水/地狱生命之水 */
  armageddon: boolean;
  /** 本轮回生效的规则资产（展示/调试） */
  activeRules: string[];
};

export type HandCard = {
  asset: string;
  /** 被动卡剩余回合数（bAutoRemove / AutoRemoveRemainTurn=2，数据已证实） */
  remainingTurns: number | null;
  /** 障眼洗牌时为 true（背面朝上） */
  faceDown: boolean;
};

export type PendingTrickFlags = {
  /** 双杯双饮：玩家需选两杯 */
  doubleDrink: boolean;
  /** 双杯双饮减半概率（0-100，0 无） */
  doubleDrinkHalveChance: number;
  /** 错乱之钟：梵喝两杯 */
  madnessBell: boolean;
  /** 碎杯破局：跳过玩家选杯 */
  skipPlayerSelect: boolean;
  /** 呕吐之吻：本回合醉意增量转移给梵 */
  pukeyKiss: boolean;
  /** 呕吐之吻：下次抽牌后手牌替换为查验列表（空数组=清空） */
  pukeyKissReplacements: string[] | null;
  /** 碎杯破局/重置一饮：抽牌时额外查验卡及其触发概率 */
  pendingDrawBonuses: { asset: string; count: number; chance: number }[];
};

export type Phase =
  | 'playDrinkToBoard'   // spec §2.1 上酒（可重掷）
  | 'shuffleDrinks'      // spec §2.2 洗牌（演出，无决策）
  | 'selectTrickCard'    // spec §2.3 出卡
  | 'selectGlassPlayer'  // spec §2.4 玩家选杯
  | 'selectedGlassBoth'  // spec §2.6 锁定
  | 'cheer'              // spec §2.7 Cheer 结算（引擎内部立即结算，作为结果阶段标记）
  | 'drawCard'           // spec §2.8 抽卡阶段（含规则提案，等待进入下一轮）
  | 'ruleProposal'       // spec §2.9 女神规则提案
  | 'soulBar'            // spec §6 灵魂酒吧（胜利后）
  | 'continueOrLeave'    // spec §8 BustBartender 继续/离开选择
  | 'gameOver'
  | 'victory';

export type Winner = 'player' | 'goddess' | 'draw' | null;

/** 灵魂 NextRoundEffect 激活状态（仅限下一轮） */
export type NextRoundBuffs = {
  requiredAlcoholOffset: number;
  alcoholMaxBonus: number;
  freeChangeCountBonus: number;
  coinGainedMultiplier: number;
  drawSkillItemCandidates: { skill: string; weight: number; count: number }[];
  specialDrinkRateBoosts: { drink: string; boost: number }[];
};

export type EngineState = {
  phase: Phase;
  difficulty: 'normal' | 'hard';
  levelIndex: number;
  roundIndex: number; // 0-based 关卡内轮次
  turnCount: number;
  playerAlcohol: number;
  bartenderAlcohol: number;
  playerLimitBase: number;
  bartenderLimit: number;
  coins: number;
  glasses: Glass[];
  playerGlassIds: number[];   // 玩家本轮选定的杯（双杯双饮为 2 个，跳过为空）
  bartenderGlassIds: number[]; // 梵本轮选定的杯（错乱之钟为 2 个）
  unlockedDrinks: string[];
  hand: HandCard[];
  /** 卡等 rank 覆写（灵魂 RankUpTo），key=skill asset */
  skillRankUps: Record<string, number>;
  ownedSouls: string[];
  keyItems: string[];
  levelWinCount: number;
  /** spec §3 (A8): TP 轨道，仅记录 */
  tpTrack: number;
  modifiers: RoundModifiers;
  /** 待提案的规则（ruleProposal 阶段展示） */
  proposedRules: string[];
  /** 提案的 changeCost（拒绝代价数据已存在于关卡，供 UI） */
  proposedChangeCost: number;
  pendingTrick: PendingTrickFlags;
  nextRoundBuffs: NextRoundBuffs;
  soulOffers: string[];
  /** 强制梵先手标志（A6 掷硬币结果） */
  roundStarter: 'player' | 'bartender';
  winner: Winner;
  unlockedEndings: string[];
  messages: string[];
  log: string[];
};

export const emptyModifiers = (): RoundModifiers => ({
  magnitude: 1,
  famDrinkReducesAlcohol: false,
  overkillOnlyFinish: false,
  playerMaxDownUnlessStronger: false,
  trickTax: false,
  brainFog: false,
  lockedTrickType: null,
  blindShuffle: false,
  sealedHandIndexes: [],
  specialDrinkRateMultiplier: 1,
  extraPoolDrinks: [],
  suddenDeath: false,
  armageddon: false,
  activeRules: [],
});

export const emptyNextRoundBuffs = (): NextRoundBuffs => ({
  requiredAlcoholOffset: 0,
  alcoholMaxBonus: 0,
  freeChangeCountBonus: 0,
  coinGainedMultiplier: 1,
  drawSkillItemCandidates: [],
  specialDrinkRateBoosts: [],
});
