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

export type FamSkillEntry = {
  skill: string;
  weight: number;
  changeCost: number;
  /** reverse §13：HalfDouble → 梵醉意过半时权重 ×2（原生 typeProb case2） */
  weightScaling: 'None' | 'FamAlcoholHalfDouble';
};
export type FamSkillCombo = {
  skillA: string | null;
  skillB: string | null;
  weight: number;
  randomPair: boolean;
  /** reverse §15：combo 条目自带换规则费用（DA 140-350） */
  changeCost: number;
};

export type KeyItemsReturnedOnWin = { levelWinCount: number; keyItems: string[] };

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
  /** 进入该关时没收的钥匙（数据已证实：L3 没收 Silver+Gold） */
  keyItemsLostOnLevelStart: string[];
  /** 本关胜利场数达标后归还的钥匙（数据已证实：L3 胜 3 场归还） */
  keyItemsReturnedOnWin: KeyItemsReturnedOnWin[];
};

export type SoulDef = {
  asset: string;
  id: string;
  name: string;
  requiredCoin: number;
  drawWeight: number | null;
  appearOn: 'Win' | 'Lose' | null;
  guaranteedWhenAvailable: boolean;
  /** spec §6 探索模式：固定出现点候选（数据已证实，如 WallMirror/ToiletMirror）。
   *  空数组 = 随机点。白银/黄金钥匙魂固定 WallMirror（数据已证实）。 */
  fixedSpotCandidates: string[];
  /** 契约时播放的获取台本（数据已证实：白银/黄金钥匙魂为 CS_Search_GetKey_*，其余为默认 AcquireSoul） */
  acquireScript: string | null;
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

/** reverse §20（DT_PlayerLevelStatus 数据已证实）：玩家等级行。
 *  xpToThisLevel 为「本级累计需求增量」——native 逐行累加生成累计表（row[+8] 普通 / row[+0xc] 困难，
 *  困难列为负时回退普通列，reverse §20.2 实证）。 */
export type PlayerLevelRow = {
  level: number;
  xpToThisLevel: number;
  xpToThisLevelHard: number;
  alcoholMax: number;
  trickCount: number;
  handLimit: number;
  lp: number;
  soulCapacity: number;
  soulVariety: number;
};

/** reverse §20.4 GetLevelUpParamDiff：升级前后六参数差分（成长画面数据源） */
export type LevelUpParamDiff = {
  fromLevel: number;
  toLevel: number;
  alcoholMax: { from: number; to: number };
  handLimit: { from: number; to: number };
  trickCount: { from: number; to: number };
  lp: { from: number; to: number };
  soulCapacity: { from: number; to: number };
  soulVariety: { from: number; to: number };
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
  /** 特殊附带技能（路西法苦艾酒等特殊酒）。
   *  v2.1 注：普通 AdditionalSkills 抽卡已改为喝酒时被动抽取（spec §2.6），不再上桌预抽。 */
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

/** reverse §29（✅ 汇编直读）：int → int 变换器 —— Drink() 的效果链元素。
 *  统一结构：效果类不是各自为政，全部折叠成「把杯醉意 int 变换成新 int」的函数。
 *  Multiplier 不进链（蓝图层已 baked 进杯底数，reverse §29「Multiplier 消费真相」✅）；
 *  MultiplyCoin 只作用金币、与醉意链无关（同样不进链）。
 *  - offset：OffsetAlcoholResult ±Value（恶魔之肝 -1~-4 / 烂醉 +1~+4）
 *  - halveChance：ReduceAlcoholResultRandom —— randomPercent% 概率减免（🟡 减免取半
 *    「减半醉意上升」为推断实现，原作精确减免公式未直读）
 *  - fix：FixGlassAlchool 定值覆盖（alcohol = value，存档原值数组） */
export type AlcoholTransform =
  | { kind: 'offset'; value: number }
  | { kind: 'halveChance'; percent: number }
  | { kind: 'fix'; value: number };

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
  | 'playDrinkToBoard'   // spec §2.2 上酒（可重掷/接受）
  | 'selectTrickCard'    // spec §2.3 出卡（可连出多张，pass 进选杯）
  | 'selectGlass'        // spec §2.1 ping-pong 选杯（waitingOn 指示轮到谁）
  | 'discardMode'        // spec §2.6 手牌超限强制弃牌
  | 'ruleProposal'       // spec §2.7 女神规则提案（Accept/付费 Change 两键）
  | 'tpCardChoice'       // spec §2.8 TP 满 3 免费 3 选 1 技能卡
  | 'soulBar'            // spec §6 灵魂酒吧（胜利后；探索模式关闭时的降级路径）
  | 'exploring'          // spec §6.5 探索模式（战斗胜利/败北后的酒吧探索）
  | 'continueOrLeave'    // spec §2.10/§8 BustBartender 继续/离开选择
  | 'gameOver'
  | 'victory';

export type Winner = 'player' | 'goddess' | 'draw' | null;

// ---------- spec §6.5 探索模式（2D 适配） ----------

/** 场景页：吧台区 / 厕所走廊 / 梵房间（2D 适配，原作为 3D 第一人称自由行走） */
export type SearchScene = 'bar' | 'toilet' | 'famRoom';

/** 本次探索由胜利还是败北触发（CS_Search_StartFromWin/Lose 对应；
 *  败北探索出生在厕所侧、赢探索出生在吧台——CS 注释与 WarpPlayer Point=Lose 可证实） */
export type SearchOutcome = 'Win' | 'Lose';

/** 灵魂在探索场景中的落点（FixedSpotCandidates 固定点或随机氛围点） */
export type SoulSpot = {
  soulAsset: string;
  /** 交互点 id（原枚举 EBCS_SearchModeInteractPointID，如 WallMirror）或 2D 适配氛围点 id */
  spotId: string;
  scene: SearchScene;
  fixed: boolean;
};

/** 凳子选择的待决选项（CS_Serach_ConfirmFinishSearch → CS_Search_FamTalk_Normal 适配） */
export type StoolChoice = {
  /** 是否已入座（点开凳子后进入选择态） */
  seated: boolean;
  /** 「一杯つきあってよ」本次探索是否已用（探索 1 回に 1 度，数据可证实） */
  barDrinkUsed: boolean;
};

export type SearchState = {
  scene: SearchScene;
  outcome: SearchOutcome;
  /** 剩余探索次数（DA_MainGameRule MaxSearchAvailableCount=4 数据已证实） */
  actionsLeft: number;
  /** 灵魂落点（进入探索时生成；契约后移除） */
  soulSpots: SoulSpot[];
  /** 本次探索已查看的画（收集要素跨周目持久在 unlockedEndings 之外的存档层，见 paintingsSeen） */
  sessionViewedPoints: string[];
  /** 兔子彩蛋：本次探索已触发（每只兔子一周目一次——本次探索内防重） */
  rabbitFound: boolean;
  /** 本次探索已读梵的资料（CS_EVENT_END07_00 @SetFamRoomDocumentsRead ——
   *  原作注释「その探索の間だけ」即会话旗标。最终设计中该旗标不再门控 END_060
   *  （#864 移到吧台画确认），仅作阅读记录保留） */
  famRoomDocumentsRead: boolean;
  /** 一夜情翌晨态（CS_EVENT_090_00 实证：「翌朝: プレイヤーは部屋の中で目覚め、中を歩いて調べられる」
   *  —— 部屋の中を歩けるのはこの翌朝だけ）。true 时玩家在梵房间，
   *  导航锁定（只能经 FamRoomExit 内扉离开）；内扉「バーに戻る」触发晨谈链。 */
  morningAfterOneNight: boolean;
  /** 翌晨书き置き已自动播过（CS_Search_FamRoomMemo 实证：「読めるのは目覚めたときの 1 回だけ」） */
  famRoomMemoShown: boolean;
  stool: StoolChoice;
};

/** 探索模式跨探索段持久层（存档可续玩：ResumeSearchMode 语义） */
export type SearchMeta = {
  /** 三联画已看（FamRoomPainting/ToiletPainting/BarPainting —— 数据可证实顺序解锁链） */
  paintingsSeen: string[];
  /** 兔子已累计发现次数（收藏要素） */
  rabbitTotalFound: number;
  /** 超醉（overkill）败北次数 —— TripDeath 楼梯摔死抽选资格（END05，CS_Search_DoorToBar 注释可证实） */
  overkillDefeats: number;
  /** 残机（LP）——仅记录不消耗（DecreaseLP 属 meta 层未实现，spec 任务约束） */
  lifePoints: number;
  /** 已累计探索段数（统计，SEARCH_COUNT 对应） */
  searchSessions: number;
  /** LEVEL3+ 超醉胜利的累计次数（EVE_080 触发依据 —— CS_EVENT_080_00 实证
   *  「ピューキーキスでとどめ…オーバーキル勝利したとき（LEVEL3 以降）」；
   *  原作的「とどめのトリック」条件在 2026-12-07 后改为不问トリック，见 CS 注释，此处按注释现行口径） */
  overkillWins: number;
  /** 一夜情累计次数（CS_EVENT_090_00/100_00 实证：@RecordOneNight 计数，
   *  第 3 次入房 → END_010 LUSSURIA「ゲームルールの回数（3 回）」。
   *  跨探索段持久、不随新游戏重置（原作「ニューゲームでも解放は消えない」针对色欲之魂，
   *  次数本身的周目语义以 RecordOneNight 存档计数实现 —— 推断·中置信）。 */
  oneNightCount: number;
  /** 色欲之魂已解放（CS_EVENT_090_00 实证：@MarkTipAcquired ID=LustSoul，
   *  「解放すると、セーブデータを初期化するまで探索に色欲の魂が出る」—— DA_Soul_*_Lust01〜05
   *  出现条件「前提となる解放 ID」在解析数据中为空字段（未登记），按 CS 注释实现此门）。 */
  lustSoulLiberated: boolean;
};

export const emptySearchMeta = (): SearchMeta => ({
  paintingsSeen: [],
  rabbitTotalFound: 0,
  overkillDefeats: 0,
  lifePoints: 3,
  searchSessions: 0,
  overkillWins: 0,
  oneNightCount: 0,
  lustSoulLiberated: false,
});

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
  /** 进入关卡时被没收、待归还的钥匙（数据已证实：KeyItemsLostOnLevelStart/KeyItemsReturnedOnWin） */
  confiscatedKeys: string[];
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
  /** spec §2.1（A6 证伪）：开局骰子 1-6，≥4 玩家先手。全场战斗只掷一次。 */
  diceRoll: number;
  /** spec §2.1：骰子决定的正常循环先手（1stCheers 首杯例外，见 isFirstCheer） */
  roundStarter: 'player' | 'bartender';
  /** spec §2.1 1stCheers：本场战斗第一轮选杯玩家固定先选一杯（实现注：与骰子关系的裁决存疑，见 asm.firstCheerPlayerFirst） */
  isFirstCheer: boolean;
  /** spec §2.1 ping-pong：选杯阶段当前轮到谁（UI 驱动依据） */
  waitingOn: 'player' | 'bartender' | null;
  /** spec §2.5：有序牌堆（酒资产），喝掉的酒随机插回（AddDrinkToDeckRandom），补杯从堆顶抽取 */
  drinkDeck: string[];
  /** spec §2.2：本场已重掷次数（费用递增输入） */
  rerollCount: number;
  /** spec §2.7：本场换规则次数（费用递增输入，native GetFamRuleChangeCost 占位） */
  famRuleChangeCount: number;
  /** reverse §4：本场已用诡卡数 —— 诡计税递增输入（未用卡=0 税） */
  trickUseCount: number;
  /** reverse §10：玩家等级（DT_PlayerLevelStatus 表输入，跨场持久） */
  playerLevel: number;
  /** reverse §20.1：累计经验 = 饮酒总量 1:1 饱和累加（AddBattleXP 实证，跨场持久） */
  totalXP: number;
  /** reverse §20.1 +0x258：本场累计饮酒量（RunAlcoholConsumed，每场清零）。
   *  战斗结束 XP 结算的输入（推断·中置信 —— native +0x258 归属两解读冲突，见 reverse §26；
   *  本引擎按「本场饮酒 = 本场 XP」实现，与 CS_Battle_Win 传「この試合で飲んだ分」注释一致）。 */
  battleAlcoholConsumed: number;
  /** reverse §21：残机（LP）当前值（跨场持久；上限由等级表写入，DecreaseLP 减 1 / ResetLP 回满 —— 均实证） */
  lp: number;
  /** reverse §23：每张诡卡的本场使用计数（key=skill asset）。自毁阈值 per-trick 3 次的输入（trick[+0xac] 实证）。 */
  trickUseCounts: Record<string, number>;
  /** reverse §23/§20.4：自毁待发 —— 醉意上限被压 ≤ 0（IsTrickOveruseSelfDestructPending 实证语义）。
   *  🟡 压上限中间链路未完全展开（reverse §23 标注），保守实现：超用计数触发时直接置 pending
   *  并在压上限处体现（playerLimitBase 压到 0），终局判定读 pending。 */
  selfDestructPending: boolean;
  /** reverse §20.4：升级参数差分（胜利后成长画面数据源）。胜利结算时写入，UI 展示后由 openBattle 清除。 */
  growthReport: LevelUpParamDiff | null;
  /** 胜利后成长画面待决（成长画面必弹实证：CS 注释「勝利後は必ず成長画面」）。
   *  UI 在该标记为 true 时先展示成长画面，dismissGrowthReport() 后才进 continueOrLeave。 */
  growthReportPending: boolean;
  /** spec §2.8：TP 满 3 时的 3 张候选技能卡（tpCardChoice 阶段展示） */
  tpCardOptions: string[];
  /** discardMode 弃牌完成后返回的阶段（ruleProposal / continueOrLeave） */
  discardReturnPhase: Phase | null;
  /** spec §2.9：玩家失败重战时梵保留 trunc(×0.1) 醉意 —— 记录上一场是否失败 */
  lastBattleLost: boolean;
  winner: Winner;
  unlockedEndings: string[];
  messages: string[];
  log: string[];
  /** spec §6.5 探索模式状态（null = 不在探索中；存档可续玩 ResumeSearchMode） */
  search: SearchState | null;
  /** spec §6.5 探索模式跨段持久层 */
  searchMeta: SearchMeta;
  /** spec §2.9 + END05：上一场败北是否为超醉（玩家醉意 ≥ 上限+10，楼梯摔死抽选资格） */
  lastDefeatWasOverkill: boolean;
  /** A11/END06：本场「冷静」（アイスピック，DA_SkillItemV2_0003）累计使用次数
   *  —— CS_EVENT_END06_00 实证「1 試合で 3 回」自灭。每场战斗重置（openBattle）。 */
  cooldownUseCount: number;
  /** 本场胜利是否为呕吐之吻转移爆杯（女神碎片吐出资格 —— CS_EVENT_GoddessFragment_00
   *  实证「ピューキーキスを使ったラウンドで勝つ」）。仅胜利瞬间为 true，进入新战斗清零。 */
  fragmentJustSpat: boolean;
  /** LEVEL4 最终胜利后的命运选择待决（CS_EVENT_230_00 实证：
   *  EVE_240 后选「封闭地狱→END_080 / 继续地狱→END_090」）。UI 层出两键，见 fateChoice()。 */
  fateChoicePending: boolean;
  /** EVE_200 回想结束后的耐魂判定待决（CS_EVENT_200/220 实证：
   *  灵魂没承受→END_070；承受→EVE_220 可选择直坠 END_070 或升 LEVEL4）。
   *  本移植简化：碎片持有=承受（HasEscapeSpecialSoul 同族语义，推断·中置信 ——
   *  SoulEnduresRecall 的判定细节在 native 未见数据）。UI 先播 EVE_200 再调 hellRecallChoice()。 */
  hellRecallPending: boolean;
  /** EVE_120 地狱之门选择支待决（CS_EVENT_120_00 实证：LEVEL3 最终胜利后持双钥坐凳时
   *  出现「続きがしたい / 扉を開けたい / 地獄を閉じたい / 探索を続ける」）。stoolStartBattle 前拦截。 */
  hellgateChoicePending: boolean;
  /** reverse §28（✅ 触发门+演出全破解）：NegaPulse 负脉冲演出状态。
 *  —— 纯视觉系统，无任何玩法数值产出（reverse §28 裁决：TP 加倍机制不存在，
 *  全子系统只写材质参数与层计数，alcoholSum 仅用于触发门槛与幅度）。
 *  触发门（0x4df8d60 ✅ 直读）：enabled && alcoholSum >= minAlcohol（DA MinAlcohol=5，
 *  与 Drink() 烈酒标志 5 互证）；双倍规则 tag 命中时蓝图传 alcoholSum=0 → 演出静默
 *  （suppressed 计数 +1，不播放）。
 *  fireCount/lastMagnitude 供 UI 层播脉冲演出（材质后期效果的 2D 适配近似：
 *  屏幕暗脉冲泛红涟漪，包络 attack/hold/release 见 assumptions.negaPulseEnvelope）。 */
  negaPulse: {
    enabled: boolean;
    minAlcohol: number;
    fireCount: number;
    lastMagnitude: number;
    suppressedCount: number;
  };
  /** 「一杯つきあってよ」预约（CS_Search_BarDrink 注释实证：@UseBarDrink で予約し、
   *  CS_Battle_Start の @ApplyBattleStartBonus で入れる —— 次の試合は双方醉意 1、提案ゲージ 1 開始）。
   *  探索中使用后写入，开新战斗时消费清零。null = 无预约。 */
  barDrinkReserved: { playerAlcohol: number; bartenderAlcohol: number; ruleProposalGauge: number } | null;
  /** 梵闭门不出（CS_EVENT_080_00 实证：LEVEL3+ 超醉胜利 → @SetFamInRoom true；
   *  期间吧台凳不可坐、房门交互点出现（CS_Search_FamRoomDoor 实证：
   *  「扉が開くのはファムが部屋にこもっている間だけ」）。
   *  消除途径（CS 实证）：房门「出来た」/ 入房一夜情翌晨谈（CS_EVENT_090_01 @SetFamInRoom false）。 */
  famInRoom: boolean;
  /** 一夜情翌晨谈待播（CS_Search_FamRoomExit 实证：IF FamRoomMorningTalk →
   *  @RunScript CS_EVENT_090_01；@ClearFamRoomMorningTalk 在台本末尾）。
   *  内扉「バーに戻る」时置位，EVE_090_MORNING 播完后由 UI 调 acknowledgeMorningTalk 清除。 */
  morningTalkPending: boolean;
  /** 入房当夜标记（事件触发器输入：EVE_090_NIGHT/EVE_090_LUST 演出排队）。
   *  一夜情流程入场即真、开新战斗/重开清零 —— 与 fragmentJustSpat 同族的 transient 演出标志。 */
  oneNightJustNow: boolean;
  /** 入房当夜是否首次解放色欲之魂（EVE_090_035 + SYS_MEMO_150 演出的触发输入） */
  lustSoulJustLiberated: boolean;
  /** END_010 LUSSURIA 达成瞬间标记（CS_EVENT_100_00 实证：第 3 次入房、鎖でつながれた結末）。
   *  结局 id 为 T_ENDING_010 —— 与移植原型 a18_endingLose 占位冲突如实标注
   *  （原作 END_010 = LUSSURIA，普通败北结局在原作为 END01 残机尽台本系，
   *  移植 a18 占位编号无原作对应；此处按原作资产名 @ShowEnding ASSET(T_ENDING_010) 对齐，EVE_100 演出优先）。 */
  lussuriaJustReached: boolean;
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
