// 引擎 v2 核心：纯函数、注入式随机。逐条对应 docs/engine-v2-spec.md。
// spec §2 回合循环 / §3 牌桌 / §4 酒诡卡 / §5 女神规则 / §6 灵魂 / §7 经济 / §8 胜负

import { ASSUMPTIONS, type Assumptions } from './assumptions';
import {
  checkSkillAsset,
  drinkByAsset,
  drinkDeckPatterns,
  drinks,
  DRINK_ASTAQUILA,
  DRINK_HELL_SPIRITUS,
  DRINK_WATER,
  famRuleByAsset,
  hardFamAlcoholMultiplier,
  initialAlcoholMax,
  initialUnlockedDrinks,
  levels,
  maxPlayerLevel,
  playerLevelByLevel,
  playerLevels,
  playerSkillByAsset,
  playerSkills,
  selfDestructTrickAsset,
  selfDestructUseCount,
  soulByAsset,
  souls,
  transformRules,
} from './data';
import type {
  AlcoholTransform,
  DrinkDef,
  EngineState,
  Glass,
  HandCard,
  LevelUpParamDiff,
  NextRoundBuffs,
  PlayerLevelRow,
  RandomFn,
  RoundModifiers,
} from './types';
import { emptyModifiers, emptyNextRoundBuffs, emptySearchMeta } from './types';
import { enterSearch } from './search';

// ---------- 随机辅助（与 game.ts 同风格） ----------

export function clampRoll(random: RandomFn): number {
  const r = random();
  return Number.isFinite(r) ? Math.min(Math.max(r, 0), 1 - Number.EPSILON) : 0;
}

export function pickWeighted<T extends { weight: number }>(items: T[], random: RandomFn): T {
  const total = items.reduce((sum, item) => sum + Math.max(0, item.weight), 0);
  if (total <= 0) return items[0];
  let roll = clampRoll(random) * total;
  for (const item of items) {
    roll -= Math.max(0, item.weight);
    if (roll < 0) return item;
  }
  return items[items.length - 1];
}

export function pickRandom<T>(items: T[], random: RandomFn): T {
  return items[Math.floor(clampRoll(random) * items.length)];
}

