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
  playerSkillByAsset,
  playerSkills,
  soulByAsset,
  souls,
  transformRules,
} from './data';
import type {
  DrinkDef,
  EngineState,
  Glass,
  HandCard,
  NextRoundBuffs,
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

/** spec §4 (A10) + §6: 手牌上限 4 + HandLimitBonus */
export function handLimit(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  let bonus = 0;
  for (const s of state.ownedSouls) {
    bonus += soulByAsset.get(s)?.passiveEffect.handLimitBonus ?? 0;
  }
  return asm.a10_handLimitBase + bonus;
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
    hand: asm.initialHand.map((asset) => ({ asset, remainingTurns: null, faceDown: false })),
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
    tpCardOptions: [],
    discardReturnPhase: null,
    lastBattleLost: false,
    winner: null,
    unlockedEndings: [],
    messages: [],
    search: null,
    searchMeta: emptySearchMeta(),
    lastDefeatWasOverkill: false,
    log: [`ダイスの目：${diceRoll}（${roundStarter === 'player' ? '玩家' : '梵'}先手）`],
  };
}

/** spec §2.2/§7：重掷费用 = base × (rerollCount+1) 线性占位（§11-3 native 黑盒递增曲线）；
 *  免费重掷次数优先消耗（FreeChangeCountBonus 检查必在 native 内部，此处按语义实现） */
export function rerollCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  if (freeChangeCount(state) > 0) return 0;
  return rerollCostBase(state, asm) * (state.rerollCount + 1);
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
  const free = freeChangeCount(state) > 0;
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
  // 免费更换次数消耗（下一轮加成属一次性）
  const nextBuffs: NextRoundBuffs = free && state.nextRoundBuffs.freeChangeCountBonus > 0
    ? { ...state.nextRoundBuffs, freeChangeCountBonus: state.nextRoundBuffs.freeChangeCountBonus - 1 }
    : state.nextRoundBuffs;
  return {
    ...state,
    glasses,
    drinkDeck: deck,
    coins: state.coins - cost,
    rerollCount: state.rerollCount + 1,
    nextRoundBuffs: nextBuffs,
    log: [...state.log, `重掷换掉 ${slot + 1} 号杯，费用 ${cost}`],
  };
}

/** spec §2.2（字节码裁决，§11-4 native 黑盒）：Accept 上桌时按桌面构成发硬币奖励。
 *  占位公式：特殊酒数量×perSpecial + 同度数对数×perPair（asm.drinkDeckBonus 可调）。 */