function shuffleInPlace<T>(arr: T[], random: RandomFn): T[] {
  for (let i = arr.length - 1; i > 0; i -= 1) {
    const j = Math.floor(clampRoll(random) * (i + 1));
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  return arr;
}

// ---------- 通用查询 ----------

/** spec §1: 困难模式女神上限 ×1.5（数据已证实） */
export function computeBartenderLimit(levelIndex: number, roundIndex: number, difficulty: 'normal' | 'hard'): number {
  const level = levels[levelIndex] ?? levels[0];
  const round = level.rounds[Math.min(roundIndex, level.rounds.length - 1)] ?? level.rounds[0];
  const base = round?.famAlcoholMax ?? 6;
  return difficulty === 'hard' ? Math.round(base * hardFamAlcoholMultiplier) : base;
}

/** spec §4 (A9): rank 由醉意阈值判定。呕吐之舌为 OffsetFromAlcoholMax（数据已证实） */
export function skillRank(
  skillAsset: string,
  playerAlcohol: number,
  playerLimit: number,
  rankUps: Record<string, number> = {},
): number {
  const skill = playerSkillByAsset.get(skillAsset);
  if (!skill || skill.rankRequiredAlcohol.length === 0) return 0;
  const thresholds = skill.rankOffsetFromAlcoholMax
    ? skill.rankRequiredAlcohol.map((t) => playerLimit + t)
    : skill.rankRequiredAlcohol;
  let rank = 0;
  for (let i = 0; i < thresholds.length; i += 1) {
    if (playerAlcohol >= thresholds[i]) rank = i;
  }
  // 灵魂 RankUpTo：把 rank 下限抬升（spec §6 AcquireEffect）
  const up = rankUps[skillAsset];
  if (typeof up === 'number') rank = Math.max(rank, Math.min(up, thresholds.length - 1));
  return Math.min(rank, (playerSkillByAsset.get(skillAsset)?.ranks.length ?? 1) - 1);
}

/** 玩家醉意上限 = 基础 + 灵魂常驻（A14 加法叠加）+ 灵魂下一轮加成 */
export function playerLimit(state: EngineState): number {
  // spec §6 (A14): PassiveEffect AlcoholMaxBonus 加法叠加
  let bonus = 0;
  for (const s of state.ownedSouls) {
    bonus += soulByAsset.get(s)?.passiveEffect.alcoholMaxBonus ?? 0;
  }
  bonus += state.nextRoundBuffs.alcoholMaxBonus;
  return state.playerLimitBase + bonus;
}

/** reverse §25 GetHandLimit / §10（A10 裁决）：手牌上限 = DT_PlayerLevelStatus 等级表
 *  （数据已证实：L1=2 / L2-5=3 / L6-10=4 / L11-15=5 / L16-19=6 / L20=7）
 *  + 灵魂 HandLimitBonus 加法叠加（+0x234 + +0x250 反汇编直读）。 */
export function handLimitForLevel(level: number): number {
  const row = levelRow(level);
  // 表缺失兜底沿用旧曲线（native 表缺失默认 20 级但行数据无源 —— 实现补充假设）
  if (!row) {
    if (level <= 1) return 2;
    if (level <= 5) return 3;
    if (level <= 10) return 4;
    if (level <= 15) return 5;
    if (level <= 19) return 6;
    return 7;
  }
  return row.handLimit;
}

// ---------- reverse §20/§21/§25：玩家成长系统 ----------

/** reverse §20.3 GetMaxPlayerLevel：表行数驱动，表缺失默认 20（实证），clamp [1, max] */
export function levelRow(level: number): PlayerLevelRow | undefined {
  return playerLevelByLevel.get(Math.max(1, Math.min(maxPlayerLevel, level)));
}

/** reverse §20.2 xpCost 选择（实证直读）：困难/挑战用 row[+0xc] 列，负数回退 row[+8] 普通列 */
export function xpCostOfLevel(level: number, hard: boolean): number {
  const row = levelRow(level);
  if (!row) return 0;
  if (hard && row.xpToThisLevelHard >= 0) return row.xpToThisLevelHard;
  return row.xpToThisLevel;
}

/** reverse §20.3 GetXPToNextLevel（实证）：累计 Σ xpCost(1..playerLevel) + xpCost(playerLevel+1) − totalXP */
export function xpToNextLevel(playerLevel: number, totalXP: number, hard: boolean): number {
  if (playerLevel >= maxPlayerLevel) return 0;
  let sum = 0;
  for (let lv = 1; lv <= playerLevel; lv += 1) sum += xpCostOfLevel(lv, hard);
  const nextCost = xpCostOfLevel(playerLevel + 1, hard);
  return Math.max(0, sum + nextCost - totalXP);
}

/** reverse §20.4 GetLevelUpParamDiff（实证）：两行逐字段差分 —— 成长画面数据源 */
export function levelUpParamDiff(fromLv: number, toLv: number): LevelUpParamDiff | null {
  const from = levelRow(fromLv);
  const to = levelRow(toLv);
  if (!from || !to || toLv <= fromLv) return null;
  return {
    fromLevel: fromLv,
    toLevel: toLv,
    alcoholMax: { from: from.alcoholMax, to: to.alcoholMax },
    handLimit: { from: from.handLimit, to: to.handLimit },
    trickCount: { from: from.trickCount, to: to.trickCount },
    lp: { from: from.lp, to: to.lp },
    soulCapacity: { from: from.soulCapacity, to: to.soulCapacity },
    soulVariety: { from: from.soulVariety, to: to.soulVariety },
  };
}

/** reverse §21：LP 上限 = 等级表 LP 列（[+0x248] 由等级表写入，实证） */
export function lpMaxForLevel(level: number): number {
  return levelRow(level)?.lp ?? 0;
}

/** reverse §25 GetSoulCapacity（thunk 内联 [+0x264] 直读 ✅） */
export function soulCapacityForLevel(level: number): number {
  return levelRow(level)?.soulCapacity ?? 3;
}

/** reverse §25 GetSoulVariety（thunk 内联 [+0x268] 直读 ✅）。
 *  消费点推断·低置信：灵魂候选池按种类数截断（见 drawSoulOffers）。 */
export function soulVarietyForLevel(level: number): number {
  return levelRow(level)?.soulVariety ?? 7;
}

/** reverse §25 GetInitialActiveTrickCount（thunk 内联 clamp([+0x278]+[+0x27c], 0, 5) ✅）。
 *  消费点推断·低置信：开局手牌（asm.initialHand 固定 2 张）之外追加抽取的随机卡数，
 *  clamp 上限 5 —— 等级表 TrickCount 0→2 驱动。 */
export function initialTrickCount(level: number): number {
  const row = levelRow(level);
  if (!row) return 0;
  return Math.max(0, Math.min(5, row.trickCount));
}

/**
 * reverse §20.1/§20.3：AddBattleXP（实证主体）——
 *  XP = 本场饮酒量 1:1 无系数饱和累加（CS_Battle_Win 传「この試合で飲んだ分」实证）。
 *  推断·中置信：胜负都加 XP —— native AddBattleXP 与胜负无关是纯累加（reverse §20.1），
 *  败北侧走 ApplyGameOverGrowth（入口已确认内部未展开 ❌，reverse §25），
 *  CS 注释「敗北不弹成长画面」仅指画面不弹；本实现：败北也结算 XP+升级写值，但不弹成长画面。
 *  升级处理：跨级连升（while 循环），等级写入六参数（diff 增量应用，
 *  reverse §22 三层模型实证：表值进基础 [+0x23c]，灵魂/修正走加算项 [+0x240]）。
 *  返回 { state, leveledFrom, leveledTo }。
 */
export function settleBattleXP(
  state: EngineState,
  showGrowthScreen: boolean,
): { state: EngineState; diff: LevelUpParamDiff | null } {
  const amount = Math.max(0, state.battleAlcoholConsumed);
  if (amount <= 0) {
    // 无饮酒仍可调用（防御）；无任何变化
    return { state, diff: null };
  }
  // reverse §20.1：clamp(+amount, 0, int32max) 饱和累加
  const totalXP = Math.max(0, Math.min(2147483647, state.totalXP + amount));
  const hard = state.difficulty === 'hard';
  let level = state.playerLevel;
  // 跨级连升：while totalXP 满足下一级累计需求
  while (level < maxPlayerLevel && xpToNextLevel(level, totalXP, hard) <= 0) {
    level += 1;
  }
  const diff = level > state.playerLevel ? levelUpParamDiff(state.playerLevel, level) : null;
  if (!diff) {
    return { state: { ...state, totalXP }, diff: null };
  }
  // reverse §20.4/§22：等级参数写值 —— 基础上限走增量（AddAlcoholMax 加法项相对基础合成，
  // 表 L1=15 与 InitialAlcoholMax=14 不冲突：不同字段，14 经 SetAlcoholMax 写修正项 = 15+(−1)，reverse §22 裁决）。
  // playerLimitBase 按表 alcoholMax 增量累加（保留冷静/梵的祝福等既有修正）。
  const fromRow = levelRow(state.playerLevel)!;
  const toRow = levelRow(level)!;
  const lpGain = toRow.lp - fromRow.lp; // reverse §21：上限写表值；升级时当前值按增量补（推断·中置信 —— 写值路径未展开）
  const leveled: EngineState = {
    ...state,
    totalXP,
    playerLevel: level,
    playerLimitBase: state.playerLimitBase + (toRow.alcoholMax - fromRow.alcoholMax),
    lp: Math.max(0, Math.min(toRow.lp, state.lp + lpGain)),
    log: [
      ...state.log,
      `战斗经验 +${amount}（累计 ${totalXP}）→ 等级 ${state.playerLevel} → ${level}！`,
    ],
  };
  // 胜利必弹成长画面（CS 注释实证）；败北不弹（CS 注释 + ApplyGameOverGrowth ❌ 未展开，按注释口径）
  const report = showGrowthScreen ? diff : null;
  return {
    state: {
      ...leveled,
      growthReport: report,
      growthReportPending: report !== null,
    },
    diff: report,
  };
}

/** 成长画面关闭（UI 在胜利后展示 growthReport，确认后调用） */
export function dismissGrowthReport(state: EngineState): EngineState {
  if (!state.growthReportPending) return state;
  return { ...state, growthReportPending: false, growthReport: null };
}

/** reverse §21 DecreaseLP（impl 0x4e06390 实证）：SetLP([+0x244] − 1)，无脑减 1 —— LP>0 判定在调用方 */
export function decreaseLP(state: EngineState): EngineState {
  return { ...state, lp: Math.max(0, state.lp - 1) };
}

/** reverse §21 ResetLP（impl 0x4e0d560 实证主体）：SetLP([+0x248]) 回满。
 *  🟡 ResetLP 前半段条件分支（酒神模式？）未展开，按主路径实现。 */
export function resetLP(state: EngineState): EngineState {
  return { ...state, lp: Math.max(0, lpMaxForLevel(state.playerLevel)) };
}
export function handLimit(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  let bonus = 0;
  for (const s of state.ownedSouls) {
    bonus += soulByAsset.get(s)?.passiveEffect.handLimitBonus ?? 0;
  }
  return handLimitForLevel(state.playerLevel) + bonus;
}

/** reverse §3：native finite_or_1 —— 费用乘区 float 若为非有限数或 <0 则按 1.0 计 */
export function finiteOrOne(v: number): number {
  return Number.isFinite(v) && v >= 0 ? v : 1;
}

/** 免费更换（重掷）次数：灵魂常驻 + 下一轮加成 */
export function freeChangeCount(state: EngineState): number {
  let bonus = state.nextRoundBuffs.freeChangeCountBonus;
  for (const s of state.ownedSouls) {
    bonus += soulByAsset.get(s)?.passiveEffect.freeChangeCountBonus ?? 0;
  }
  return bonus;
}

// ---------- spec §5: 规则修饰系统 ----------

/**
 * 把一组女神规则资产编译为当轮修饰器（数据驱动：按 abilityClass 分发）。
 * Rule/Bottle/Card 三族统一叠加进 RoundModifiers。
 */
export function compileModifiers(rules: string[], magnitudeScale = 1): RoundModifiers {
  const mods = emptyModifiers();
  for (const asset of rules) {
    const rule = famRuleByAsset.get(asset);
    if (!rule) continue;
    mods.activeRules.push(asset);
    // spec §5 (A13): EventMagnitude 为倍率系数
    const magnitude = (rule.eventMagnitude ?? 2) * magnitudeScale;
    for (const ability of rule.abilityClasses) {
      if (ability.includes('MultiplyGlassAlcohol')) {
        // spec §5 双倍/三倍：硬币、度数、梵诡进度 ×2/×3
        mods.magnitude = Math.max(mods.magnitude, magnitude);
      } else if (ability.includes('FamDrinkReducesAlcohol')) {
        // spec §5 恶魔谕令
        mods.famDrinkReducesAlcohol = true;
      } else if (ability.includes('OverkillOnlyFinish')) {
        // spec §5 终杯宣告
        mods.overkillOnlyFinish = true;
      } else if (ability.includes('PlayerMaxDownUnlessStronger')) {
        // spec §5 梵的祝福
        mods.playerMaxDownUnlessStronger = true;
      } else if (ability.includes('TrickTax')) {
        // spec §5 诡计税
        mods.trickTax = true;
      } else if (ability.includes('BrainFog')) {
        // spec §5 脑雾
        mods.brainFog = true;
      } else if (ability.includes('LockRandomTrickType')) {
        // spec §5 限制（具体卡种在轮初随机锁定）
        mods.lockedTrickType = mods.lockedTrickType ?? '__pending__';
      } else if (ability.includes('BlindShuffleTricks')) {
        // spec §5 障眼洗牌
        mods.blindShuffle = true;
      } else if (ability.includes('SealRandomTricks')) {
        // spec §5 禁止（随机手牌在轮初禁用）
        mods.sealedHandIndexes = mods.sealedHandIndexes.length > 0 ? mods.sealedHandIndexes : [-1];
      } else if (ability.includes('InfernoSeven')) {
        // spec §5 炼狱七宗罪：特殊酒概率 ×2
        mods.specialDrinkRateMultiplier = Math.max(mods.specialDrinkRateMultiplier, magnitude);
      } else if (ability.includes('Chaser')) {
        // spec §5 酒后水：混入水
        if (!mods.extraPoolDrinks.includes(DRINK_WATER)) mods.extraPoolDrinks.push(DRINK_WATER);
      } else if (ability.includes('HellSpiritus')) {
        // spec §5 地狱生命之水：混入地狱生命之水
        if (!mods.extraPoolDrinks.includes(DRINK_HELL_SPIRITUS)) mods.extraPoolDrinks.push(DRINK_HELL_SPIRITUS);
      } else if (ability.includes('Astakila')) {
        // spec §5 阿斯塔龙舌兰：梵醉意减半 + 混入（减半在提案接受时结算）
        if (!mods.extraPoolDrinks.includes(DRINK_ASTAQUILA)) mods.extraPoolDrinks.push(DRINK_ASTAQUILA);
      } else if (ability.includes('SuddenDeath')) {
        // spec §5 殊死一搏
        mods.suddenDeath = true;
      } else if (ability.includes('Armageddon')) {
        // spec §5 末日决战
        mods.armageddon = true;
      }
      // ChangeAllTricksRandom（混沌诡计）与 Hangover（宿醉）在轮初即时处理手牌，见 startRound
    }
  }
  return mods;
}

// ---------- spec §3/§2.5: 3 杯制桌面 + 有序回收牌堆 ----------

/** 候选池（spec §3：已解锁酒 + 规则混入；末日决战/殊死一搏改写） */
export function candidatePool(unlockedDrinks: string[], mods: RoundModifiers): DrinkDef[] {
  if (mods.armageddon) {
    // spec §5 末日决战：只剩水/地狱生命之水（即便未解锁也强制入池）
    return drinks.filter((d) => d.asset === DRINK_WATER || d.asset === DRINK_HELL_SPIRITUS);
  }
  let pool = unlockedDrinks
    .map((a) => drinkByAsset.get(a))
    .filter((d): d is DrinkDef => d !== undefined && !d.drawOnlyByTransform);
  for (const extra of mods.extraPoolDrinks) {
    const d = drinkByAsset.get(extra);
    if (d && !pool.some((p) => p.asset === extra)) pool.push(d);
  }
  if (mods.suddenDeath) {
    // spec §5 殊死一搏：只留 ≥5 度
    pool = pool.filter((d) => d.alcohol >= 5);
  }
  return pool;
}

/** spec §3 转换规则：源酒上桌/饮用时按概率变身，requireTargetUnlocked 需目标已解锁 */
export function applyTransformRules(drink: DrinkDef, unlockedDrinks: string[], random: RandomFn): DrinkDef {
  for (const rule of transformRules) {
    if (rule.sourceDrink !== drink.asset) continue;
    if (rule.requireTargetUnlocked && !unlockedDrinks.includes(rule.targetDrink)) continue;
    if (clampRoll(random) * 100 < rule.rate) {
      return drinkByAsset.get(rule.targetDrink) ?? drink;
    }
  }
  return drink;
}

function makeGlass(drink: DrinkDef, id: number): Glass {
  // spec §2.6（字节码裁决）：普通 AdditionalSkills 抽卡改为喝酒时被动抽取，上桌不再预抽。
  return {
    id,
    drinkAsset: drink.asset,
    alcohol: drink.alcohol,
    baseAlcohol: drink.alcohol,
    revealed: false,
    consumed: false,
    specialSkill: drink.additionalSpecialSkill,
  };
}

/** 按 DrinkDeckPatterns（3 杯一批强弱配比，数据已证实）抽一杯候选酒 */
function drawBatchDrink(
  pool: DrinkDef[],
  pattern: { strongCount: number; weakCount: number },
  slotInBatch: number,
  random: RandomFn,
  asm: Assumptions,
): DrinkDef {
  const weakPool = pool.filter((d) => d.alcohol <= asm.weakAlcoholThreshold);
  const strongPool = pool.filter((d) => d.alcohol > asm.weakAlcoholThreshold);
  const wantStrong = slotInBatch < pattern.strongCount;
  const list = wantStrong ? strongPool : weakPool;
  const fallback = pool[0] ?? drinks[0];
  return list.length > 0 ? pickRandom(list, random) : pickRandom(pool.length ? pool : [fallback], random);
}

/**
 * spec §2.5（字节码裁决）：构建有序牌堆。
 * ShuffleDrinkDeck(5) + TakeDrinkFromDeck 语义：牌堆为有序候选，补杯从堆顶取。
 * DrinkDeckPatterns 是 3 杯一批的强弱配比（A7 方向证实）；牌堆规模为实现补充假设（asm.deckBatchCount）。
 */
export function buildDeck(
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): string[] {
  const pool = candidatePool(unlockedDrinks, mods);
  const deck: string[] = [];
  for (let batch = 0; batch < asm.deckBatchCount; batch += 1) {
    const pattern = pickWeighted(drinkDeckPatterns, random);
    for (let slot = 0; slot < 3; slot += 1) {
      deck.push(drawBatchDrink(pool, pattern, slot, random, asm).asset);
    }
  }
  // spec §2.5 ShuffleDrinkDeck(5)：洗牌
  return shuffleInPlace(deck, random);
}

/** spec §2.5 AddDrinkToDeckRandom：喝掉/换下的酒随机插回牌堆（不是丢弃） */
export function addDrinkToDeckRandom(deck: string[], drinkAsset: string, random: RandomFn): string[] {
  const pos = Math.floor(clampRoll(random) * (deck.length + 1));
  const next = [...deck];
  next.splice(pos, 0, drinkAsset);
  return next;
}

/**
 * 从牌堆顶取一杯；空了则重新构建（实现补充假设：牌堆循环使用，原作 native 行为未知）。
 * 返回 [drinkAsset, newDeck]。
 */
export function takeDrinkFromDeck(
  deck: string[],
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): [string, string[]] {
  if (deck.length === 0) {
    const rebuilt = buildDeck(unlockedDrinks, mods, random, asm);
    return [rebuilt[0], rebuilt.slice(1)];
  }
  return [deck[0], deck.slice(1)];
}

/** 上桌：转换规则在 serve 时应用（spec §3 上桌/饮用时变身） */
function serveGlass(drinkAsset: string, id: number, unlockedDrinks: string[], random: RandomFn): Glass {
  const base = drinkByAsset.get(drinkAsset) ?? drinks[0];
  const transformed = applyTransformRules(base, unlockedDrinks, random);
  return makeGlass(transformed, id);
}

/**
 * spec §2.2/§2.5（字节码裁决，A7 部分证实）：桌面 3 杯制。
 * 开局固定 Drink Options[0..2] 三杯上桌——推翻旧版 6 杯发满；模板「3强3弱」等 6 杯构成无消费点，不再使用。
 */
export function dealTable(
  deck: string[],
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): { glasses: Glass[]; deck: string[] } {
  let rest = deck;
  const glasses: Glass[] = [];
  for (let i = 0; i < 3; i += 1) {
    const [asset, nextDeck] = takeDrinkFromDeck(rest, unlockedDrinks, mods, random, asm);
    rest = nextDeck;
    glasses.push(serveGlass(asset, i, unlockedDrinks, random));
  }
  return { glasses, deck: rest };
}

/**
 * spec §2.5（字节码裁决）：每轮结算后补满 3 杯一批——空位从牌堆顶补。
 */
export function refillGlasses(
  glasses: Glass[],
  deck: string[],
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): { glasses: Glass[]; deck: string[] } {
  const result = glasses.map((g) => ({ ...g }));
  let rest = deck;
  for (let slot = 0; slot < result.length; slot += 1) {
    if (!result[slot].consumed) continue;
    const [asset, nextDeck] = takeDrinkFromDeck(rest, unlockedDrinks, mods, random, asm);
    rest = nextDeck;
    result[slot] = serveGlass(asset, slot, unlockedDrinks, random);
  }
  return { glasses: result, deck: rest };
}

// spec §3: 阿斯塔龙舌兰度数 = 梵当前醉意（bAlcoholFollowsBartender 数据已证实）
function followsBartenderAlcohol(glass: Glass, bartenderAlcohol: number): number {
  const def = drinkByAsset.get(glass.drinkAsset);
  if (def?.alcoholFollowsBartender) return bartenderAlcohol;
  return glass.alcohol;
}

// ---------- spec §2: 战斗初始化与回合循环 ----------

/** spec §2.1（A6 证伪）：掷骰子 1-6，≥4 玩家先手。仅战斗开始掷一次，整场不变。
 *  注：GA_SkillEffect_FixCoinFlipResult 技能资产在语义目录中不存在（全目录 grep 无命中），不实现强制 6。 */
export function rollDice(random: RandomFn): number {
  return 1 + Math.floor(clampRoll(random) * 6);
}

/** 开局手牌 = asm.initialHand 固定卡 + 等级表 TrickCount 张随机主动卡（推断·低置信消费点，
 *  reverse §25 GetInitialActiveTrickCount clamp([+0x278]+[+0x27c], 0, 5) 实证；卡池按 randomDrawRate 加权） */
export function buildInitialHand(level: number, asm: Assumptions, random: RandomFn): HandCard[] {
  const hand: HandCard[] = asm.initialHand.map((asset) => ({ asset, remainingTurns: null, faceDown: false }));
  const extra = initialTrickCount(level);
  if (extra > 0) {
    const pool = playerSkills
      .filter((s) => !s.passive && s.randomDrawRate > 0)
      .map((s) => ({ asset: s.asset, weight: s.randomDrawRate }));
    for (let i = 0; i < extra && hand.length < 5 && pool.length > 0; i += 1) {
      hand.push({ asset: pickWeighted(pool, random).asset, remainingTurns: null, faceDown: false });
    }
  }
  return hand;
}

export function newBattle(
  levelIndex = 0,
  roundIndex = 0,
  difficulty: 'normal' | 'hard' = 'normal',
  random: RandomFn = Math.random,
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  // spec §2.1：骰子决定先手，全场一次
  const diceRoll = rollDice(random);
  const roundStarter: 'player' | 'bartender' = diceRoll >= 4 ? 'player' : 'bartender';
  const mods = emptyModifiers();
  const unlockedDrinks = [...initialUnlockedDrinks];
  // spec §2.5：ShuffleDrinkDeck(5) 建堆 + 开局上 3 杯（1stCheers 循环 3 次 TakeDrinkFromDeck）
  let deck = buildDeck(unlockedDrinks, mods, random, asm);
  const dealt = dealTable(deck, unlockedDrinks, mods, random, asm);
  deck = dealt.deck;
  return {
    phase: 'playDrinkToBoard',
    difficulty,
    levelIndex,
    roundIndex,
    turnCount: 1,
    playerAlcohol: 0, // spec §2.9：玩家醉意每场清零
    bartenderAlcohol: 0,
    playerLimitBase: initialAlcoholMax,
    bartenderLimit: computeBartenderLimit(levelIndex, roundIndex, difficulty),
    coins: 0,
    glasses: dealt.glasses,
    playerGlassIds: [],
    bartenderGlassIds: [],
    unlockedDrinks,
    hand: buildInitialHand(1, asm, random),
    skillRankUps: {},
    ownedSouls: [],
    keyItems: [],
    confiscatedKeys: [],
    levelWinCount: 0,
    tpTrack: 0,
    modifiers: mods,
    proposedRules: [],
    proposedChangeCost: 0,
    pendingTrick: {
      doubleDrink: false,
      doubleDrinkHalveChance: 0,
      madnessBell: false,
      skipPlayerSelect: false,
      pukeyKiss: false,
      pukeyKissReplacements: null,
      pendingDrawBonuses: [],
    },
    nextRoundBuffs: emptyNextRoundBuffs(),
    soulOffers: [],
    diceRoll,
    roundStarter,
    isFirstCheer: true,
    waitingOn: null,
    drinkDeck: deck,
    rerollCount: 0,
    famRuleChangeCount: 0,
    trickUseCount: 0,
    playerLevel: 1,
    totalXP: 0,
    battleAlcoholConsumed: 0,
    lp: lpMaxForLevel(1), // reverse §21：L1 表值 LP=0（数据已证实）
    trickUseCounts: {},
    selfDestructPending: false,
    growthReport: null,
    growthReportPending: false,
    tpCardOptions: [],
    discardReturnPhase: null,
    lastBattleLost: false,
    winner: null,
    unlockedEndings: [],
    messages: [],
    search: null,
    searchMeta: emptySearchMeta(),
    lastDefeatWasOverkill: false,
    cooldownUseCount: 0,
    fragmentJustSpat: false,
    fateChoicePending: false,
    hellRecallPending: false,
    hellgateChoicePending: false,
    barDrinkReserved: null,
    famInRoom: false,
    morningTalkPending: false,
    oneNightJustNow: false,
    lustSoulJustLiberated: false,
    lussuriaJustReached: false,
    negaPulse: emptyNegaPulse(asm),
    log: [`ダイスの目：${diceRoll}（${roundStarter === 'player' ? '玩家' : '梵'}先手）`],
  };
}

/** reverse §3（GetCoinChangeFamRuleCost 已逆向✅）：
 *  重掷费用 = floor(coinMult1 × coinMult2 × max(0, rerollCount − freeN) × RerollCostBase)，线性递增。
 *  freeN = 免费重掷次数（native 兜底默认 10 —— asm.freeRerollDefault；灵魂 FreeChangeCountBonus 累加）。
 *  A1 裁决：L1 RerollCostBase=0 → 乘法自然归零恒免费，无需特判。 */
export function rerollCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const freeN = Math.max(0, asm.freeRerollDefault + freeChangeCount(state));
  const count = Math.max(0, Math.max(0, state.rerollCount) - freeN);
  const raw = Math.max(0, count * rerollCostBase(state, asm));
  const cost = Math.floor(raw * finiteOrOne(asm.coinMult2) * finiteOrOne(asm.coinMult1));
  return Math.max(0, Math.min(cost, 2147483647));
}

/** 重掷费用基数：关卡数据已证实（L2=20/L3=30/L4=40/L5=50，L5 round11+ 覆写 60）；L1 无 base（A1 仍未定） */
export function rerollCostBase(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const level = levels[state.levelIndex] ?? levels[0];
  const round = level.rounds[Math.min(state.roundIndex, level.rounds.length - 1)];
  if (round && round.rerollCostBaseOverride > 0) return round.rerollCostBaseOverride;
  return level.rerollCostBase ?? asm.a1_level1RerollCost;
}

/**
 * spec §2.2（字节码裁决）：重掷实体行为 = ShuffleDrinkDeck(5) + TakeDrinkFromDeck + AddGlassToBoard
 * —— 一次一杯换杯（实现补充假设：随机选桌面一杯替换，被换下的酒随机插回牌堆）。
 * 扣费 AddCoin(-cost) → rerollCount+1 → 重算费用。钱不够禁按（返回原状态+日志）。
 */
export function rerollBoard(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'playDrinkToBoard') return state;
  const cost = rerollCost(state, asm);
  if (state.coins < cost) {
    return { ...state, log: [...state.log, `重掷失败：硬币不足（需 ${cost}）`] }; // spec §2.2 钱不够禁按
  }
  // ShuffleDrinkDeck(5)：重洗整堆
  let deck = shuffleInPlace([...state.drinkDeck], random);
  const [asset, rest] = takeDrinkFromDeck(deck, state.unlockedDrinks, state.modifiers, random, asm);
  deck = rest;
  // 随机换桌面一杯
  const openSlots = state.glasses.filter((g) => !g.consumed).map((g) => g.id);
  const slot = openSlots.length > 0 ? pickRandom(openSlots, random) : 0;
  const replaced = state.glasses.find((g) => g.id === slot);
  if (replaced) deck = addDrinkToDeckRandom(deck, replaced.drinkAsset, random);
  const glasses = state.glasses.map((g) => (g.id === slot ? serveGlass(asset, slot, state.unlockedDrinks, random) : g));
  // reverse §3：免费次数按 rerollCount − freeN 计数消费，无需单独扣减 buff 字段
  return {
    ...state,
    glasses,
    drinkDeck: deck,
    coins: state.coins - cost,
    rerollCount: state.rerollCount + 1,
    log: [...state.log, `重掷换掉 ${slot + 1} 号杯，费用 ${cost}`],
  };
}

/** reverse §6（CalcDrinkDeckBonus 已逆向✅，0x4de9e50）：
 *  v = Σ杯酒精 + 5×特殊杯数；
 *  同酒精值杯数×2 ≥ 总杯数 → trunc(v × 1.5)（"同酒过半"）；
 *  全部相同 → v × 2（"全同酒"，不叠加 ×1.5，jump table 单槽覆盖）；
 *  再 floor × 双费用乘区（finite_or_1）。
 *  实现注：Σ杯酒精取 baseAlcohol（上桌时原始度数，native 读 drink 资产 +0x4c）。
 *  🟡 ratio槽==3（×2）与"全同"的对应为逆向推断（reverse §6 标注），按"全部相同"实现。 */
export function calcDrinkDeckBonus(glasses: Glass[], asm: Assumptions = ASSUMPTIONS): number {
  const active = glasses.filter((g) => !g.consumed);
  if (active.length === 0) return 0;
  let v = 0;
  const counts = new Map<number, number>();
  for (const g of active) {
    v += g.baseAlcohol;
    if (drinkByAsset.get(g.drinkAsset)?.isSpecial) v += 5;
    counts.set(g.baseAlcohol, (counts.get(g.baseAlcohol) ?? 0) + 1);
  }
  let maxSame = 0;
  for (const n of counts.values()) maxSame = Math.max(maxSame, n);
  const total = active.length;
  if (maxSame === total) {
    v = v * 2; // 全同酒 ×2（不叠加 ×1.5）
  } else if (maxSame * 2 >= total) {
    v = Math.trunc(v * 1.5); // 同酒过半 ×1.5
  }
  if (v <= 0) return 0;
  const result = Math.floor(v * finiteOrOne(asm.coinMult1) * finiteOrOne(asm.coinMult2));
  return Math.max(0, Math.min(result, 2147483647));
}

/** spec §2.2→2.3：Accept 上桌 → 结算桌面构成奖励 → 进入出牌阶段。
 *  先手已在战斗开始由骰子决定（§2.1），此处不再掷硬币（A6 证伪）。 */
export function acceptBoard(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'playDrinkToBoard') return state;
  const bonus = calcDrinkDeckBonus(state.glasses, asm);
  return {
    ...state,
    phase: 'selectTrickCard',
    coins: state.coins + bonus,
    playerGlassIds: [],
    bartenderGlassIds: [],
    log: [...state.log, `接受桌面${bonus > 0 ? `，构成奖励 +${bonus} 硬币（CalcDrinkDeckBonus 占位）` : ''}`],
  };
}

// ---------- spec §2.1：ping-pong 选杯 ----------

/** 玩家本轮需选杯数（双杯双饮 2，碎杯跳过 0） */
export function playerPickQuota(state: EngineState): number {
  if (state.pendingTrick.skipPlayerSelect) return 0;
  return state.pendingTrick.doubleDrink ? 2 : 1;
}

/** 梵本轮需选杯数（错乱之钟 2） */
export function bartenderPickQuota(state: EngineState): number {
  return state.pendingTrick.madnessBell ? 2 : 1;
}

/** spec §2.1（字节码裁决）：本轮第一杯谁先选。
 *  1stCheers 固定玩家先选一杯（CustomDeck→1stCheers）；之后按骰子先手。
 *  实现注：骰子与 1stCheers 的关系裁决存疑——采用「第一场第一杯玩家先选，之后按骰子先手」（asm.firstCheerPlayerFirst）。 */
export function roundFirstPicker(state: EngineState, asm: Assumptions = ASSUMPTIONS): 'player' | 'bartender' {
  if (state.isFirstCheer && asm.firstCheerPlayerFirst) return 'player';
  return state.roundStarter;
}

/** spec §2.1 ping-pong：已选数量少的一方先选；平手由本轮先手决定。 */
export function nextPicker(state: EngineState, asm: Assumptions = ASSUMPTIONS): 'player' | 'bartender' | null {
  const pq = playerPickQuota(state);
  const bq = bartenderPickQuota(state);
  const pDone = state.playerGlassIds.length >= pq;
  const bDone = state.bartenderGlassIds.length >= bq;
  if (pDone && bDone) return null;
  if (pDone) return 'bartender';
  if (bDone) return 'player';
  if (state.playerGlassIds.length < state.bartenderGlassIds.length) return 'player';
  if (state.bartenderGlassIds.length < state.playerGlassIds.length) return 'bartender';
  return roundFirstPicker(state, asm);
}

/** spec §2.1（A2 证实）：酒保选杯 RandomIntegerInRange(0, len-1) 均匀随机，无权重/读心/难度调节。 */
export function bartenderPickOne(state: EngineState, random: RandomFn = Math.random): EngineState {
  const available = state.glasses.filter((g) => !g.consumed && !state.playerGlassIds.includes(g.id) && !state.bartenderGlassIds.includes(g.id));
  if (available.length === 0) return state;
  const pick = pickRandom(available, random);
  return { ...state, bartenderGlassIds: [...state.bartenderGlassIds, pick.id] };
}

/**
 * 进入选杯阶段（出牌结束或强制转选杯时调用）。
 * 引擎自动推进梵的回合（均匀随机），直到轮到玩家或双方选齐锁定。
 */
export function enterGlassSelection(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  let next: EngineState = { ...state, phase: 'selectGlass' };
  // 碎杯破局：玩家配额 0 时玩家视为已完成
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const picker = nextPicker(next, asm);
    if (picker === null) {
      return lockSelections({ ...next, waitingOn: null }, random, asm);
    }
    if (picker === 'bartender') {
      const before = next.bartenderGlassIds.length;
      next = bartenderPickOne({ ...next, waitingOn: 'bartender' }, random);
      if (next.bartenderGlassIds.length === before) break; // 无杯可选，防死循环
      continue;
    }
    return { ...next, waitingOn: 'player' }; // 等玩家 selectGlass
  }
  return lockSelections({ ...next, waitingOn: null }, random, asm);
}

/** 旧 API 兼容：一次性为梵选满配额（测试/工具用） */
export function bartenderPick(state: EngineState, random: RandomFn = Math.random): EngineState {
  const quota = bartenderPickQuota(state);
  let next = state;
  while (next.bartenderGlassIds.length < quota) {
    const before = next.bartenderGlassIds.length;
    next = bartenderPickOne(next, random);
    if (next.bartenderGlassIds.length === before) break;
  }
  return next;
}

// ---------- spec §4: 酒诡卡系统 ----------

/** reverse §4（GetTrickUseCoinCost 已逆向✅）：诡计税 = 已用卡数 > 0 时
 *  floor(coinMult × trickTaxBase × 已用卡数)，未用卡 = 0 —— 递增税制，A17"每卡固定10"证伪。
 *  🟡 trickTaxBase 数据资产字段（obj+0x1c）未在语义目录直存，默认 1.0。 */
export function trickUseCoinCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  if (state.trickUseCount <= 0) return 0;
  return Math.max(0, Math.floor(finiteOrOne(asm.coinMult1) * finiteOrOne(asm.trickTaxBase) * state.trickUseCount));
}

/** reverse §11（CanUseTrick 已逆向✅🟡）：用卡失败原因码（与 native 8 码链对齐）。
 *  1=卡不存在 2=已消耗 3=醉意rank门槛不足 4=需梵比玩家醉 5=限定卡种 6=诡计税付不起 7=被封印 8=冷却。
 *  实现注：2/4/8 对应的字段（已消耗/梵醉条件/冷却）引擎尚无数据源，保留编码占位。 */
export type TrickUseFailure = { code: number; message: string };

export function trickUseFailure(state: EngineState, handIndex: number, asm: Assumptions = ASSUMPTIONS): TrickUseFailure | null {
  if (state.phase !== 'selectTrickCard') return { code: 0, message: '当前阶段不可用卡' };
  const card = state.hand[handIndex];
  if (!card) return { code: 1, message: '手牌不存在' }; // reverse §11 码1：trick==null
  const skill = playerSkillByAsset.get(card.asset);
  if (!skill) return { code: 1, message: '未知卡' };
  if (skill.passive) return { code: 1, message: '被动卡不可主动使用' };
  if (card.faceDown) return { code: 7, message: '障眼洗牌：背面朝上不可用' }; // spec §5 障眼洗牌（归封印类）
  if (state.modifiers.sealedHandIndexes.includes(handIndex)) return { code: 7, message: '禁止：该卡已被禁用' }; // reverse §11 码7：被封印
  if (state.modifiers.lockedTrickType && state.modifiers.lockedTrickType !== '__pending__'
    && card.asset !== state.modifiers.lockedTrickType) {
    return { code: 5, message: '限制：本回合只能使用指定卡种' }; // reverse §11 码5：限定卡种
  }
  // reverse §11 码3：醉意门槛。rank 阈值表判定（负值档=相对 alcoholMax 回退，A9 裁决，见 skillRank）；
  // 🟡 native 另有 [+0x488] 基数与 [+0x47c] 乘区修饰（round-half-up），字段语义未定，保守保持阈值实现
  const brainFogOffset = state.modifiers.brainFog ? 20 : 0;
  const required = Math.max(0, skill.requiredAlcohol + brainFogOffset + state.nextRoundBuffs.requiredAlcoholOffset);
  if (state.playerAlcohol < required) return { code: 3, message: `醉意不足（需 ${required}）` };
  if (skill.requiresUnopenedGlass && !state.glasses.some((g) => !g.consumed && !g.revealed)) {
    return { code: 3, message: '需要未开杯' };
  }
  // reverse §11 码8：费用检查复用 GetTrickUseCoinCost（递增税制闭环）
  if (state.modifiers.trickTax && state.coins < trickUseCoinCost(state, asm)) {
    return { code: 8, message: '诡计税：硬币不足' };
  }
  return null;
}

/** 用卡条件检查（兼容字符串形式）。返回 null 表示可用，否则返回原因。 */
export function trickUseError(state: EngineState, handIndex: number, asm: Assumptions = ASSUMPTIONS): string | null {
  return trickUseFailure(state, handIndex, asm)?.message ?? null;
}

/**
 * spec §4: 使用主动卡。targetGlassId 为目标杯（查验/恶魔的祝福/天堂地狱/碎杯破局）。
 * 每张卡按 rank（A9 醉意阈值判定）实现真实语义。
 */