export function calcDrinkDeckBonus(glasses: Glass[], asm: Assumptions = ASSUMPTIONS): number {
  let special = 0;
  const counts = new Map<number, number>();
  for (const g of glasses) {
    if (g.consumed) continue;
    if (drinkByAsset.get(g.drinkAsset)?.isSpecial) special += 1;
    const alc = drinkByAsset.get(g.drinkAsset)?.alcohol ?? g.baseAlcohol;
    counts.set(alc, (counts.get(alc) ?? 0) + 1);
  }
  let pairs = 0;
  for (const n of counts.values()) {
    if (n >= 2) pairs += Math.floor(n / 2);
  }
  return special * asm.drinkDeckBonus.perSpecialDrink + pairs * asm.drinkDeckBonus.perSameAlcoholPair;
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

/** 用卡条件检查。返回 null 表示可用，否则返回原因。 */
export function trickUseError(state: EngineState, handIndex: number, asm: Assumptions = ASSUMPTIONS): string | null {
  if (state.phase !== 'selectTrickCard') return '当前阶段不可用卡';
  const card = state.hand[handIndex];
  if (!card) return '手牌不存在';
  const skill = playerSkillByAsset.get(card.asset);
  if (!skill) return '未知卡';
  if (skill.passive) return '被动卡不可主动使用';
  if (card.faceDown) return '障眼洗牌：背面朝上不可用'; // spec §5 障眼洗牌
  if (state.modifiers.sealedHandIndexes.includes(handIndex)) return '禁止：该卡已被禁用'; // spec §5 禁止
  if (state.modifiers.lockedTrickType && state.modifiers.lockedTrickType !== '__pending__'
    && card.asset !== state.modifiers.lockedTrickType) {
    return '限制：本回合只能使用指定卡种'; // spec §5 限制
  }
  // spec §4 requiredAlcohol 门槛 + §5 脑雾 +20 + §6 RequiredAlcoholOffset
  const brainFogOffset = state.modifiers.brainFog ? 20 : 0;
  const required = Math.max(0, skill.requiredAlcohol + brainFogOffset + state.nextRoundBuffs.requiredAlcoholOffset);
  if (state.playerAlcohol < required) return `醉意不足（需 ${required}）`;
  if (skill.requiresUnopenedGlass && !state.glasses.some((g) => !g.consumed && !g.revealed)) {
    return '需要未开杯';
  }
  if (state.modifiers.trickTax && state.coins < asm.a17_trickTaxPerCard * state.modifiers.magnitude) {
    return '诡计税：硬币不足';
  }
  return null;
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

  // 诡计税（spec §5 + §7 A17：每卡 10 硬币占位，双倍规则下同倍放大）
  const tax = state.modifiers.trickTax ? asm.a17_trickTaxPerCard * state.modifiers.magnitude : 0;

  let next: EngineState = {
    ...state,
    coins: state.coins - tax,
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


// ---------- spec §2.4 Cheer 结算核心（字节码裁决：A3 证伪，顺序结算） ----------

/**
 * spec §2.4（字节码裁决，严格按序实现）：
 * 1. 取杯求和：每杯醉意 = trunc(杯度数 × EffectToDrink.Multiplier)，逐杯累加，每人最多 2 杯
 *    （实现注：per-glass EffectToDrink 倍率体系在本引擎以 modifiers.magnitude 占位——native 黑盒 §11-1/§11-11）
 * 2. 先 Apply Drink Bartender（一次调用传整批）→ IsBustedBartender
 * 3. 演出间隔（引擎无计时，略）
 * 4. 后 Apply Drink Player → IsBustedPlayer；且 IsBustedBartender OR= 梵 native bBusted
 *    （呕吐之吻转移等导致玩家结算补判梵 —— 字节码确认的 OR 语义）
 * 5. Busted 分派：玩家爆优先判、双倒最内层 —— 玩家爆+梵爆 → BustBoth；仅玩家 → BustPlayer；仅梵 → BustBartender
 * 6. 无人爆 → Back to Deck()：喝过的酒随机插回牌堆（spec §2.5，不消失）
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

  // ---- 第二步：Apply Drink Player ----
  let playerSum = 0;
  let tpGained = 0;
  for (const g of playerGlasses) {
    const def = drinkByAsset.get(g.drinkAsset);
    let alcohol = followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude;
    if (def?.ignorePerGlassAlcoholEffects) {
      // spec §3 水免疫单杯效果：倍率为轮级规则修饰仍应用（实现注），per-glass offset 类效果跳过
      alcohol = g.baseAlcohol * mods.magnitude;
    }
    playerSum += Math.trunc(alcohol);
    // spec §2.8（A8 证实）：TP 累加在 native Drink() 内，推测按酒 TP 1-3 字段 —— 按此实现（asm.tpPerGlass）
    if (asm.tpPerGlass) tpGained += def?.tp ?? 0;
  }

  // spec §4 双杯双饮：概率使醉意上升量减半（仅正增量）
  if (state.pendingTrick.doubleDrink && state.pendingTrick.doubleDrinkHalveChance > 0 && playerSum > 0) {
    if (clampRoll(random) * 100 < state.pendingTrick.doubleDrinkHalveChance) {
      playerSum = Math.floor(playerSum / 2);
    }
  }

  // spec §4 被动卡 offset：恶魔之肝 -1~-4 / 烂醉 +1~+4（数据已证实 OffsetAlcoholResult）
  // 水免疫单杯效果（bIgnorePerGlassAlcoholEffects 数据已证实）
  const playerDrankOnlyWater = playerGlasses.length > 0
    && playerGlasses.every((g) => drinkByAsset.get(g.drinkAsset)?.ignorePerGlassAlcoholEffects);
  if (!playerDrankOnlyWater) {
    for (const card of state.hand) {
      const def = playerSkillByAsset.get(card.asset);
      if (!def?.passive) continue;
      const offset = (def.ranks[0]?.effects.find((e) => e.effectClass.includes('OffsetAlcoholResult'))?.params as Record<string, number> | undefined)?.value ?? 0;
      playerSum += offset;
    }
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
  const pushOverLimit = (asset: string) => {
    // spec §2.6: AddCurrentSkillItemAllowOverLimit —— 允许超限加入，超限稍后强制弃牌
    const def = playerSkillByAsset.get(asset);
    hand.push({ asset, remainingTurns: def?.passive ? 2 : null, faceDown: false });
  };
  for (const g of playerGlasses) {
    const def = drinkByAsset.get(g.drinkAsset);
    if (!def) continue;
    // 1. native GetAdditionalSkillRandom：按 AdditionalSkills 权重抽，可能为空（§11-8 黑盒；
    //    占位实现：权重和视为百分概率，未命中得空 —— asm.a4_drinkDrawWeightIsPercent）
    if (def.additionalSkills.length > 0) {
      const totalWeight = def.additionalSkills.reduce((s, e) => s + e.weight, 0);
      const roll = clampRoll(random) * 100;
      if (roll < totalWeight) {
        let pick: string | null = null;
        let acc = 0;
        for (const e of def.additionalSkills) {
          acc += e.weight;
          if (roll < acc) { pick = e.skill; break; }
        }
        if (pick && playerSkillByAsset.get(pick)) {
          pushOverLimit(pick);
          logs.push(`被动收集：喝下「${def.name}」获得「${playerSkillByAsset.get(pick)?.name ?? pick}」`);
        }
      }
    }
    // 2. AdditionalSpecialSkill 非空 → 必给，无概率（spec §2.6）
    if (def.additionalSpecialSkill && playerSkillByAsset.get(def.additionalSpecialSkill)) {
      pushOverLimit(def.additionalSpecialSkill);
      logs.push(`特殊附带：获得「${playerSkillByAsset.get(def.additionalSpecialSkill)?.name ?? def.additionalSpecialSkill}」`);
    }
  }
  // 3. DrawCardEffects（卡效果注入的抽卡，如碎杯破局/重置一饮附加查验）：全量加入后清空（spec §2.6 Array_Clear）
  for (const bonus of state.pendingTrick.pendingDrawBonuses) {
    for (let i = 0; i < bonus.count; i += 1) {
      if (clampRoll(random) * 100 < bonus.chance) {
        pushOverLimit(bonus.asset);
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
    // spec §2.10 BustBartender：胜利 + CalcVictoryCoinReward（§11-2 native 黑盒占位）+ 继续/离开选择
    const reward = victoryReward(state, asm);
    let next: EngineState = {
      ...base,
      coins: state.coins + reward,
      winner: 'player',
      levelWinCount: state.levelWinCount + 1,
      lastBattleLost: false,
      log: [...base.log, `梵醉倒！胜利奖励 +${reward} 硬币（CalcVictoryCoinReward 占位）`],
    };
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

/** spec §7/§11-2：胜利硬币 —— native CalcVictoryCoinReward() 一次算（黑盒）。
 *  占位公式 40+level×15+round×10「证伪风险高」（A16），双倍/三倍硬币也翻倍，仅供测试闭环。 */
export function victoryReward(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const base = asm.a16_rewardBase + state.levelIndex * asm.a16_rewardPerLevel + state.roundIndex * asm.a16_rewardPerRound;
  return Math.round(base * state.modifiers.magnitude * state.nextRoundBuffs.coinGainedMultiplier);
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
 * 玩家手动弃牌弃到上限内；上限数值在 native（A10 仍未定，占位 asm.a10_handLimitBase）。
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
  // spec §8 + (A18): 结局解锁点沿用原型
  const ending = winner === 'draw' ? asm.a18_endingDraw : asm.a18_endingLose;
  const endings = state.unlockedEndings.includes(ending) ? state.unlockedEndings : [...state.unlockedEndings, ending];
  return {
    ...state,
    phase: 'gameOver',
    winner,
    // spec §2.9：玩家失败 —— 标记以在再战时为梵保留 trunc(×0.1) 醉意
    lastBattleLost: winner === 'goddess' ? true : state.lastBattleLost,
    // spec §6.5 END05：超醉败北资格（overkill 时累计，仅败北计数——平手不计入超醉败北，推断）
    lastDefeatWasOverkill: winner === 'goddess' && overkill,
    searchMeta: winner === 'goddess' && overkill
      ? { ...state.searchMeta, overkillDefeats: state.searchMeta.overkillDefeats + 1 }
      : state.searchMeta,
    unlockedEndings: endings,
    log: [...state.log, winner === 'draw' ? '双双醉倒，平手' : `玩家醉倒，失败${winner === 'goddess' && overkill ? '（超醉 overkill）' : ''}`],
  };
}

// ---------- spec §2.7 女神规则提案（字节码裁决：A5 证伪，Accept/付费 Change 两键） ----------

/** 换规则费用占位（§11-6 native 黑盒 GetFamRuleChangeCost）：base × (次数+1)，asm.famRuleChangeCostBase=10 起 */
export function famRuleChangeCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  return asm.famRuleChangeCostBase * (state.famRuleChangeCount + 1);
}

/**
 * spec §2.7（字节码裁决）：提案生成 —— native SelectRandomFamSkillItem() 加权抽取（§11-5）。
 * 连携伙伴由 native GetSuggestedFamSkillPartnerID() 给出；占位实现沿用关卡权重表 + FamSkillComboBaseChance。
 * 每轮 Cheer 后自动提案（状态链 DrawCard → SuggestChangeRules）。
 */
export function proposeRules(state: EngineState, random: RandomFn = Math.random): EngineState {
  const level = levels[state.levelIndex] ?? levels[0];
  const entries = level.famSkillItems.filter((e) => famRuleByAsset.get(e.skill));
  if (entries.length === 0) {
    return { ...state, phase: 'ruleProposal', proposedRules: [], proposedChangeCost: 0 };
  }
  const picked = pickWeighted(entries, random);
  const rules = [picked.skill];

  // spec §2.7 连携：FamSkillComboBaseChance（L2 0.4/L3 0.7/L4 1.0）消费点在 native，占位沿用
  const comboChance = level.famSkillComboBaseChance ?? 0;
  if (comboChance > 0 && clampRoll(random) < comboChance && level.famSkillCombos.length > 0) {
    const comboPool = level.famSkillCombos.filter((c) => !c.randomPair);
    if (comboPool.length > 0) {
      const combo = pickWeighted(comboPool, random);
      const partner = combo.skillA === picked.skill ? combo.skillB : combo.skillA;
      if (partner && partner !== picked.skill && famRuleByAsset.get(partner)) {
        rules.push(partner);
      }
    } else {
      const others = entries.filter((e) => e.skill !== picked.skill);
      if (others.length > 0) rules.push(pickWeighted(others, random).skill);
    }
  }

  return {
    ...state,
    phase: 'ruleProposal',
    proposedRules: rules,
    proposedChangeCost: famRuleChangeCost(state),
    log: [...state.log, `女神提案规则：${rules.map((r) => famRuleByAsset.get(r)?.name ?? r).join(' + ')}`],
  };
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

  return {
    ...state,
    phase: 'playDrinkToBoard',
    levelIndex,
    roundIndex,
    keyItems,
    confiscatedKeys,
    levelWinCount,
    turnCount: 1,
    playerAlcohol: 0, // spec §2.9：玩家醉意每场清零（字节码证实）
    bartenderAlcohol,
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
    log: [...state.log, logMsg, ...confiscateLogs, `ダイスの目：${diceRoll}（${roundStarter === 'player' ? '玩家' : '梵'}先手）`],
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
  const carried = Math.trunc(state.bartenderAlcohol * 0.1);
  const next = openBattle(state, state.levelIndex, state.roundIndex, carried, random, asm,
    `失败再战：梵保留 ${carried} 醉意（trunc ×0.1）`);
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
  return true;
}

/** spec §6 (A15): 获胜后灵魂酒吧 3 候选，按 drawWeight 加权，符合条件过滤，bGuaranteedWhenAvailable 必出现 */
export function drawSoulOffers(state: EngineState, appearOn: 'Win' | 'Lose', random: RandomFn, asm: Assumptions = ASSUMPTIONS): string[] {
  const eligible = souls.filter((s) => soulAvailable(s.asset, state)
    && (s.appearOn === null || s.appearOn === appearOn));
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
      // 已是最后关卡：通关胜利（spec §8 / A18）
      const ending = state.difficulty === 'hard' ? asm.a18_endingWinHard : asm.a18_endingWinNormal;
      const endings = state.unlockedEndings.includes(ending) ? state.unlockedEndings : [...state.unlockedEndings, ending];
      return { ...state, phase: 'victory', winner: 'player', unlockedEndings: endings, log: [...state.log, '通关全部关卡！'] };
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