export function playTrick(
  state: EngineState,
  handIndex: number,
  targetGlassId?: number,
  random: RandomFn = Math.random,
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  if (trickUseError(state, handIndex, asm) !== null) return state;
  const card = state.hand[handIndex];
  const skill = playerSkillByAsset.get(card.asset)!;
  const rank = skillRank(card.asset, state.playerAlcohol, playerLimit(state), state.skillRankUps);
  const rankDef = skill.ranks[Math.min(rank, skill.ranks.length - 1)] ?? skill.ranks[0];

  // reverse §4（A17 证伪，递增税制）：税 = floor(coinMult × taxBase × 已用卡数)，用卡前结算；
  // 用卡后 trickUseCount +1 → 下一张更贵
  const tax = state.modifiers.trickTax ? trickUseCoinCost(state, asm) : 0;

  let next: EngineState = {
    ...state,
    coins: state.coins - tax,
    trickUseCount: state.trickUseCount + 1,
    hand: state.hand.filter((_, i) => i !== handIndex),
    log: [...state.log, `使用「${skill.name}」rank${rank}${tax > 0 ? `（诡计税 -${tax}）` : ''}`],
  };
  const targetGlass = (prefer?: number): Glass | undefined => {
    const candidates = next.glasses.filter((g) => !g.consumed);
    return candidates.find((g) => g.id === prefer)
      ?? candidates.find((g) => g.id === targetGlassId)
      ?? candidates.find((g) => !state.bartenderGlassIds.includes(g.id))
      ?? candidates[0];
  };

  for (const effect of rankDef?.effects ?? []) {
    const cls = effect.effectClass;
    const p = effect.params as Record<string, number | undefined>;

    // spec §4 查验：揭示一杯；高 rank 概率额外随机揭示（30/60/90%）
    if (cls.includes('CheckGlassAlcohol')) {
      const target = targetGlass(targetGlassId);
      if (target && !target.revealed) {
        next = {
          ...next,
          glasses: next.glasses.map((g) => (g.id === target.id ? { ...g, revealed: true } : g)),
          log: [...next.log, `查验：${target.id + 1} 号杯是「${drinkByAsset.get(target.drinkAsset)?.name ?? target.drinkAsset}」`],
        };
      }
      const chance = p.randomAdditionlalChance ?? 0;
      if (chance > 0 && clampRoll(random) * 100 < chance) {
        const hidden = next.glasses.filter((g) => !g.revealed && !g.consumed);
        if (hidden.length > 0) {
          const extra = pickRandom(hidden, random);
          next = {
            ...next,
            glasses: next.glasses.map((g) => (g.id === extra.id ? { ...g, revealed: true } : g)),
            log: [...next.log, `查验额外揭示 ${extra.id + 1} 号杯`],
          };
        }
      }
    }

    // spec §4 双杯双饮：选两杯喝（SelectGlassTwice 标记，减半概率由 ReduceAlcoholResultRandom 提供）
    if (cls.includes('BP_SkillEffect_SelectGlassTwice_C')) {
      next = { ...next, pendingTrick: { ...next.pendingTrick, doubleDrink: true } };
    }
    if (cls.includes('ReduceAlcoholResultRandom')) {
      next = { ...next, pendingTrick: { ...next.pendingTrick, doubleDrinkHalveChance: p.randomPercent ?? 0 } };
    }

    // spec §4 冷静：自身醉意 -8/-10，上限 -3/-2/-1
    if (cls.includes('AddAlcoholToPlayer')) {
      next = { ...next, playerAlcohol: Math.max(0, next.playerAlcohol + (p.value ?? 0)) };
    }
    if (cls.includes('AddAlcoholMax')) {
      next = { ...next, playerLimitBase: Math.max(1, next.playerLimitBase + (p.value ?? 0)) };
    }

    // spec §4 恶魔的祝福：选杯度数 ×2/×3/×4/×5（rank0 无参数默认 ×2）
    if (cls.includes('MultiplyAlcohol')) {
      const mult = p.multiply ?? 2;
      const target = targetGlass(targetGlassId);
      if (target) {
        next = {
          ...next,
          glasses: next.glasses.map((g) => (g.id === target.id ? { ...g, alcohol: g.alcohol * mult } : g)),
          log: [...next.log, `恶魔的祝福：${target.id + 1} 号杯度数 ×${mult}`],
        };
      }
    }

    // spec §4 错乱之钟：令梵喝两杯。randomPercent 为成功率（rank3=100 必定成功，数据可证实）
    if (cls.includes('SelectGlassTwice_Fam')) {
      const successPercent = asm.madnessBellPercentIsSuccess ? (p.randomPercent ?? 50) : 100 - (p.randomPercent ?? 50);
      if (clampRoll(random) * 100 < successPercent) {
        next = { ...next, pendingTrick: { ...next.pendingTrick, madnessBell: true }, log: [...next.log, '错乱之钟成功：梵将喝两杯'] };
      } else {
        next = { ...next, log: [...next.log, '错乱之钟失败'] };
      }
    }

    // spec §4 碎杯破局：碎一杯跳过玩家选杯
    if (cls.includes('RemoveGlass')) {
      const target = targetGlass(targetGlassId);
      if (target) {
        next = {
          ...next,
          glasses: next.glasses.map((g) => (g.id === target.id ? { ...g, consumed: true, revealed: true } : g)),
          playerGlassIds: next.playerGlassIds.filter((id) => id !== target.id),
          bartenderGlassIds: next.bartenderGlassIds.filter((id) => id !== target.id),
          pendingTrick: { ...next.pendingTrick, skipPlayerSelect: true },
          log: [...next.log, `碎杯破局：砸碎 ${target.id + 1} 号杯，跳过玩家选杯`],
        };
      }
    }

    // spec §4 碎杯破局/重置一饮附加：抽牌时概率获得查验（AddDrawCard）
    if (cls.includes('BP_SkillEffect_AddDrawCard_C')) {
      const refs = (effect.params as Record<string, unknown>).additionalSkillItemDataAssets as { $ref?: string }[] | undefined;
      const bonusAsset = refs?.[0]?.$ref ?? checkSkillAsset;
      next = {
        ...next,
        pendingTrick: {
          ...next.pendingTrick,
          pendingDrawBonuses: [
            ...next.pendingTrick.pendingDrawBonuses,
            { asset: bonusAsset, count: refs?.length ?? 1, chance: p.randomPercent ?? 100 },
          ],
        },
      };
    }

    // spec §4 兴奋剂：按饮用杯数抽等量恶魔之肝（101-104 按 rank）
    if (cls.includes('AddDrawCardByAlcoh')) {
      const refs = (effect.params as Record<string, unknown>).additionalSkillItemDataAsset as { $ref?: string } | undefined;
      const liverAsset = refs?.$ref ?? 'DA_SkillItemV2_0101';
      const drunkCount = next.playerGlassIds.length || 1; // 实现补充假设：至少 1 张（当轮尚未喝）
      const hand2 = [...next.hand];
      for (let i = 0; i < drunkCount; i += 1) {
        if (hand2.length < handLimit(next, asm)) hand2.push({ asset: liverAsset, remainingTurns: 2, faceDown: false });
      }
      next = { ...next, hand: hand2, log: [...next.log, `兴奋剂：获得 ${drunkCount} 张恶魔之肝`] };
    }

    // spec §4 天堂地狱：硬币决定一杯变水/生命之水（RotateSpeedPercent 仅表现层）
    if (cls.includes('ChangeDrink_CoinFlip')) {
      const target = targetGlass(targetGlassId);
      if (target) {
        const heads = clampRoll(random) < 0.5;
        const become = (heads === asm.heavenHellHeadsIsWater) ? DRINK_WATER : DRINK_HELL_SPIRITUS;
        const def = drinkByAsset.get(become)!;
        next = {
          ...next,
          glasses: next.glasses.map((g) => (g.id === target.id ? {
            ...g, drinkAsset: def.asset, alcohol: def.alcohol, baseAlcohol: def.alcohol,
          } : g)),
          log: [...next.log, `天堂地狱：${heads ? '正面' : '反面'}，${target.id + 1} 号杯变为「${def.name}」`],
        };
      }
    }

    // spec §4 呕吐之吻：本回合醉意转移给梵 + 下次抽牌后手牌清空/剩查验
    if (cls.includes('GiveDeltaAlcohol')) {
      next = { ...next, pendingTrick: { ...next.pendingTrick, pukeyKiss: true } };
    }
    if (cls.includes('ClearCards')) {
      const refs = (effect.params as Record<string, unknown>).replacementSkillItems as { $ref?: string }[] | undefined;
      next = {
        ...next,
        pendingTrick: {
          ...next.pendingTrick,
          pukeyKissReplacements: refs ? refs.map((r) => r.$ref ?? checkSkillAsset) : [],
        },
      };
    }

    // spec §4 重置一饮：手牌随机重铸（排除被动卡）
    if (cls.includes('ChangeOtherCardRandom')) {
      const pool = playerSkills.filter((s) => !s.passive && s.asset !== card.asset);
      const hand2 = next.hand.map((h) => {
        const def = playerSkillByAsset.get(h.asset);
        if (!def || def.passive) return h;
        return { ...h, asset: pickRandom(pool, random).asset };
      });
      next = { ...next, hand: hand2, log: [...next.log, '重置一饮：手牌已随机重铸'] };
    }
  }

  // reverse §23：每张诡卡的本场使用计数（trick[+0xac] 实证，key=卡 asset）
  next = {
    ...next,
    trickUseCounts: { ...next.trickUseCounts, [card.asset]: (next.trickUseCounts[card.asset] ?? 0) + 1 },
  };

  // A11/END06 自灭（CS_EVENT_END06_00 实证：「クールダウン（アイスピック）の使いすぎで自滅」，
  // 次数「1 試合で 3 回」2026-11-04 ユーザー決定；native reverse §23：阈值 min(16, SelfDestructUseCount=3)，
  // trick 归属资产 = DA_MainGameRule.SelfDestructTrick（数据已证实 = 冷静卡）。
  // 超用 → 醉意上限压到 0 → IsTrickOveruseSelfDestructPending 检出（[+0x12c]≤0 实证）。
  // 🟡 压上限中间链路未完全展开（reverse §23），保守实现：超用即压 playerLimitBase 到 0 并置
  // selfDestructPending，当次用卡直接终局结算（原作触发点在次轮グラス選択の頭 —— 触发时机简化，次数阈值实证）。
  const selfDestructTrick = selfDestructTrickAsset ?? asm.cooldownTrickAsset;
  const uses = next.trickUseCounts[card.asset] ?? 0;
  if (card.asset === asm.cooldownTrickAsset) {
    next = { ...next, cooldownUseCount: uses };
  }
  if (asm.a11_selfDestructEnabled && card.asset === selfDestructTrick
    && uses >= Math.min(16, selfDestructUseCount || asm.cooldownSelfDestructCount)) {
    const ending = 'T_ENDING_050';
    const endings = next.unlockedEndings.includes(ending) ? next.unlockedEndings : [...next.unlockedEndings, ending];
    return {
      ...next,
      playerLimitBase: 0, // reverse §23：超用惩罚 —— 醉意上限压到 0（🟡 中间链路近似）
      selfDestructPending: true,
      phase: 'gameOver',
      winner: 'goddess',
      unlockedEndings: endings,
      lastBattleLost: true,
      log: [...next.log, `冷静第 ${uses} 次使用——醉意上限归零，冰锥自灭！END_050 SELF-POLLUTION（A11/§23 实证链）`],
    };
  }

  // spec §2.3/§4 bForceMoveToSelectGlass：用后直接进入选杯，不可再出卡（出牌循环终止）
  if (skill.forceMoveToSelectGlass) {
    return enterGlassSelection(next, random, asm);
  }
  // spec §2.3（字节码裁决 Restart V2）：否则一回合可出多张卡 —— 保持 selectTrickCard 阶段，
  // 由玩家显式 passTrick 或无可用卡（trickUseError 全失败）时进入选杯。
  // IsTrickOveruseSelfDestructPending 为 native（§11-9），低优先未实现（asm.a11_selfDestructEnabled）。
  return next;
}

/** spec §2.3→2.1：玩家显式 pass，结束出牌进入 ping-pong 选杯 */
export function passTrick(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'selectTrickCard') return state;
  return enterGlassSelection(state, random, asm);
}

/**
 * spec §2.1（字节码裁决）：ping-pong 玩家选杯。
 * 一方选完即检查双方是否齐：齐 → 锁定结算（SelectedGlassBoth）；未齐 → 自动推进梵的回合，轮到玩家则等待。
 */
export function selectGlass(state: EngineState, glassId: number, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'selectGlass' || state.waitingOn !== 'player') return state;
  const glass = state.glasses.find((g) => g.id === glassId);
  if (!glass || glass.consumed) return state;
  if (state.playerGlassIds.includes(glassId) || state.bartenderGlassIds.includes(glassId)) return state;

  const next: EngineState = { ...state, playerGlassIds: [...state.playerGlassIds, glassId] };
  // 玩家选完一杯 → 继续 ping-pong：自动执行梵的回合直至锁定或再次轮到玩家
  return continuePingPong(next, random, asm);
}

/** ping-pong 推进循环：梵出手自动化，玩家出手交还 UI */
function continuePingPong(state: EngineState, random: RandomFn, asm: Assumptions): EngineState {
  let next = state;
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const picker = nextPicker(next, asm);
    if (picker === null) {
      return lockSelections({ ...next, waitingOn: null }, random, asm);
    }
    if (picker === 'bartender') {
      const before = next.bartenderGlassIds.length;
      next = bartenderPickOne({ ...next, waitingOn: 'bartender' }, random);
      if (next.bartenderGlassIds.length === before) {
        return lockSelections({ ...next, waitingOn: null }, random, asm); // 无杯可选兜底
      }
      continue;
    }
    return { ...next, waitingOn: 'player' };
  }
}

/** spec §2.1 SelectedGlassBoth：双方选齐锁定，进入 Cheer 结算（OnGlassSelected → SetSelectionEnabled(false)，出牌无回路） */
function lockSelections(state: EngineState, random: RandomFn, asm: Assumptions = ASSUMPTIONS): EngineState {
  return resolveCheer(state, random, asm);
}


// ---------- reverse §29 效果变换链（✅ 第四轮逆向破解，统一 int→int 变换器模式） ----------

/** reverse §29 单变换器求值（TransformDispatcher 0x4cf45c0 的语义表实现）：
 *  default native = 恒等直通；各效果类按 reverse §29 语义表折叠为 int→int 变换。
 *  - offset：±Value（OffsetAlcoholResult ✅）
 *  - halveChance：randomPercent% 概率减免（ReduceAlcoholResultRandom ✅🟡 ——
 *    「减半醉意上升」描述直读，减免取半为推断实现）
 *  - fix：定值覆盖（FixGlassAlchool ✅）
 *  注意：MultiplyGlassAlcohol 不进链（倍率在杯数据落桌时 baked 进 DrinkData.Alcohol，
 *  reverse §29「Multiplier 消费真相」✅）；MultiplyCoin 只作用金币乘区，同样不进链。 */
export function evalTransform(t: AlcoholTransform, value: number, random: RandomFn): number {
  switch (t.kind) {
    case 'offset': return value + t.value;
    case 'fix': return t.value;
    case 'halveChance': {
      if (t.percent > 0 && clampRoll(random) * 100 < t.percent) return Math.trunc(value / 2);
      return value;
    }
    default: return value;
  }
}

/** reverse §29（✅ 汇编直读 PerDrinkAlcohol 0x4da7430）单杯醉意变换链：
 *  1. 输入 clamp(-99, +99)（ebp=0x63/-0x63 双 clamp 直读）
 *  2. 未消耗杯（consumed=false）：**最大值聚合** —— 逐个变换后仅当 newV > alcohol 才采纳
 *     （`cmp eax,edi; jle skip` 序列直读；每次迭代输入也重 clamp ±99）。
 *     ⚠️ 语义反直觉：多个正增益取最强者而非叠加；负向变换在此路径恒惰性。
 *     汇编直读 ✅，🟡 实机验证待做（reverse §29/§30 明确标注）。
 *     已消耗杯（consumed=true）：串联覆盖 —— 逐个变换直取最后值。
 *  3. 尾处理：负值归零（cmovs 直读：per-drink 结果 floor 0）+ clamp(-99, +99)。 */
export function applyAlcoholTransforms(
  baseAlcohol: number,
  transforms: AlcoholTransform[],
  consumed: boolean,
  random: RandomFn,
): number {
  let alcohol = Math.max(-99, Math.min(99, Math.trunc(baseAlcohol)));
  if (consumed) {
    for (const t of transforms) {
      const input = Math.max(-99, Math.min(99, alcohol));
      alcohol = evalTransform(t, input, random);
    }
  } else {
    for (const t of transforms) {
      const input = Math.max(-99, Math.min(99, alcohol));
      const newV = evalTransform(t, input, random);
      if (newV > alcohol) alcohol = newV; // reverse §29 ✅🟡：只增不减 —— max 聚合
    }
  }
  return Math.max(0, Math.max(-99, Math.min(99, alcohol)));
}

/** reverse §28 NegaPulse 演出状态出厂值（触发门与演出参数见 assumptions.negaPulse*） */
export const emptyNegaPulse = (asm: Assumptions = ASSUMPTIONS): EngineState['negaPulse'] => ({
  enabled: asm.negaPulseEnabled,
  minAlcohol: asm.negaPulseMinAlcohol,
  fireCount: 0,
  lastMagnitude: 0,
  suppressedCount: 0,
});

// ---------- spec §2.4 Cheer 结算核心（字节码裁决：A3 证伪，顺序结算） ----------

/**
 * spec §2.4（字节码裁决，严格按序实现）+ reverse §29（第四轮逆向，2026-12-13）：
 * 1. 取杯求和：每杯醉意 = trunc(杯度数 × 规则倍率) → 过 reverse §29 的 int→int 变换链
 *    （per-glass；未消耗杯 max 聚合🟡/已消耗杯串联覆盖），逐杯累加，每人最多 2 杯。
 *    Multiplier 不进链——倍率在杯数据落桌时 baked 进整数底数（reverse §29「Multiplier 消费真相」✅）。
 * 2. 先 Apply Drink Bartender（一次调用传整批）→ IsBustedBartender
 * 3. 演出间隔（引擎无计时，略）
 * 4. 后 Apply Drink Player → IsBustedPlayer；且 IsBustedBartender OR= 梵 native bBusted
 *    （呕吐之吻转移等导致玩家结算补判梵 —— 字节码确认的 OR 语义）
 * 5. Busted 分派：玩家爆优先判、双倒最内层 —— 玩家爆+梵爆 → BustBoth；仅玩家 → BustPlayer；仅梵 → BustBartender
 * 6. 无人爆 → Back to Deck()：喝过的酒随机插回牌堆（spec §2.5，不消失）
 * 7. reverse §28：NegaPulse 演出武装 —— alcoholSum ≥ MinAlcohol(5) 且启用时置 fireCount/lastMagnitude
 *    （纯视觉，无任何玩法数值产出；TP 加倍机制不存在——§28 裁决证伪）
 */
export function resolveCheer(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  const mods = state.modifiers;
  const limit = playerLimit(state);

  const playerGlasses = state.playerGlassIds
    .map((id) => state.glasses.find((g) => g.id === id))
    .filter((g): g is Glass => g !== undefined);
  const bartenderGlasses = state.bartenderGlassIds
    .map((id) => state.glasses.find((g) => g.id === id))
    .filter((g): g is Glass => g !== undefined);

  // ---- 第一步：Apply Drink Bartender（先梵后玩家） ----
  let bartenderSum = 0;
  for (const g of bartenderGlasses) {
    // 每杯 trunc(alcohol × multiplier) 逐杯累加（spec §2.4 字节码 [12318-13132]）
    bartenderSum += Math.trunc(followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude);
  }
  // spec §5 恶魔谕令：梵喝酒降醉意
  if (mods.famDrinkReducesAlcohol) bartenderSum = -bartenderSum;
  let bartenderAlcohol = Math.max(0, state.bartenderAlcohol + bartenderSum);
  let bartenderBust = bartenderAlcohol >= state.bartenderLimit;
  // spec §5 终杯宣告：只能被超醉（上限+10）打倒，否则恢复到上限-6（实现注：恢复时机在 native Drink() 内，此处结算时应用）
  if (bartenderBust && mods.overkillOnlyFinish && bartenderAlcohol < state.bartenderLimit + 10) {
    bartenderBust = false;
    bartenderAlcohol = Math.max(0, state.bartenderLimit - 6);
  }

  // ---- 第二步：Apply Drink Player（reverse §29 统一效果变换链，✅ 第四轮逆向） ----
  // 每杯独立走 int→int 变换链（修正 v2.1 的「总额叠加」错误实现——native 是 per-glass 变换后逐杯累加）。
  // 变换器收集：被动卡 OffsetAlcoholResult（恶魔之肝/烂醉）+ 双杯双饮减免（ReduceAlcoholResultRandom）。
  // 聚合语义（✅ 汇编直读，🟡 实机验证待做）：未消耗杯 max 聚合（只增不减）/ 已消耗杯串联覆盖，
  // 由 asm.drinkGlassesUseMaxAggregation 裁决喝下杯的路径归属（见 assumptions 注释 ——
  // 「未消耗」标注本身存疑，默认按任务书字面走 max 路径）。
  // Multiplier 不进链（reverse §29 ✅：倍率在杯数据落桌时 baked 进整数底数 ——
  // 恶魔的祝福/SelectGlass_MultiplyAlcohol 已是 g.alcohol 整数乘法；mods.magnitude 为轮级
  // 规则修饰沿用「乘进杯底数」实现，与 native 蓝图层 baked 语义一致）。
  const passiveTransforms: AlcoholTransform[] = [];
  for (const card of state.hand) {
    const def = playerSkillByAsset.get(card.asset);
    if (!def?.passive) continue;
    const offset = (def.ranks[0]?.effects.find((e) => e.effectClass.includes('OffsetAlcoholResult'))?.params as Record<string, number> | undefined)?.value ?? 0;
    if (offset !== 0) passiveTransforms.push({ kind: 'offset', value: offset });
  }
  if (state.pendingTrick.doubleDrink && state.pendingTrick.doubleDrinkHalveChance > 0) {
    // reverse §29：ReduceAlcoholResultRandom 是链内变换器（per-glass），
    // 修正 v2.1 的「总额减半」错误实现 —— 每杯独立判定。
    passiveTransforms.push({ kind: 'halveChance', percent: state.pendingTrick.doubleDrinkHalveChance });
  }
  const useMaxAggregation = asm.drinkGlassesUseMaxAggregation;

  let playerSum = 0;
  let tpGained = 0;
  for (const g of playerGlasses) {
    const def = drinkByAsset.get(g.drinkAsset);
    let alcohol: number;
    if (def?.ignorePerGlassAlcoholEffects) {
      // spec §3 水免疫单杯效果（bIgnorePerGlassAlcoholEffects 数据已证实）：
      // 跳过整个变换链；倍率为轮级规则修饰仍应用（实现注）
      alcohol = Math.trunc(followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude);
    } else {
      const base = Math.trunc(followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude);
      alcohol = applyAlcoholTransforms(base, passiveTransforms, !useMaxAggregation, random);
    }
    playerSum += alcohol;
    // spec §2.8（A8 证实）：TP 累加在 native Drink() 内，推测按酒 TP 1-3 字段 —— 按此实现（asm.tpPerGlass）
    // reverse §28 裁决：TP 纯整数加法无任何倍率，不存在 TP 加倍（原任务书误读）。
    if (asm.tpPerGlass) tpGained += def?.tp ?? 0;
  }

  // ---- reverse §28（✅ 第四轮破解）：NegaPulse 演出武装（ArmForDrinkAnimation → 门函数 0x4df8d60） ----
  // 门：enabled && alcoholSum >= minAlcohol(=DA_NegaPulse.MinAlcohol=5，与 Drink() 烈酒标志 5 互证)。
  // 双倍规则 tag 命中时蓝图传 alcoholSum=0 → 演出静默（不是 TP 加倍！TP 加倍机制不存在 —— §28 裁决）。
  // 🟡 tag 具体规则归属仍在蓝图层未还原，本引擎按「度数倍率规则（双倍/三倍 magnitude>1）生效」
  // 作为隐藏开关的近似（推断·低置信）；alcoholSum 取玩家本轮饮量（呕吐之吻转移前的杯变换和，
  // 推断·低置信 —— Arm 时点在喝酒动画开始，转移未发生）。
  // 纯视觉：只写 negaPulse 状态供 UI 播放脉冲 overlay，不产出任何玩法数值。
  const alcoholSum = mods.magnitude > 1 ? 0 : Math.max(0, playerSum);
  let negaPulse = state.negaPulse;
  if (mods.magnitude > 1 && playerSum > 0) {
    negaPulse = { ...negaPulse, suppressedCount: negaPulse.suppressedCount + 1 };
  }
  if (negaPulse.enabled && alcoholSum >= negaPulse.minAlcohol) {
    negaPulse = {
      ...negaPulse,
      fireCount: negaPulse.fireCount + 1,
      lastMagnitude: Math.max(0, alcoholSum),
    };
  }

  // spec §5 梵的祝福：不喝度数比梵更高的酒则玩家上限 -10
  let playerLimitPenalty = 0;
  if (mods.playerMaxDownUnlessStronger && playerGlasses.length > 0 && bartenderGlasses.length > 0) {
    const playerBest = Math.max(...playerGlasses.map((g) => followsBartenderAlcohol(g, state.bartenderAlcohol)));
    const bartenderBest = Math.max(...bartenderGlasses.map((g) => followsBartenderAlcohol(g, state.bartenderAlcohol)));
    if (playerBest <= bartenderBest) playerLimitPenalty = 10;
  }

  // spec §4 呕吐之吻：本回合上升的全部醉意转移给梵 —— 玩家结算时可能补判梵（字节码 OR 语义的来源之一）
  let transfer = 0;
  if (state.pendingTrick.pukeyKiss && playerSum > 0) {
    transfer = playerSum;
    playerSum = 0;
    // 补判梵：转移后重新检查梵爆杯（spec §2.4: IsBustedBartender OR= 梵.DrinkerStatus.bBusted）
    if (!bartenderBust) {
      const afterTransfer = Math.max(0, bartenderAlcohol + transfer);
      if (afterTransfer >= state.bartenderLimit) {
        if (mods.overkillOnlyFinish && afterTransfer < state.bartenderLimit + 10) {
          bartenderAlcohol = Math.max(0, state.bartenderLimit - 6);
        } else {
          bartenderBust = true;
          bartenderAlcohol = afterTransfer;
        }
      } else {
        bartenderAlcohol = afterTransfer;
      }
    }
  }

  const playerAlcohol = Math.max(0, state.playerAlcohol + playerSum);
  const playerLimitFinal = Math.max(1, limit - playerLimitPenalty);
  const playerBust = playerAlcohol >= playerLimitFinal;

  // reverse §20.1 +0x258：本场饮酒量累计（AddRunAlcoholConsumed 饱和累加实证）——
  // 计入玩家实际增加的醉意（呕吐之吻转移后 playerSum 归零，转移给梵的部分不算玩家喝的 —— 推断·低置信）

  // ---- 酒杯回收：spec §2.5 Back to Deck —— 双方喝掉的每杯 AddDrinkToDeckRandom 随机插回牌堆 ----
  const consumedIds = [...state.playerGlassIds, ...state.bartenderGlassIds];
  const glasses = state.glasses.map((g) => (
    consumedIds.includes(g.id) ? { ...g, consumed: true, revealed: true } : g
  ));
  let deck = state.drinkDeck;
  for (const id of consumedIds) {
    const g = state.glasses.find((x) => x.id === id);
    if (g) deck = addDrinkToDeckRandom(deck, g.drinkAsset, random);
  }

  // ---- spec §2.6（字节码裁决）：被动收集技能卡 —— 仅玩家喝下的酒产卡，双杯独立 ----
  let hand = [...state.hand];
  const logs: string[] = [];
  const currentLimit = handLimit(state, asm);
  const pushCard = (asset: string, allowOverLimit: boolean) => {
    // reverse §10（A10 裁决✅）：满手后新抽技能静默丢弃不入牌；
    // AllowOverLimit 路径（TP 3选1/灵魂注入等）可绕过，超限后走弃牌流程
    if (!allowOverLimit && hand.length >= currentLimit) {
      logs.push(`手牌已满（上限 ${currentLimit}）：「${playerSkillByAsset.get(asset)?.name ?? asset}」被丢弃`);
      return;
    }
    const def = playerSkillByAsset.get(asset);
    hand.push({ asset, remainingTurns: def?.passive ? 2 : null, faceDown: false });
  };
  const pushOverLimit = (asset: string) => pushCard(asset, true);
  for (const g of playerGlasses) {
    const def = drinkByAsset.get(g.drinkAsset);
    if (!def) continue;
    // 1. reverse §5+§9（GetAdditionalSkillRandom 已逆向✅）：轮盘赌加权抽 —— 必抽一张（无百分比空门）；
    //    每多一张同名卡在手，权重 × HandCountDrawDecay^张数（DA 0.7，pow 底数 clamp [0.01,1]，A4 裁决为真）；
    //    totalWeight ≤ 0 时均匀随机兜底。
    if (def.additionalSkills.length > 0) {
      const entries = def.additionalSkills
        .filter((e) => playerSkillByAsset.get(e.skill))
        .map((e) => {
          const skill = playerSkillByAsset.get(e.skill)!;
          const baseWeight = Math.max(0, e.weight);
          // reverse §9：decay 缺失按 1.0（不衰减，native `if v0 >= 1.0: return weight`）
          const decayRaw = skill.handCountDrawDecay ?? 1;
          const decay = Math.max(0.01, Math.min(1, decayRaw));
          const dups = hand.filter((h) => h.asset === e.skill).length;
          const weight = dups === 0 ? baseWeight : baseWeight * Math.pow(decay, dups);
          return { skill: e.skill, weight };
        });
      if (entries.length > 0) {
        const totalWeight = entries.reduce((s, e) => s + e.weight, 0);
        let pick: string | null = null;
        if (totalWeight <= 0) {
          pick = entries[Math.floor(clampRoll(random) * entries.length)].skill; // 均匀随机兜底
        } else {
          let roll = clampRoll(random) * totalWeight;
          for (const e of entries) {
            roll -= e.weight;
            if (roll < 0) { pick = e.skill; break; }
          }
          pick = pick ?? entries[entries.length - 1].skill;
        }
        const beforeLen = hand.length;
        pushCard(pick, false);
        if (hand.length > beforeLen) {
          logs.push(`被动收集：喝下「${def.name}」获得「${playerSkillByAsset.get(pick)?.name ?? pick}」`);
        }
      }
    }
    // 2. AdditionalSpecialSkill 非空 → 必给，无概率（spec §2.6；同受手牌上限约束 —— reverse §10）
    if (def.additionalSpecialSkill && playerSkillByAsset.get(def.additionalSpecialSkill)) {
      const beforeLen = hand.length;
      pushCard(def.additionalSpecialSkill, false);
      if (hand.length > beforeLen) {
        logs.push(`特殊附带：获得「${playerSkillByAsset.get(def.additionalSpecialSkill)?.name ?? def.additionalSpecialSkill}」`);
      }
    }
  }
  // 3. DrawCardEffects（卡效果注入的抽卡，如碎杯破局/重置一饮附加查验）：全量加入后清空（spec §2.6 Array_Clear）
  //    同受手牌上限约束（reverse §10 静默丢弃）；TP 3选1/灵魂注入属 AllowOverLimit 路径不受影响
  for (const bonus of state.pendingTrick.pendingDrawBonuses) {
    for (let i = 0; i < bonus.count; i += 1) {
      if (clampRoll(random) * 100 < bonus.chance) {
        pushCard(bonus.asset, false);
        logs.push('附加抽卡：获得查验');
      }
    }
  }
  // spec §6 灵魂下一轮 DrawSkillItemCandidates
  for (const cand of state.nextRoundBuffs.drawSkillItemCandidates) {
    for (let i = 0; i < cand.count; i += 1) {
      pushOverLimit(cand.skill);
      logs.push('灵魂加持：获得候选卡');
    }
  }
  // spec §4 呕吐之吻：下次抽牌后手牌清空/仅剩查验
  if (state.pendingTrick.pukeyKissReplacements !== null) {
    hand = state.pendingTrick.pukeyKissReplacements.map((asset) => ({ asset, remainingTurns: null, faceDown: false }));
    logs.push(hand.length > 0 ? `呕吐之吻：手牌仅剩 ${hand.length} 张查验` : '呕吐之吻：手牌清空');
  }

  // 被动卡 2 回合消失（数据已证实 AutoRemoveRemainTurn=2）：本轮饮酒结算后计数衰减
  hand = agePassiveCards(hand);

  const log = [
    ...state.log,
    `Cheer：梵先饮 ${bartenderSum >= 0 ? '+' : ''}${bartenderSum} → ${bartenderAlcohol}/${state.bartenderLimit}；玩家后饮 ${playerSum >= 0 ? '+' : ''}${playerSum} → ${playerAlcohol}/${playerLimitFinal}`,
    ...(transfer > 0 ? [`呕吐之吻：${transfer} 醉意转移给梵`] : []),
    ...(playerLimitPenalty > 0 ? ['梵的祝福：玩家上限 -10'] : []),
    ...logs,
  ];

  const base: EngineState = {
    ...state,
    playerAlcohol,
    bartenderAlcohol,
    negaPulse,
    // reverse §20.1：本场饮酒量饱和累加（反向修正如冷静的 −8 不扣减已喝总量 —— 「飲んだ分」按增量正向累计，推断·低置信）
    battleAlcoholConsumed: Math.max(0, Math.min(2147483647, state.battleAlcoholConsumed + Math.max(0, playerSum))),
    playerLimitBase: Math.max(1, state.playerLimitBase - playerLimitPenalty),
    glasses,
    drinkDeck: deck,
    hand,
    tpTrack: state.tpTrack + tpGained,
    isFirstCheer: false, // 1stCheers 首杯已消费（spec §2.1）
    waitingOn: null,
    pendingTrick: {
      ...state.pendingTrick,
      pendingDrawBonuses: [], // spec §2.6 Array_Clear
      pukeyKissReplacements: null,
    },
    log,
  };

  // ---- spec §2.4 第 8 步：Busted 检查分派 —— 玩家爆优先判、双倒最内层（严格按字节码嵌套方向） ----
  if (playerBust) {
    // reverse §21 LP 消费场景之一（推断·中置信，native 消费点未证实）：「爆杯免败」——
    // 有残机时扣 1 LP 免除本场败北，醉意压回上限的半数以下继续战斗。
    // 依据：reverse §21「DecreaseLP 无脑减 1、LP>0 判定在调用方」+ 残机（ライフ）街机语义。
    // 双倒（梵同时爆杯）不免败 —— 免的是「玩家单方醉倒」，推断·低置信。
    if (!bartenderBust && state.lp > 0 && asm.lpRevivesOnBust) {
      const revived: EngineState = {
        ...base,
        lp: state.lp - 1,
        playerAlcohol: Math.max(0, Math.floor(playerLimitFinal / 2)),
        log: [...base.log, `爆杯！残机 -1（剩 ${state.lp - 1}）免除败北，醉意压回 ${Math.max(0, Math.floor(playerLimitFinal / 2))}`],
      };
      // 免败后走正常未分胜负流程（规则提案）
      if (revived.hand.length > handLimit(revived, asm)) {
        return { ...revived, phase: 'discardMode', discardReturnPhase: 'ruleProposal' };
      }
      return proposeRules({ ...revived, winner: null }, random);
    }
    // spec §6.5 END05：超醉（≥上限+10，推断·低置信阈值）败北 —— 楼梯摔死抽选资格标记
    const overkill = playerAlcohol >= playerLimitFinal + asm.overkillThreshold;
    if (bartenderBust) {
      // BustBoth：双倒平手
      return finishGame(base, 'draw', asm, overkill);
    }
    // BustPlayer：失败
    return finishGame(base, 'goddess', asm, overkill);
  }
  if (bartenderBust) {
    // reverse §20.1/§20.4：XP 结算 + 升级写值 —— 胜利必弹成长画面（CS 注释实证）。
    // XP = 本场饮酒量 1:1；跨级连升；六参数按表增量写入（含醉意基础上限与 LP）。
    const xp = settleBattleXP(base, true);
    const base2 = xp.state;
    // spec §2.10 BustBartender：胜利 + CalcVictoryCoinReward（§11-2 native 黑盒占位）+ 继续/离开选择
    const reward = victoryReward(base2, asm); // reverse §2：醉意取结算后值
    // 呕吐之吻转移爆杯判定：本回合玩家醉意增量被转移给梵且梵因此爆杯（CS_EVENT_GoddessFragment_00
    // 实证「ピューキーキスを使ったラウンドで勝つと、ファムが女神の欠片を吐き出す」）。
    // 严格口径：transfer>0 且梵爆杯（梵原本已爆的回合不算 —— 转移必须是致命一击，推断·中置信）。
    const kissFinish = transfer > 0 && state.pendingTrick.pukeyKiss;
    // 超醉胜利判定（EVE_080 依据，CS_EVENT_080_00 实证：LEVEL3 以降 overkill 胜利 → 梵闭门）：
    // 梵结算醉意 ≥ 上限+10（overkill 口径与终杯宣告对齐，推断·低置信阈值）
    const overkillWin = state.levelIndex >= 2 && bartenderAlcohol >= state.bartenderLimit + asm.overkillThreshold;
    let next: EngineState = {
      ...base2,
      coins: state.coins + reward,
      winner: 'player',
      levelWinCount: state.levelWinCount + 1,
      lastBattleLost: false,
      // CS_EVENT_080_00 实证 @SetFamInRoom true：超醉胜利后梵闭门不出
      // —— 探索中吧台凳不可坐、房门交互点出现（CS_Search_FamRoomDoor）。
      // 消除途径：房门「出来た」/ 一夜情翌晨谈（CS_EVENT_090_01 @SetFamInRoom false）。
      famInRoom: overkillWin ? true : state.famInRoom,
      searchMeta: overkillWin
        ? { ...state.searchMeta, overkillWins: state.searchMeta.overkillWins + 1 }
        : state.searchMeta,
      log: [...base2.log, `梵醉倒！胜利奖励 +${reward} 硬币（CalcVictoryCoinReward 占位）`,
        ...(overkillWin ? ['梵摇摇晃晃地躲进了自己的房间——房门从里面锁上了（@SetFamInRoom true，CS_EVENT_080_00 实证）'] : [])],
    };
    // 女神碎片吐出（CS_EVENT_GoddessFragment_00 实证链：呕吐 → 欠片落下 → 拾取 → 台座）。
    // 引擎层直接入 keyItems（拾取演出属 UI 层）；EVE_GoddessFragment 事件经触发器排队。
    if (kissFinish && !next.keyItems.includes(asm.goddessFragmentKey)) {
      next = {
        ...next,
        keyItems: [...next.keyItems, asm.goddessFragmentKey],
        fragmentJustSpat: true,
        log: [...next.log, '呕吐之吻终结：梵吐出了女神的碎片！（EVE_GoddessFragment 实证链）'],
      };
    }
    // LEVEL4 最终胜利 → 命运选择待决（CS_EVENT_230_00 实证：3 勝目のあと EVE_230→EVE_240→
    // グラスで運命を選ぶ → END_080 / END_090）。UI 在事件播完后调 fateChoice()。
    if (state.levelIndex === 3 && next.levelWinCount >= 3) {
      next = { ...next, fateChoicePending: true };
    }
    // 数据已证实（KeyItemsReturnedOnWin）：本关胜场达标后归还被没收的钥匙。
    // 只从 confiscatedKeys 恢复 —— 从未被没收（即从未拥有过）的钥匙不凭空发放。
    const curLevel = levels[state.levelIndex] ?? levels[0];
    for (const entry of curLevel.keyItemsReturnedOnWin) {
      if (next.levelWinCount >= entry.levelWinCount) {
        const returned = entry.keyItems.filter((k) => next.confiscatedKeys.includes(k) && !next.keyItems.includes(k));
        if (returned.length > 0) {
          next = {
            ...next,
            keyItems: [...next.keyItems, ...returned],
            confiscatedKeys: next.confiscatedKeys.filter((k) => !returned.includes(k)),
            log: [...next.log, `钥匙归还：${returned.join('、')}（本关胜利 ${next.levelWinCount} 场）`],
          };
        }
      }
    }
    // spec §2.8（A8 证实并精确化）：ChoiseSkillItem 检查 TotalTP==3 → 清零 + 免费 3 选 1 技能卡
    // 存疑点：字节码仅此一处检查，推测 TP 仅在胜利结算时结算（spec §2.8）
    if (next.tpTrack >= 3) {
      return {
        ...next,
        phase: 'tpCardChoice',
        tpTrack: 0,
        tpCardOptions: drawTpCardOptions(random),
        log: [...next.log, '梵诡 TP 满 3：免费 3 选 1 技能卡'],
      };
    }
    next = { ...next, phase: 'continueOrLeave' };
    // spec §2.6：手牌超限 → EnterDiscardMode 强制弃牌
    if (next.hand.length > handLimit(next, asm)) {
      next = { ...next, phase: 'discardMode', discardReturnPhase: 'continueOrLeave' };
    }
    return next;
  }

  // 未分胜负：进入规则提案（spec §2.7 SuggestChangeRules —— DrawCard 已是被动收集，无主动抽牌阶段）
  let next: EngineState = { ...base, winner: null };
  if (next.hand.length > handLimit(next, asm)) {
    // spec §2.6 手牌超限：先强制弃牌，再回到规则提案
    return { ...next, phase: 'discardMode', discardReturnPhase: 'ruleProposal' };
  }
  return proposeRules(next, random);
}

/** 被动卡回合衰减：remainingTurns-1，归零消失（spec §4，数据 AutoRemoveRemainTurn=2） */
export function agePassiveCards(hand: HandCard[]): HandCard[] {
  return hand
    .map((h) => (h.remainingTurns !== null ? { ...h, remainingTurns: h.remainingTurns - 1 } : h))
    .filter((h) => h.remainingTurns === null || h.remainingTurns > 0);
}

/** reverse §2（CalcVictoryCoinReward 已逆向✅，A16 正式证伪）：
 *  胜利硬币 = floor(coinMult × (双方醉意和 + min(5, X)))，再 clamp int32。
 *  🟡 X 语义未定（native [+0x2d0][+0xd0]，疑为剩余回合/连击类计数；对象缺失兜底 5、上限 5）
 *  —— 保守按 native 兜底 5 实现（asm.victoryBonusDefault）。
 *  🟡 coinMult 为通用费用乘区（finite_or_1），无双倍规则叠加证据；
 *  灵魂 coinGainedMultiplier 属本引擎灵魂层修饰，叠乘保留。 */
export function victoryReward(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const x = Math.min(asm.victoryBonusCap, asm.victoryBonusDefault);
  // reverse §2：双方醉意读取的是结算后 DrinkerStatus[+0x124] —— 调用方须传结算后状态
  const total = (state.playerAlcohol + state.bartenderAlcohol) * asm.coinMult1 + x * asm.coinMult1;
  const floored = Math.max(0, Math.floor(total));
  return Math.round(floored * state.nextRoundBuffs.coinGainedMultiplier);
}

/** spec §2.8（A15 证实 3 候选）：TP 免费 3 选 1 的候选抽取 —— 加权在 native，占位按 randomDrawRate 加权取 3 张不重复主动卡 */
export function drawTpCardOptions(random: RandomFn = Math.random): string[] {
  const pool = playerSkills
    .filter((s) => !s.passive && s.randomDrawRate > 0)
    .map((s) => ({ asset: s.asset, weight: s.randomDrawRate }));
  const options: string[] = [];
  const rest = [...pool];
  while (options.length < 3 && rest.length > 0) {
    const picked = pickWeighted(rest, random);
    options.push(picked.asset);
    rest.splice(rest.findIndex((p) => p.asset === picked.asset), 1);
  }
  return options;
}

/** spec §2.8：TP 满 3 免费 3 选 1 —— 选定后加入手牌，随后进入继续/离开选择 */
export function chooseTpCard(state: EngineState, index: number, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'tpCardChoice') return state;
  const asset = state.tpCardOptions[index];
  if (!asset) return state;
  const def = playerSkillByAsset.get(asset);
  let next: EngineState = {
    ...state,
    hand: [...state.hand, { asset, remainingTurns: def?.passive ? 2 : null, faceDown: false }],
    tpCardOptions: [],
    phase: 'continueOrLeave',
    log: [...state.log, `梵诡选卡：获得「${def?.name ?? asset}」`],
  };
  if (next.hand.length > handLimit(next, asm)) {
    next = { ...next, phase: 'discardMode', discardReturnPhase: 'continueOrLeave' };
  }
  return next;
}

/**
 * spec §2.6（字节码裁决）：手牌超限强制弃牌 —— EnterDiscardMode 等待 OnDiscardConfirmed。
 * 玩家手动弃牌弃到上限内；上限 = 等级表+加成（reverse §10 已裁决）。
 */
export function discardCards(state: EngineState, indexes: number[], asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'discardMode') return state;
  const unique = [...new Set(indexes)].filter((i) => i >= 0 && i < state.hand.length);
  if (unique.length === 0) return state;
  const hand = state.hand.filter((_, i) => !unique.includes(i));
  const next: EngineState = {
    ...state,
    hand,
    log: [...state.log, `弃牌：弃掉 ${unique.length} 张`],
  };
  if (hand.length <= handLimit(next, asm)) {
    // 弃到上限内 → 回到原流程（ruleProposal 时重新生成提案）
    const returnPhase = next.discardReturnPhase ?? 'ruleProposal';
    if (returnPhase === 'ruleProposal') {
      return proposeRules({ ...next, discardReturnPhase: null });
    }
    return { ...next, phase: returnPhase, discardReturnPhase: null };
  }
  return next;
}

function finishGame(state: EngineState, winner: 'goddess' | 'draw', asm: Assumptions, overkill = false): EngineState {
  // reverse §20.1：败北/平手也结算 XP 与升级写值 —— native AddBattleXP 与胜负无关是纯累加（实证），
  // 败北侧走 ApplyGameOverGrowth（❌ 内部未展开，reverse §25）；CS 注释「败北不弹成长画面」
  // 仅指画面 —— 本实现：XP 照加、参数照升，growthReport 不弹（推断·中置信，任务裁决口径）。
  const withXP = winner === 'goddess' || winner === 'draw' ? settleBattleXP(state, false).state : state;
  // spec §8 + (A18): 结局解锁点沿用原型
  const ending = winner === 'draw' ? asm.a18_endingDraw : asm.a18_endingLose;
  const endings = withXP.unlockedEndings.includes(ending) ? withXP.unlockedEndings : [...withXP.unlockedEndings, ending];
  return {
    ...withXP,
    phase: 'gameOver',
    winner,
    // spec §2.9：玩家失败 —— 标记以在再战时为梵保留 trunc(×0.1) 醉意
    lastBattleLost: winner === 'goddess' ? true : withXP.lastBattleLost,
    // spec §6.5 END05：超醉败北资格（overkill 时累计，仅败北计数——平手不计入超醉败北，推断）
    lastDefeatWasOverkill: winner === 'goddess' && overkill,
    searchMeta: winner === 'goddess' && overkill
      ? { ...withXP.searchMeta, overkillDefeats: withXP.searchMeta.overkillDefeats + 1 }
      : withXP.searchMeta,
    unlockedEndings: endings,
    log: [...withXP.log, winner === 'draw' ? '双双醉倒，平手' : `玩家醉倒，失败${winner === 'goddess' && overkill ? '（超醉 overkill）' : ''}`],
  };
}

// ---------- spec §2.7 女神规则提案（字节码裁决：A5 证伪，Accept/付费 Change 两键） ----------

/** reverse §15（GetFamRuleChangeCost 已逆向✅🟡）：换规则费用 =
 *  floor(当前提案条目自带 ChangeCost × coinMult1 × coinMult2)。
 *  DA 实测：单规则 50-300，combo 140-350 —— 不是统一常数。
 *  🟡 "换的次数越多越贵"递增细则未完全确认（[+0x678] 计数参与但乘法结构 🟡）
 *  —— 保守实现仅条目价 × 乘区，不加次数递增。
 *  双规则提案取两者 max（🟡 实现补充：native 对组合按 combo 条目价，此处无双规则条目时兜底）。 */
export function famRuleChangeCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const level = levels[state.levelIndex] ?? levels[0];
  let entryCost: number | null = null;
  if (state.proposedRules.length >= 2) {
    // 组合提案：查 combo 条目 ChangeCost
    const [a, b] = state.proposedRules;
    const combo = level.famSkillCombos.find((c) =>
      (c.skillA === a && c.skillB === b) || (c.skillA === b && c.skillB === a));
    if (combo) entryCost = combo.changeCost;
  }
  if (entryCost === null) {
    const costs = state.proposedRules
      .map((r) => level.famSkillItems.find((e) => e.skill === r)?.changeCost)
      .filter((c): c is number => typeof c === 'number');
    entryCost = costs.length > 0 ? Math.max(...costs) : asm.famRuleChangeFallbackCost;
  }
  return Math.max(0, Math.floor(entryCost * finiteOrOne(asm.coinMult1) * finiteOrOne(asm.coinMult2)));
}

/**
 * reverse §13（SelectRandomFamSkillItem + 连携 已逆向✅🟡）：
 * 1. 候选权重 = entryWeight × scalingMult（FamAlcoholHalfDouble → 梵醉意过半权重 ×2）
 *    —— 醉意百分比门槛检查（ruleAvail）的 [+0x150] 归属 🟡 未确认，保守不做门槛过滤
 * 2. 连携判定：P(combo) = FamSkillComboBaseChance(L2=0.4) × 梵醉意比例，
 *    与 [0,1) 均匀随机比较；触发 → 从 combos 加权抽（组合整体成提案）；
 *    未触发 → 单规则轮盘赌
 * 每轮 Cheer 后自动提案（状态链 DrawCard → SuggestChangeRules）。
 */
export function proposeRules(state: EngineState, random: RandomFn = Math.random): EngineState {
  const level = levels[state.levelIndex] ?? levels[0];
  const entries = level.famSkillItems.filter((e) => famRuleByAsset.get(e.skill));
  if (entries.length === 0) {
    return { ...state, phase: 'ruleProposal', proposedRules: [], proposedChangeCost: 0 };
  }

  // reverse §13：scalingMult —— HalfDouble 且梵醉意*2 ≥ 上限 → 权重 ×2
  const halfDrunk = state.bartenderAlcohol * 2 >= state.bartenderLimit;
  const scaled = entries.map((e) => ({
    ...e,
    weight: Math.max(0, e.weight) * (e.weightScaling === 'FamAlcoholHalfDouble' && halfDrunk ? 2 : 1),
  }));

  let rules: string[];
  // reverse §13：连携概率 = 基础率 × 梵醉意比例（clamp01）
  const comboChance = Math.min(1, Math.max(0, level.famSkillComboBaseChance ?? 0));
  const drunkRatio = state.bartenderLimit > 0
    ? Math.min(1, Math.max(0, state.bartenderAlcohol / state.bartenderLimit))
    : 0;
  const combos = level.famSkillCombos.filter((c) => !c.randomPair && c.skillA && c.skillB
    && famRuleByAsset.get(c.skillA!) && famRuleByAsset.get(c.skillB!));
  if (comboChance * drunkRatio > clampRoll(random) && combos.length > 0) {
    const combo = pickWeighted(combos.map((c) => ({ ...c, weight: c.weight })), random);
    rules = [combo.skillA!, combo.skillB!];
  } else {
    rules = [pickWeighted(scaled, random).skill];
  }

  const proposed: EngineState = {
    ...state,
    phase: 'ruleProposal',
    proposedRules: rules,
    log: [...state.log, `女神提案规则：${rules.map((r) => famRuleByAsset.get(r)?.name ?? r).join(' + ')}`],
  };
  return { ...proposed, proposedChangeCost: famRuleChangeCost(proposed) };
}

/** spec §2.7（字节码裁决）：Accept —— 只有 Accept 路径有 ApplyFamSkill。
 *  修饰作用于下一轮（A12 持续一轮仍未定，占位） */
export function acceptRuleProposal(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'ruleProposal') return state;
  return startRound({ ...state, modifiers: compileModifiers(state.proposedRules) }, random, asm);
}

/**
 * spec §2.7（字节码裁决，A5 证伪）：Change —— 没有免费拒绝路径，只有付费更换。
 *  PayFamRuleChangeCost() 扣硬币（native §11-6，占位 famRuleChangeCost）→ 重新提案；
 *  钱不够（GetCoin() < GetFamRuleChangeCost()）禁按 —— 返回原状态+日志。
 */
export function changeRuleProposal(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'ruleProposal') return state;
  const cost = famRuleChangeCost(state, asm);
  if (state.coins < cost) {
    return { ...state, log: [...state.log, `换规则失败：硬币不足（需 ${cost}）`] };
  }
  const paid: EngineState = {
    ...state,
    coins: state.coins - cost,
    famRuleChangeCount: state.famRuleChangeCount + 1,
    log: [...state.log, `付费更换规则 -${cost} 硬币`],
  };
  return proposeRules(paid, random);
}

// ---------- 下一轮开始 ----------

/**
 * spec §2 循环回到 PlayDrinkToBoard：
 * - 补杯（A7 pattern 补 3 杯一批）
 * - 应用本轮规则修饰（A12 持续一轮）：Bottle 已在 candidatePool、Card 族即时处理手牌
 * - 阿斯塔龙舌兰：梵醉意减半
 * - 清理 pendingTrick 与灵魂下一轮一次性 buff
 */
export function startRound(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  const mods = state.modifiers;
  let next: EngineState = { ...state, winner: null };

  // spec §5 阿斯塔龙舌兰：梵的醉意减半（接受规则时结算一次）
  if (mods.activeRules.some((r) => famRuleByAsset.get(r)?.abilityClasses.some((a) => a.includes('Astakila')))) {
    next = { ...next, bartenderAlcohol: Math.floor(next.bartenderAlcohol / 2), log: [...next.log, '阿斯塔龙舌兰：梵醉意减半'] };
  }

  // spec §5 Card 族即时手牌效果
  let hand = [...next.hand];
  if (mods.activeRules.some((r) => famRuleByAsset.get(r)?.abilityClasses.some((a) => a.includes('ChangeAllTricksRandom')))) {
    // 混沌诡计：全手牌随机化（恶魔之肝/烂醉除外）
    const pool = playerSkills.filter((s) => !s.passive);
    hand = hand.map((h) => {
      const def = playerSkillByAsset.get(h.asset);
      if (!def || def.passive) return h;
      return { ...h, asset: pickRandom(pool, random).asset };
    });
    next = { ...next, log: [...next.log, '混沌诡计：手牌全部随机化'] };
  }
  if (mods.activeRules.some((r) => famRuleByAsset.get(r)?.abilityClasses.some((a) => a.includes('Hangover')))) {
    // 宿醉：随机手牌变烂醉（实现补充假设：随机 1 张主动卡 → 烂醉 Lv.1）
    const actives = hand.map((h, i) => ({ h, i })).filter(({ h }) => playerSkillByAsset.get(h.asset)?.passive !== true);
    if (actives.length > 0) {
      const victim = pickRandom(actives, random);
      hand[victim.i] = { asset: 'DA_SkillItemV2_0201', remainingTurns: 2, faceDown: false };
      next = { ...next, log: [...next.log, '宿醉：一张手牌变为烂醉'] };
    }
  }
  if (mods.blindShuffle) {
    // 障眼洗牌：背面朝上并随机排列
    hand = shuffleInPlace(hand.map((h) => ({ ...h, faceDown: true })), random);
    next = { ...next, log: [...next.log, '障眼洗牌：手牌背面朝上'] };
  } else {
    hand = hand.map((h) => ({ ...h, faceDown: false }));
  }
  // 禁止：随机手牌禁用（实现补充假设：禁用一半，至少 1 张）
  if (mods.sealedHandIndexes.includes(-1) || mods.sealedHandIndexes.length > 0) {
    const ruleActive = mods.activeRules.some((r) => famRuleByAsset.get(r)?.abilityClasses.some((a) => a.includes('SealRandomTricks')));
    if (ruleActive && hand.length > 0) {
      const count = Math.max(1, Math.floor(hand.length / 2));
      const idxs = hand.map((_, i) => i);
      shuffleInPlace(idxs, random);
      next = { ...next, modifiers: { ...next.modifiers, sealedHandIndexes: idxs.slice(0, count) }, log: [...next.log, `禁止：${count} 张手牌被禁用`] };
    } else {
      next = { ...next, modifiers: { ...next.modifiers, sealedHandIndexes: [] } };
    }
  }
  // 限制：随机锁定一种卡
  if (next.modifiers.lockedTrickType === '__pending__') {
    const distinct = [...new Set(hand.filter((h) => playerSkillByAsset.get(h.asset)?.passive !== true).map((h) => h.asset))];
    const locked = distinct.length > 0 ? pickRandom(distinct, random) : null;
    next = { ...next, modifiers: { ...next.modifiers, lockedTrickType: locked }, log: [...next.log, locked ? `限制：只能使用「${playerSkillByAsset.get(locked)?.name ?? locked}」` : '限制：无可用卡'] };
  }

  // spec §2.5（字节码裁决）：补满 3 杯一批 —— 空位从牌堆顶补
  const refilled = refillGlasses(next.glasses, next.drinkDeck, next.unlockedDrinks, mods, random, asm);

  return {
    ...next,
    phase: 'playDrinkToBoard',
    turnCount: next.turnCount + 1,
    glasses: refilled.glasses,
    drinkDeck: refilled.deck,
    hand,
    playerGlassIds: [],
    bartenderGlassIds: [],
    proposedRules: [],
    proposedChangeCost: 0,
    pendingTrick: {
      doubleDrink: false,
      doubleDrinkHalveChance: 0,
      madnessBell: false,
      skipPlayerSelect: false,
      pukeyKiss: false,
      pukeyKissReplacements: null,
      pendingDrawBonuses: [],
    },
    // spec §6: NextRoundEffect 仅限下一轮 —— 生效后清空
    nextRoundBuffs: emptyNextRoundBuffs(),
  };
}

// ---------- spec §2.10/§8: 胜利后继续/离开 ----------

/** 开启一场新战斗（连战/下一轮/再战共用）：重掷骰子（spec §2.1）、1stCheers 复位、
 *  玩家醉意每场清零（spec §2.9 数据证实 SetCurrentAlcohol(0)）、重建牌堆上 3 杯 */
function openBattle(
  state: EngineState,
  levelIndex: number,
  roundIndex: number,
  bartenderAlcohol: number,
  random: RandomFn,
  asm: Assumptions,
  logMsg: string,
): EngineState {
  const diceRoll = rollDice(random);
  const roundStarter: 'player' | 'bartender' = diceRoll >= 4 ? 'player' : 'bartender';
  const mods = emptyModifiers();
  let deck = buildDeck(state.unlockedDrinks, mods, random, asm);
  const dealt = dealTable(deck, state.unlockedDrinks, mods, random, asm);
  deck = dealt.deck;

  // 数据已证实（KeyItemsLostOnLevelStart）：进入新关卡首场没收该关列出的钥匙，记入 confiscatedKeys 待归还。
  // 该关胜场计数同步归零 —— KeyItemsReturnedOnWin 的 LevelWinCount 是本关门槛（L3 需 3 胜才还钥匙，
  // 若跨关累计则未进门已达标，语义不成立）。
  const levelChanged = levelIndex !== state.levelIndex;
  let keyItems = state.keyItems;
  let confiscatedKeys = state.confiscatedKeys;
  let levelWinCount = state.levelWinCount;
  const confiscateLogs: string[] = [];
  if (levelChanged) {
    levelWinCount = 0;
    const lostKeys = (levels[levelIndex] ?? levels[0]).keyItemsLostOnLevelStart;
    const confiscatedNow = lostKeys.filter((k) => keyItems.includes(k));
    if (confiscatedNow.length > 0) {
      keyItems = keyItems.filter((k) => !lostKeys.includes(k));
      confiscatedKeys = [...confiscatedKeys, ...confiscatedNow];
      confiscateLogs.push(`钥匙被没收：${confiscatedNow.join('、')}`);
    }
  }

  // 「一杯つきあってよ」预约消费（CS_Search_BarDrink 注释实证：
  // @UseBarDrink で予約し CS_Battle_Start の @ApplyBattleStartBonus で入れる ——
  // 双方醉意 1・提案ゲージ 1 开局。预约存在时覆盖清零语义；量表本体未建模，
  // 仅以日志呈现（标注：提案ゲージ消费语义未还原，native 黑盒）。
  const reservation = state.barDrinkReserved;
  const reservationLog = reservation
    ? `一杯つきあってよ 生效：双方开局醉意 ${reservation.playerAlcohol}、提案ゲージ ${reservation.ruleProposalGauge}（CS_Search_BarDrink 实证）`
    : null;

  return {
    ...state,
    phase: 'playDrinkToBoard',
    levelIndex,
    roundIndex,
    keyItems,
    confiscatedKeys,
    levelWinCount,
    turnCount: 1,
    playerAlcohol: reservation ? reservation.playerAlcohol : 0, // spec §2.9：玩家醉意每场清零（字节码证实）；BarDrink 预约时由 @ApplyBattleStartBonus 覆盖为 1（CS 实证）
    bartenderAlcohol: reservation ? Math.max(bartenderAlcohol, reservation.bartenderAlcohol) : bartenderAlcohol,
    barDrinkReserved: null,
    bartenderLimit: computeBartenderLimit(levelIndex, roundIndex, state.difficulty),
    modifiers: mods,
    glasses: dealt.glasses,
    drinkDeck: deck,
    playerGlassIds: [],
    bartenderGlassIds: [],
    proposedRules: [],
    proposedChangeCost: 0,
    diceRoll,
    roundStarter,
    isFirstCheer: true,
    waitingOn: null,
    rerollCount: 0,
    famRuleChangeCount: 0,
    // reverse §4：诡计税计数随每场重置（🟡 native count 归属回合/场次未定，保守按场）
    trickUseCount: 0,
    playerLevel: state.playerLevel, // 玩家等级跨场保留（reverse §20：成长属 meta 层持久）
    totalXP: state.totalXP,
    battleAlcoholConsumed: 0, // reverse §20.1 +0x258：本场饮酒量每场清零
    lp: state.lp, // reverse §21：残机跨场保留（ResetLP 回满点不在 openBattle —— 🟡 未展开，保守不重置）
    trickUseCounts: {}, // reverse §23 trick[+0xac]：per-trick 使用计数随每场重置（「1 試合で 3 回」实证）
    selfDestructPending: false,
    growthReport: null,
    growthReportPending: false,
    tpCardOptions: [],
    discardReturnPhase: null,
    pendingTrick: {
      doubleDrink: false,
      doubleDrinkHalveChance: 0,
      madnessBell: false,
      skipPlayerSelect: false,
      pukeyKiss: false,
      pukeyKissReplacements: null,
      pendingDrawBonuses: [],
    },
    winner: null,
    // 每场重置：自灭计数/碎片吐出瞬时标记（跨场保留的 hellgate/fate/recall 待决不清 —— 它们是探索态标志）
    // 一夜情瞬时演出标志同属每场清零（oneNightJustNow/lustSoulJustLiberated/lussuriaJustReached
    // 是事件触发器输入的一次性快照；morningTalkPending 为探索态待决，跨场保留与 hellgate 同口径）
    cooldownUseCount: 0,
    fragmentJustSpat: false,
    oneNightJustNow: false,
    lustSoulJustLiberated: false,
    lussuriaJustReached: false,
    log: [...state.log, logMsg, ...confiscateLogs, ...(reservationLog ? [reservationLog] : []), `ダイスの目：${diceRoll}（${roundStarter === 'player' ? '玩家' : '梵'}先手）`],
  };
}

/** spec §2.10 BustBartender：继续喝（OnSelectDrinkCoutinue，Ending ID 6）——
 *  梵醉意清零（spec §2.9 胜利语义 SetCurrentAlcohol(0)），玩家醉意随新战斗清零 */
export function chooseContinue(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'continueOrLeave') return state;
  const isFinalRound = state.roundIndex >= (levels[state.levelIndex]?.rounds.length ?? 1) - 1;
  const nextRoundIndex = isFinalRound ? state.roundIndex : state.roundIndex + 1; // 无尽/同轮重战占位（实现补充假设）
  return openBattle(state, state.levelIndex, nextRoundIndex, 0, random, asm,
    `选择继续喝：梵醉意清零，以新上限 ${computeBartenderLimit(state.levelIndex, nextRoundIndex, state.difficulty)} 重新入局`);
}

/** spec §2.10 BustBartender：离开酒吧（OnSelectGoOutBar，Ending ID 5）——
 *  探索模式开启（默认）时进入探索（spec §6.5，原作结构：战斗→探索→契约在探索中进行）；
 *  关闭时走旧版灵魂酒吧（降级/调试路径，保持向后兼容）。 */
export function chooseLeave(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'continueOrLeave') return state;
  if (asm.searchModeEnabled) {
    return enterSearch(state, 'Win', random, asm);
  }
  const offers = drawSoulOffers(state, 'Win', random, asm);
  return {
    ...state,
    phase: 'soulBar',
    soulOffers: offers,
    log: [...state.log, '离开酒吧，进入灵魂酒吧'],
  };
}

/**
 * spec §2.9（字节码裁决）：失败后再战 —— DecreseFamAlcohol()：
 * 梵保留 trunc(AlcoholCurrent × 0.1) 醉意（玩家失败后梵大幅醒酒），玩家醉意清零。
 * DecreaseLP 扣命属 meta 层，未实现。
 *
 * spec §6.5：探索模式开启（默认）时，败北后不直接再战 —— 进入败北探索
 * （CS_Search_StartFromLose，厕所侧出生），再战从探索内吧台门/凳子发起；
 * 旧版立即再战保留为降级路径（asm.searchModeEnabled = false）。
 */
export function retryAfterDefeat(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'gameOver' || state.winner !== 'goddess') return state;
  if (asm.searchModeEnabled) {
    return enterSearch(state, 'Lose', random, asm);
  }
  // reverse §21 LP 消费（推断·低置信，asm.lpCostsRetry）：再战扣 1 残机；耗尽则不可再战（终局）。
  // reverse §21 实证「LP>0 判定在调用方」—— 调用方即此。
  if (asm.lpCostsRetry && state.lp <= 0) {
    return { ...state, log: [...state.log, '残机耗尽——无法再战（终局）'] };
  }
  const withCost = asm.lpCostsRetry ? decreaseLP(state) : state;
  const carried = Math.trunc(withCost.bartenderAlcohol * 0.1);
  const next = openBattle(withCost, withCost.levelIndex, withCost.roundIndex, carried, random, asm,
    `失败再战：梵保留 ${carried} 醉意（trunc ×0.1）${asm.lpCostsRetry ? `，残机 -1（剩 ${withCost.lp}）` : ''}`);
  return { ...next, lastBattleLost: false };
}

// ---------- spec §6: 灵魂系统 ----------

/** spec §6 AppearCondition 过滤：等级/胜场/前置灵魂/特殊酒解锁数门槛 */
export function soulAvailable(soulAsset: string, state: EngineState): boolean {
  const soul = soulByAsset.get(soulAsset);
  if (!soul) return false;
  const c = soul.appearCondition;
  if (state.ownedSouls.includes(soulAsset)) return false;
  if (c.requiredSoulIDs && !c.requiredSoulIDs.every((id) => state.ownedSouls.some((a) => soulByAsset.get(a)?.id === id))) return false;
  if (typeof c.minGameLevel === 'number' && state.levelIndex + 1 < c.minGameLevel) return false;
  if (c.allowedGameLevels && !c.allowedGameLevels.includes(state.levelIndex + 1)) return false;
  if (typeof c.requiredLevelWinCount === 'number' && state.levelWinCount < c.requiredLevelWinCount) return false;
  if (typeof c.requiredUnlockedSpecialDrinkCount === 'number') {
    const specialCount = state.unlockedDrinks.filter((a) => drinkByAsset.get(a)?.isSpecial).length;
    if (specialCount < c.requiredUnlockedSpecialDrinkCount) return false;
  }
  // 色欲之魂解放门（CS_EVENT_090_00 实证：「解放すると、セーブデータを初期化するまで
  // 探索に色欲の魂が出る（DA_Soul_*_Lust01〜05 の出現条件「前提となる解放 ID」= LustSoul）」）。
  // 数据侧 Lust 灵魂的「解放 ID 前置」字段在解析管道中为空（未登记/未提取 —— 缺失标注），
  // 按 CS 一手注释在引擎层实现此门：asset 含 _Lust 的灵魂在 lustSoulLiberated 之前不出现。
  if (soulAsset.includes('_Lust') && !state.searchMeta.lustSoulLiberated) return false;
  return true;
}

/** spec §6 (A15): 获胜后灵魂酒吧 3 候选，按 drawWeight 加权，符合条件过滤，bGuaranteedWhenAvailable 必出现。
 *  reverse §25 灵魂种类（SoulVariety 7→13 数据已证实）：候选池按等级表种类数截断
 *  （消费点推断·低置信 —— 「种类」读作出场魂池广度；截断序按语义目录 id 序，确定性）。 */
export function drawSoulOffers(state: EngineState, appearOn: 'Win' | 'Lose', random: RandomFn, asm: Assumptions = ASSUMPTIONS): string[] {
  const variety = soulVarietyForLevel(state.playerLevel);
  const pool0 = souls.filter((s) => soulAvailable(s.asset, state)
    && (s.appearOn === null || s.appearOn === appearOn));
  // 已持有数不计入种类配额？—— 推断·低置信：种类=可出现种类总数，已持有已被 soulAvailable 排除，池截断即可
  const capped = pool0.slice(0, Math.max(1, variety));
  const eligible = capped.length > 0 ? capped : pool0;
  const guaranteed = eligible.filter((s) => s.guaranteedWhenAvailable).map((s) => s.asset);
  const offers = [...guaranteed];
  const pool = eligible.filter((s) => !s.guaranteedWhenAvailable).map((s) => ({
    asset: s.asset,
    weight: s.drawWeight ?? asm.a15_soulDefaultWeight,
  }));
  while (offers.length < asm.a15_soulOfferCount && pool.length > 0) {
    const picked = pickWeighted(pool.filter((p) => !offers.includes(p.asset)), random);
    if (!picked) break;
    offers.push(picked.asset);
    const idx = pool.findIndex((p) => p.asset === picked.asset);
    if (idx >= 0) pool.splice(idx, 1);
  }
  return offers.slice(0, asm.a15_soulOfferCount);
}

/** spec §6: 契约效果应用（阶段无关的纯效果层 —— 灵魂酒吧与探索模式共用）。
 *  AcquireEffect 即得 + PassiveEffect 常驻 + NextRoundEffect 下一轮。
 *  调用方负责前置校验（候选/硬币）。 */
export function applySoulContract(state: EngineState, soulAsset: string): EngineState {
  const soul = soulByAsset.get(soulAsset);
  if (!soul) return state;

  let next: EngineState = {
    ...state,
    coins: state.coins - soul.requiredCoin,
    ownedSouls: [...state.ownedSouls, soulAsset],
    log: [...state.log, `契约灵魂「${soul.name}」`],
  };

  // AcquireEffect（spec §6 契约即得）
  for (const key of soul.acquireEffect.grantKeyItems ?? []) {
    if (!next.keyItems.includes(key)) next = { ...next, keyItems: [...next.keyItems, key] };
  }
  for (const skillAsset of soul.acquireEffect.rankUpSkillItems ?? []) {
    const to = soul.acquireEffect.rankUpTo ?? 1;
    next = { ...next, skillRankUps: { ...next.skillRankUps, [skillAsset]: Math.max(next.skillRankUps[skillAsset] ?? 0, to) } };
  }
  for (const drink of soul.acquireEffect.unlockDrinks ?? []) {
    if (!next.unlockedDrinks.includes(drink)) next = { ...next, unlockedDrinks: [...next.unlockedDrinks, drink] };
  }

  // NextRoundEffect（spec §6 仅下一轮，A14 加法叠加）
  const ne = soul.nextRoundEffect;
  const buffs = { ...next.nextRoundBuffs };
  buffs.requiredAlcoholOffset += ne.requiredAlcoholOffset ?? 0;
  buffs.alcoholMaxBonus += ne.alcoholMaxBonus ?? 0;
  buffs.freeChangeCountBonus += ne.freeChangeCountBonus ?? 0;
  if (ne.coinGainedMultiplier) buffs.coinGainedMultiplier *= ne.coinGainedMultiplier;
  if (ne.drawSkillItemCandidates) {
    for (const c of ne.drawSkillItemCandidates) {
      buffs.drawSkillItemCandidates = [
        ...buffs.drawSkillItemCandidates,
        { skill: c.skill, weight: c.weight, count: ne.drawSkillItemCount ?? 1 },
      ];
    }
  }
  if (ne.specialDrinkRateBoosts) {
    buffs.specialDrinkRateBoosts = [...buffs.specialDrinkRateBoosts, ...ne.specialDrinkRateBoosts];
  }
  next = { ...next, nextRoundBuffs: buffs };
  return next;
}

/** spec §6: 灵魂酒吧契约入口 —— 校验候选与硬币后走共用效果层 */
export function contractSoul(state: EngineState, soulAsset: string): EngineState {
  if (state.phase !== 'soulBar' || !state.soulOffers.includes(soulAsset)) return state;
  const soul = soulByAsset.get(soulAsset);
  if (!soul || state.coins < soul.requiredCoin) return state;
  // reverse §25 灵魂容量（SoulCapacity 3→7 数据已证实）：持有数达容量不可再契约
  // （消费点推断·中置信 —— 「容量」最直接的读法即持有上限；native 未见直接证据）
  if (state.ownedSouls.length >= soulCapacityForLevel(state.playerLevel)) {
    return { ...state, log: [...state.log, `灵魂容量已满（${soulCapacityForLevel(state.playerLevel)}），无法契约`] };
  }
  const contracted = applySoulContract(state, soulAsset);
  return { ...contracted, soulOffers: state.soulOffers.filter((a) => a !== soulAsset) };
}

/** spec §1/§2.10: 战斗后推进到下一局（探索模式与灵魂酒吧共用的关卡推进逻辑）。
 *  已是最后关卡则直接返回 victory 状态（spec §8/A18）。 */
export function advanceToNextBattle(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  const level = levels[state.levelIndex] ?? levels[0];
  const isFinalRoundOfLevel = state.roundIndex >= level.rounds.length - 1;

  let nextLevelIndex = state.levelIndex;
  let nextRoundIndex = state.roundIndex + 1;
  if (isFinalRoundOfLevel) {
    // spec §1 晋级条件：钥匙/批准/胜场（数据已证实）
    const nextLevel = levels[state.levelIndex + 1];
    if (nextLevel) {
      const hasKeys = nextLevel.advanceKeyItems.every((k) => state.keyItems.includes(k));
      const scriptOk = true; // 实现注：脚本批准属剧情层（bRequireScriptApproval 如 L3），引擎默认放行，剧情层自行把关
      const winCountOk = nextLevel.requiredLevelWinCount === null || state.levelWinCount >= nextLevel.requiredLevelWinCount;
      if (hasKeys && scriptOk && winCountOk) {
        nextLevelIndex = state.levelIndex + 1;
        nextRoundIndex = 0;
      } else {
        nextRoundIndex = state.roundIndex; // 条件不足：重战本轮（实现补充假设）
      }
    } else {
      // 已是最后关卡（L5 无尽 99 连胜挑战）：通关胜利（spec §8 / A18）。
      // CS_EVENT_CHALLENGE_100_00 实证：「LEVEL5 の最終勝利 → END_100 A TOAST TO HELL」
      // —— L5 的第 99 胜本身就是终局，原作无 99 胜后无限循环的证据（無尽収场侦察结论，
      // 见 docs/剧情事件侦察.md §6）。END_100 与难度无关（原作 99 连胜即 HARD 挑战本体的完成）。
      const endings = [...state.unlockedEndings];
      if (!endings.includes(asm.a18_endingWinHard)) endings.push(asm.a18_endingWinHard);
      return { ...state, phase: 'victory', winner: 'player', unlockedEndings: endings, log: [...state.log, '99 连胜达成——END_100 A TOAST TO HELL！'] };
    }
  }

  return openBattle(state, nextLevelIndex, nextRoundIndex, 0, random, asm,
    `进入关卡 ${nextLevelIndex + 1} 第 ${nextRoundIndex + 1} 轮`);
}

/** 灵魂酒吧离开：推进关卡（spec §1 晋级条件检查，数据已证实） */
export function leaveSoulBar(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'soulBar') return state;
  return advanceToNextBattle(state, random, asm);
}

// ---------- 结局分流分支点（CS 脚本实证链；详细触发映射见 docs/剧情事件侦察.md） ----------

/** 诅咒之魂Ⅰ~Ⅲ集齐判定（END03 分流条件 —— CS_EVENT_END02_00 IF HasEscapeSpecialSoul 实证） */
export function hasAllCursedSouls(state: EngineState, asm: Assumptions = ASSUMPTIONS): boolean {
  return asm.cursedSoulAssets.every((a) => state.ownedSouls.includes(a));
}

/** 内部：到达结局的公共结算 —— gameOver 形式收尾（原作：@ShowEnding → 成長画面で終了、
 *  结局后从成长画面重开，本移植走重开流程）。结局事件播放在 UI 层（触发器排队）。 */
function reachEnding(state: EngineState, endingId: string, logMsg: string): EngineState {
  const endings = state.unlockedEndings.includes(endingId) ? state.unlockedEndings : [...state.unlockedEndings, endingId];
  return {
    ...state,
    phase: 'gameOver',
    winner: 'player', // 脱出/关门系结局非败北 —— winner 标 player 供 UI 区分（推断·实现补充）
    search: null,
    hellgateChoicePending: false,
    hellRecallPending: false,
    fateChoicePending: false,
    unlockedEndings: endings,
    log: [...state.log, logMsg],
  };
}

/**
 * EVE_120 地狱之门选择支（CS_EVENT_120_00 实证：LEVEL3 最終勝利後、鍵 2 つ持ちでスツール）。
 * 原作 4~5 键（続きがしたい/扉を開けたい/地獄を閉じたい/探索を続ける/一杯つきあってよ），
 * 本移植保留 4 键语义（一杯纵贯线外，与凳子系统的既有约束一致）：
 *  - continue：続きがしたい → 正常晋级战斗（EVE_120_030，原作 StartMainGame）
 *  - door：扉を開けたい → 脱出结局。集齐诅咒之魂Ⅰ~Ⅲ → END_030 COCYTUS 分流（IF HasEscapeSpecialSoul 实证），否则 END_020
 *  - closeHell：地獄を閉じたい → EVE_200 回想（选项条件：持碎片 OR 已达成 END_020，CS 实证 PAF-766）
 *  - explore：探索を続ける → 回到探索
 */
export function hellgateChoice(
  state: EngineState,
  choice: 'continue' | 'door' | 'closeHell' | 'explore',
  random: RandomFn = Math.random,
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  if (state.phase !== 'exploring' || !state.hellgateChoicePending) return state;
  switch (choice) {
    case 'explore': {
      return {
        ...state,
        hellgateChoicePending: false,
        log: [...state.log, '「再想想吧。」——继续探索（EVE_120 選択「探索を続ける」）'],
      };
    }
    case 'continue': {
      // 続きがしたい → StartMainGame（原作直行晋级战）。注意原作此处无晋级条件再检查
      // （PAF-283：能坐进这个对话本身即前置），引擎仍走 advanceToNextBattle 的统一晋级口径。
      const base: EngineState = { ...state, search: null, hellgateChoicePending: false };
      const next = advanceToNextBattle(base, random, asm);
      return { ...next, log: [...next.log, '「让我们继续吧。」（EVE_120 選択「続きがしたい」）'] };
    }
    case 'door': {
      // 扉を開けたい → END02 脱出；诅咒之魂集齐 → END03 COCYTUS 分流（CS_EVENT_END02_00 实证）
      const cocytus = hasAllCursedSouls(state, asm);
      return cocytus
        ? reachEnding(state, asm.endingCocytus, '门扉开启——诅咒之魂缠身！END_030 COCYTUS（END03 分流实证）')
        : reachEnding(state, asm.a18_endingWinNormal, '门扉开启，重返繁星之下。END_020 RIVEDER LE STELLE');
    }
    case 'closeHell': {
      // 地獄を閉じたい → EVE_200 回想链。选项可见性按 CS 实证（PAF-766）：碎片 OR END_020 已达成
      const canClose = state.keyItems.includes(asm.goddessFragmentKey) || state.unlockedEndings.includes(asm.a18_endingWinNormal);
      if (!canClose) return state;
      return {
        ...state,
        hellgateChoicePending: false,
        hellRecallPending: true,
        search: null,
        phase: 'exploring', // 保持 exploring 直至选择落定（EVE_200 播完由 UI 调 hellRecallChoice）
        log: [...state.log, '「我想关闭地狱。」——EVE_200 回想开始'],
      };
    }
  }
}

/**
 * EVE_200 回想后的耐魂判定与去向（CS_EVENT_200_00 IF SoulEnduresRecall / CS_EVENT_220_00 实证）。
 *  - 无碎片（灵魂没承受）→ END_070 BEHOLD, HELL IS WITHIN YOU（END08）
 *  - 有碎片（承受）→ 玩家二选一（原作 EVE_220 的 2 択实证）：
 *      endNow → 直坠 END_070（原作 CASE ResultIndex == 2 → CS_EVENT_END08）
 *      proceed → 升 LEVEL4（原作 EVE_220 後半 → @StartMainGame LevelAdvanced）
 * SoulEnduresRecall 的 native 判定细节未见数据 —— 按「碎片=承受」实现（推断·中置信，
 * 依据：地獄を閉じたい 的入场条件本身就以碎片为主路径，END_020 备选路径下无碎片也可入局）。
 */
export function hellRecallChoice(
  state: EngineState,
  choice: 'endNow' | 'proceed',
  random: RandomFn = Math.random,
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  if (!state.hellRecallPending) return state;
  const endures = state.keyItems.includes(asm.goddessFragmentKey);
  if (!endures) {
    return reachEnding(state, asm.endingHellWithin, '灵魂没能承受住回想——END_070 BEHOLD, HELL IS WITHIN YOU（END08 实证）');
  }
  if (choice === 'endNow') {
    return reachEnding(state, asm.endingHellWithin, '即使承受住了，你还是选择直面内心的地狱。END_070（EVE_220 二择实证）');
  }
  // proceed → LEVEL4（原作：EVE_220 060 之后暗转中 @StartMainGame LevelAdvanced）
  const base: EngineState = { ...state, hellRecallPending: false, search: null };
  const next = advanceToNextBattle(base, random, asm);
  return { ...next, log: [...next.log, '灵魂承受住了回想——LEVEL4 开幕（EVE_220 实证链）'] };
}

/**
 * LEVEL4 最终胜利后的命运选择（CS_EVENT_230_00 实证：EVE_240 後「封闭地狱 / 继续地狱」）。
 *  - seal → END_080 GODDESS REGAINED（CS_EVENT_END09_00；无 StaffRoll —— 实证注释）
 *  - continueHell → END_090 PARADISE LOST（CS_EVENT_END10_00；唯一带 StaffRoll+EPILOGUE —— 实证注释）
 */
export function fateChoice(
  state: EngineState,
  choice: 'seal' | 'continueHell',
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  if (!state.fateChoicePending) return state;
  return choice === 'seal'
    ? reachEnding(state, asm.endingGoddessRegained, '你选择了封闭地狱。END_080 GODDESS REGAINED（END09 实证）')
    : reachEnding(state, asm.endingParadiseLost, '你选择了继续地狱。END_090 PARADISE LOST——职员表与尾声献给你（END10 实证）');
}
