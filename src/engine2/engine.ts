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
import { emptyModifiers, emptyNextRoundBuffs } from './types';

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

/** spec §7: 重掷费用（数据已证实；A1 L1 免费，L5 round11+ 覆写 60） */
export function rerollCost(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const level = levels[state.levelIndex] ?? levels[0];
  const round = level.rounds[Math.min(state.roundIndex, level.rounds.length - 1)];
  if (round && round.rerollCostBaseOverride > 0) return round.rerollCostBaseOverride;
  return level.rerollCostBase ?? asm.a1_level1RerollCost;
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

// ---------- spec §3: 6 杯制桌面 ----------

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

function makeGlass(drink: DrinkDef, id: number, random: RandomFn): Glass {
  const skillEntry = drink.additionalSkills.length > 0 ? pickWeighted(drink.additionalSkills, random) : null;
  return {
    id,
    drinkAsset: drink.asset,
    alcohol: drink.alcohol,
    baseAlcohol: drink.alcohol,
    revealed: false,
    consumed: false,
    attachedSkill: skillEntry?.skill ?? null,
    specialSkill: drink.additionalSpecialSkill,
  };
}

/**
 * spec §3 (A7): 模板加权发杯 —— 开局按模板发满 6 杯。
 * 强/弱以 weakAlcoholThreshold 分界；特殊酒以基础概率混入（炼狱七宗罪 ×2）。
 */
export function dealTable(
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): Glass[] {
  const template = pickWeighted(asm.a7_deckTemplates, random);
  const pool = candidatePool(unlockedDrinks, mods);
  const weakPool = pool.filter((d) => d.alcohol <= asm.weakAlcoholThreshold);
  const strongPool = pool.filter((d) => d.alcohol > asm.weakAlcoholThreshold);
  const fallback = pool[0] ?? drinks[0];

  // 特殊酒（bIsSpecial，需已解锁）作为额外候选注入强池 —— spec §3 特殊酒字段
  const unlockedSpecials = unlockedDrinks
    .map((a) => drinkByAsset.get(a))
    .filter((d): d is DrinkDef => d !== undefined && d.isSpecial && !d.drawOnlyByTransform);
  const specialBaseChance = 0.25 * mods.specialDrinkRateMultiplier; // 实现补充假设：基础 25%，炼狱七宗罪 ×2

  const pickFrom = (list: DrinkDef[]): DrinkDef => {
    if (unlockedSpecials.length > 0 && clampRoll(random) < specialBaseChance) {
      return pickRandom(unlockedSpecials, random);
    }
    if (list.length > 0) return pickRandom(list, random);
    return fallback;
  };

  const chosen: DrinkDef[] = [];
  for (let i = 0; i < template.strongCount; i += 1) chosen.push(applyTransformRules(pickFrom(strongPool), unlockedDrinks, random));
  for (let i = 0; i < template.weakCount; i += 1) chosen.push(applyTransformRules(pickFrom(weakPool), unlockedDrinks, random));
  while (chosen.length < 6) chosen.push(applyTransformRules(pickFrom(pool), unlockedDrinks, random));

  shuffleInPlace(chosen, random);
  return chosen.slice(0, 6).map((drink, id) => makeGlass(drink, id, random));
}

/**
 * spec §3 (A7): 每轮喝完的杯子位置按 DrinkDeckPatterns 补 3 杯一批。
 */
export function refillGlasses(
  glasses: Glass[],
  unlockedDrinks: string[],
  mods: RoundModifiers,
  random: RandomFn,
  asm: Assumptions = ASSUMPTIONS,
): Glass[] {
  const emptyCount = glasses.filter((g) => g.consumed).length;
  if (emptyCount === 0) return glasses;
  const result = glasses.map((g) => ({ ...g }));
  let remaining = emptyCount;
  while (remaining > 0) {
    const batch = Math.min(asm.a7_refillBatchSize, remaining);
    // 只有凑满一批 3 杯时才按 pattern 配比；不足一批时按比例取整
    const pattern = pickWeighted(drinkDeckPatterns, random);
    const scale = batch / asm.a7_refillBatchSize;
    const strongCount = Math.round(pattern.strongCount * scale);
    const weakCount = batch - strongCount;
    const pool = candidatePool(unlockedDrinks, mods);
    const weakPool = pool.filter((d) => d.alcohol <= asm.weakAlcoholThreshold);
    const strongPool = pool.filter((d) => d.alcohol > asm.weakAlcoholThreshold);
    const fallback = pool[0] ?? drinks[0];
    const composition: DrinkDef[] = [];
    for (let i = 0; i < strongCount; i += 1) composition.push(pickRandom(strongPool.length ? strongPool : pool, random));
    for (let i = 0; i < weakCount; i += 1) composition.push(pickRandom(weakPool.length ? weakPool : pool, random));
    for (const drink of composition) {
      const slot = result.findIndex((g) => g.consumed);
      if (slot < 0) break;
      const transformed = applyTransformRules(drink, unlockedDrinks, random) ?? fallback;
      const glass = makeGlass(transformed, slot, random);
      result[slot] = glass;
      remaining -= 1;
    }
    if (composition.length === 0) break;
  }
  return result;
}

// spec §3: 阿斯塔龙舌兰度数 = 梵当前醉意（bAlcoholFollowsBartender 数据已证实）
function followsBartenderAlcohol(glass: Glass, bartenderAlcohol: number): number {
  const def = drinkByAsset.get(glass.drinkAsset);
  if (def?.alcoholFollowsBartender) return bartenderAlcohol;
  return glass.alcohol;
}

// ---------- spec §2: 战斗初始化与回合循环 ----------

export function newBattle(
  levelIndex = 0,
  roundIndex = 0,
  difficulty: 'normal' | 'hard' = 'normal',
  random: RandomFn = Math.random,
  asm: Assumptions = ASSUMPTIONS,
): EngineState {
  const state: EngineState = {
    phase: 'playDrinkToBoard',
    difficulty,
    levelIndex,
    roundIndex,
    turnCount: 1,
    playerAlcohol: 0,
    bartenderAlcohol: 0,
    playerLimitBase: initialAlcoholMax,
    bartenderLimit: computeBartenderLimit(levelIndex, roundIndex, difficulty),
    coins: 0,
    glasses: [],
    playerGlassIds: [],
    bartenderGlassIds: [],
    unlockedDrinks: [...initialUnlockedDrinks],
    hand: asm.initialHand.map((asset) => ({ asset, remainingTurns: null, faceDown: false })),
    skillRankUps: {},
    ownedSouls: [],
    keyItems: [],
    levelWinCount: 0,
    tpTrack: 0,
    modifiers: emptyModifiers(),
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
    roundStarter: 'player',
    winner: null,
    unlockedEndings: [],
    messages: [],
    log: [],
  };
  return {
    ...state,
    glasses: dealTable(state.unlockedDrinks, state.modifiers, random, asm),
  };
}

/** spec §2.1 + §7: 重掷（费用数据已证实；双倍/三倍硬币消耗也翻倍） */
export function rerollBoard(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'playDrinkToBoard') return state;
  const free = freeChangeCount(state) > 0;
  const cost = free ? 0 : rerollCost(state, asm) * state.modifiers.magnitude; // spec §5 双倍：消耗的硬币也 ×N
  if (state.coins < cost) return { ...state, log: [...state.log, `重掷失败：硬币不足（需 ${cost}）`] };
  const glasses = dealTable(state.unlockedDrinks, state.modifiers, random, asm);
  // 免费更换次数消耗（下一轮加成属一次性）
  const nextBuffs: NextRoundBuffs = free && state.nextRoundBuffs.freeChangeCountBonus > 0
    ? { ...state.nextRoundBuffs, freeChangeCountBonus: state.nextRoundBuffs.freeChangeCountBonus - 1 }
    : state.nextRoundBuffs;
  return {
    ...state,
    glasses,
    coins: state.coins - cost,
    nextRoundBuffs: nextBuffs,
    log: [...state.log, `重掷酒杯，费用 ${cost}`],
  };
}

/** spec §2.1→2.4: Accept 后洗牌（演出略）+ 掷硬币先手（A6），梵先手则立即随机选杯（A2） */
export function acceptBoard(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'playDrinkToBoard') return state;
  // spec §2 (A6): 掷硬币决定谁先选杯
  const starter = asm.a6_coinFlipEveryRound && clampRoll(random) < 0.5 ? 'bartender' : 'player';
  let next: EngineState = {
    ...state,
    phase: 'selectTrickCard',
    roundStarter: starter,
    playerGlassIds: [],
    bartenderGlassIds: [],
    log: [...state.log, starter === 'player' ? '硬币落定：玩家先手' : '硬币落定：梵先手'],
  };
  if (starter === 'bartender') {
    next = bartenderPick(next, random);
  }
  return next;
}

/** spec §2.5 (A2): 酒保随机选杯（权重未知，均匀随机） */
export function bartenderPick(state: EngineState, random: RandomFn = Math.random): EngineState {
  const needed = state.pendingTrick.madnessBell ? 2 : 1;
  const available = state.glasses.filter((g) => !g.consumed && !state.playerGlassIds.includes(g.id) && !state.bartenderGlassIds.includes(g.id));
  const picks = [...state.bartenderGlassIds];
  while (picks.length < needed) {
    const pool = available.filter((g) => !picks.includes(g.id));
    if (pool.length === 0) break;
    picks.push(pickRandom(pool, random).id);
  }
  return { ...state, bartenderGlassIds: picks };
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

  // spec §4 bForceMoveToSelectGlass：用后直接进入选杯
  if (skill.forceMoveToSelectGlass) {
    next = { ...next, phase: 'selectGlassPlayer' };
    // 错乱之钟：立即为梵选两杯（A2 随机）
    if (next.pendingTrick.madnessBell) {
      next = bartenderPick(next, random);
    }
  }
  return next;
}

/** spec §2.3→2.4: 不出卡，直接进入选杯 */
export function passTrick(state: EngineState, random: RandomFn = Math.random): EngineState {
  if (state.phase !== 'selectTrickCard') return state;
  return {
    ...state,
    phase: 'selectGlassPlayer',
    // 若梵先手但尚未选杯（错乱之钟场景已由 playTrick 处理），此处兜底
    ...(state.bartenderGlassIds.length === 0 ? bartenderPick({ ...state, phase: 'selectGlassPlayer' }, random) : {}),
  };
}

/** spec §2.4: 玩家选杯。双杯双饮需选满两杯自动锁定。 */
export function selectGlass(state: EngineState, glassId: number, random: RandomFn = Math.random): EngineState {
  if (state.phase !== 'selectGlassPlayer') return state;
  const glass = state.glasses.find((g) => g.id === glassId);
  if (!glass || glass.consumed) return state;
  if (state.playerGlassIds.includes(glassId)) return state;

  // 碎杯破局：跳过玩家选杯（spec §4）
  if (state.pendingTrick.skipPlayerSelect) {
    return lockSelections({ ...state, playerGlassIds: [] }, random);
  }

  const needed = state.pendingTrick.doubleDrink ? 2 : 1;
  const picks = [...state.playerGlassIds, glassId];
  if (picks.length >= needed) {
    return lockSelections({ ...state, playerGlassIds: picks }, random);
  }
  return { ...state, playerGlassIds: picks };
}

/** 玩家不选杯直接确认（碎杯破局跳过场景） */
export function confirmSkipSelect(state: EngineState, random: RandomFn = Math.random): EngineState {
  if (state.phase !== 'selectGlassPlayer' || !state.pendingTrick.skipPlayerSelect) return state;
  return lockSelections(state, random);
}

/** spec §2.6 SelectedGlassBoth: 锁定确认，进入 Cheer */
function lockSelections(state: EngineState, random: RandomFn): EngineState {
  let next: EngineState = { ...state, phase: 'selectedGlassBoth' };
  if (next.bartenderGlassIds.length === 0) {
    next = bartenderPick(next, random); // spec §2.5 (A2)
  }
  return resolveCheer(next, random);
}


// ---------- spec §2.7 Cheer 结算核心 ----------

/**
 * spec §2 (A3): 双方同时结算，爆杯判定在双方结算后统一进行。
 * 覆盖：双倍/三倍度数倍率、被动卡 offset、恶魔谕令、终杯宣告、梵的祝福、
 *       呕吐之吻转移、双杯双饮减半、阿斯塔龙舌兰跟梵、TP 轨道、喝酒掉技能卡。
 */
export function resolveCheer(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'selectedGlassBoth') return state;
  const mods = state.modifiers;
  const limit = playerLimit(state);

  const playerGlasses = state.playerGlassIds
    .map((id) => state.glasses.find((g) => g.id === id))
    .filter((g): g is Glass => g !== undefined);
  const bartenderGlasses = state.bartenderGlassIds
    .map((id) => state.glasses.find((g) => g.id === id))
    .filter((g): g is Glass => g !== undefined);

  // ---- 玩家侧饮酒 ----
  let playerDelta = 0;
  let tpGained = 0;
  const gainedSkills: string[] = [];
  for (const g of playerGlasses) {
    const def = drinkByAsset.get(g.drinkAsset);
    // spec §5 双倍/三倍：度数 × magnitude；spec §3 阿斯塔龙舌兰度数跟随梵
    let alcohol = followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude;
    if (def?.ignorePerGlassAlcoholEffects) {
      // spec §3 水免疫单杯效果（不免疫规则倍率 —— 实现注：倍率先行，offset 类效果跳过）
      alcohol = g.baseAlcohol * mods.magnitude;
    }
    playerDelta += alcohol;
    tpGained += def?.tp ?? 0; // spec §3 (A8): TP 轨道仅记录
    if (g.attachedSkill) gainedSkills.push(g.attachedSkill); // spec §3 喝酒掉技能卡
    if (g.specialSkill) gainedSkills.push(g.specialSkill);
  }

  // spec §4 双杯双饮：概率使醉意上升量减半（仅正增量）
  if (state.pendingTrick.doubleDrink && state.pendingTrick.doubleDrinkHalveChance > 0 && playerDelta > 0) {
    if (clampRoll(random) * 100 < state.pendingTrick.doubleDrinkHalveChance) {
      playerDelta = Math.floor(playerDelta / 2);
    }
  }

  // spec §4 被动卡 offset 结算：恶魔之肝 -1~-4 / 烂醉 +1~+4（数据已证实 OffsetAlcoholResult）
  // 水免疫单杯效果（bIgnorePerGlassAlcoholEffects 数据已证实）
  const playerDrankOnlyWater = playerGlasses.length > 0
    && playerGlasses.every((g) => drinkByAsset.get(g.drinkAsset)?.ignorePerGlassAlcoholEffects);
  if (!playerDrankOnlyWater) {
    for (const card of state.hand) {
      const def = playerSkillByAsset.get(card.asset);
      if (!def?.passive) continue;
      const offset = (def.ranks[0]?.effects.find((e) => e.effectClass.includes('OffsetAlcoholResult'))?.params as Record<string, number> | undefined)?.value ?? 0;
      playerDelta += offset;
    }
  }

  // spec §5 梵的祝福：不喝度数比梵更高的酒则玩家上限 -10
  let playerLimitPenalty = 0;
  if (mods.playerMaxDownUnlessStronger && playerGlasses.length > 0 && bartenderGlasses.length > 0) {
    const playerBest = Math.max(...playerGlasses.map((g) => followsBartenderAlcohol(g, state.bartenderAlcohol)));
    const bartenderBest = Math.max(...bartenderGlasses.map((g) => followsBartenderAlcohol(g, state.bartenderAlcohol)));
    if (playerBest <= bartenderBest) playerLimitPenalty = 10;
  }

  // ---- 梵侧饮酒 ----
  let bartenderDelta = 0;
  for (const g of bartenderGlasses) {
    bartenderDelta += followsBartenderAlcohol(g, state.bartenderAlcohol) * mods.magnitude;
  }
  // spec §5 恶魔谕令：梵的醉意按所饮度数减少
  if (mods.famDrinkReducesAlcohol) bartenderDelta = -bartenderDelta;

  // spec §4 呕吐之吻：本回合上升的全部醉意转移给梵
  if (state.pendingTrick.pukeyKiss && playerDelta > 0) {
    bartenderDelta += playerDelta;
    playerDelta = 0;
  }

  // ---- 同时结算（A3） ----
  const playerAlcohol = Math.max(0, state.playerAlcohol + playerDelta);
  const bartenderAlcohol = Math.max(0, state.bartenderAlcohol + bartenderDelta);
  const playerLimitFinal = Math.max(1, limit - playerLimitPenalty);

  // 爆杯判定
  const playerBust = playerAlcohol >= playerLimitFinal;
  let bartenderBust = bartenderAlcohol >= state.bartenderLimit;
  let bartenderRecovered = false;
  // spec §5 终杯宣告：只能被超醉（超过上限+10）打倒，否则恢复到上限-6
  if (bartenderBust && mods.overkillOnlyFinish && bartenderAlcohol < state.bartenderLimit + 10) {
    bartenderBust = false;
    bartenderRecovered = true;
  }
  const bartenderAlcoholFinal = bartenderRecovered ? Math.max(0, state.bartenderLimit - 6) : bartenderAlcohol;

  // 酒杯回收（Back to Deck）：喝掉的杯标记 consumed
  const consumedIds = [...state.playerGlassIds, ...state.bartenderGlassIds];
  const glasses = state.glasses.map((g) => (
    consumedIds.includes(g.id) ? { ...g, consumed: true, revealed: true } : g
  ));

  // 喝酒掉技能卡（spec §3，手牌上限 A10）
  const hand2 = [...state.hand];
  for (const s of gainedSkills) {
    if (hand2.length < handLimit(state, asm)) {
      const def = playerSkillByAsset.get(s);
      hand2.push({ asset: s, remainingTurns: def?.passive ? 2 : null, faceDown: false });
    }
  }

  // 被动卡 2 回合消失（数据已证实 AutoRemoveRemainTurn=2）：本轮饮酒结算后计数衰减
  const hand3 = agePassiveCards(hand2);

  const log = [
    ...state.log,
    `Cheer：玩家 ${playerDelta >= 0 ? '+' : ''}${playerDelta} → ${playerAlcohol}/${playerLimitFinal}；梵 ${bartenderDelta >= 0 ? '+' : ''}${bartenderDelta} → ${bartenderAlcoholFinal}/${state.bartenderLimit}`,
    ...(bartenderRecovered ? ['终杯宣告：梵未超醉，醉意恢复至上限-6'] : []),
    ...(playerLimitPenalty > 0 ? ['梵的祝福：玩家上限 -10'] : []),
  ];

  const base: EngineState = {
    ...state,
    phase: 'cheer',
    playerAlcohol,
    bartenderAlcohol: bartenderAlcoholFinal,
    playerLimitBase: state.playerLimitBase - playerLimitPenalty,
    glasses,
    hand: hand3,
    tpTrack: state.tpTrack + tpGained,
    log,
  };

  // ---- spec §8: 爆杯三分支 ----
  if (playerBust && bartenderBust) {
    // spec §8 BustBoth：双倒平手
    return finishGame(base, 'draw', asm);
  }
  if (playerBust) {
    // spec §8 BustPlayer：失败
    return finishGame(base, 'goddess', asm);
  }
  if (bartenderBust) {
    // spec §8 BustBartender：胜利 + 奖励 + 继续/离开选择
    const reward = victoryReward(state, asm);
    const coins = state.coins + reward;
    return {
      ...base,
      phase: 'continueOrLeave',
      coins,
      winner: 'player',
      levelWinCount: state.levelWinCount + 1,
      log: [...base.log, `梵醉倒！胜利奖励 +${reward} 硬币`],
    };
  }

  // 未分胜负：进入抽卡阶段
  return drawCardPhase({ ...base, winner: null }, random, asm);
}

/** 被动卡回合衰减：remainingTurns-1，归零消失（spec §4，数据 AutoRemoveRemainTurn=2） */
export function agePassiveCards(hand: HandCard[]): HandCard[] {
  return hand
    .map((h) => (h.remainingTurns !== null ? { ...h, remainingTurns: h.remainingTurns - 1 } : h))
    .filter((h) => h.remainingTurns === null || h.remainingTurns > 0);
}

/** spec §7 (A16): 胜利奖励占位公式 40+level×15+round×10，双倍/三倍硬币也翻倍 */
export function victoryReward(state: EngineState, asm: Assumptions = ASSUMPTIONS): number {
  const base = asm.a16_rewardBase + state.levelIndex * asm.a16_rewardPerLevel + state.roundIndex * asm.a16_rewardPerRound;
  return Math.round(base * state.modifiers.magnitude * state.nextRoundBuffs.coinGainedMultiplier);
}

function finishGame(state: EngineState, winner: 'goddess' | 'draw', asm: Assumptions): EngineState {
  // spec §8 + (A18): 结局解锁点沿用原型
  const ending = winner === 'draw' ? asm.a18_endingDraw : asm.a18_endingLose;
  const endings = state.unlockedEndings.includes(ending) ? state.unlockedEndings : [...state.unlockedEndings, ending];
  return {
    ...state,
    phase: 'gameOver',
    winner,
    unlockedEndings: endings,
    log: [...state.log, winner === 'draw' ? '双双醉倒，平手' : '玩家醉倒，失败'],
  };
}

// ---------- spec §2.8 抽卡（A4 加权+衰减） ----------

/** spec §2 (A4): 按 RandomDrawRate 加权，手牌每多一张该卡权重 ×HandCountDrawDecay（0.7） */
export function drawSkillCardWeights(hand: string[]): { asset: string; weight: number }[] {
  return playerSkills
    .filter((s) => !s.passive && s.randomDrawRate > 0)
    .map((s) => {
      const count = hand.filter((h) => h === s.asset).length;
      const decay = s.handCountDrawDecay ?? 1;
      return { asset: s.asset, weight: s.randomDrawRate * Math.pow(decay, count) };
    });
}

export function drawOneSkillCard(handAssets: string[], random: RandomFn): string | null {
  const weights = drawSkillCardWeights(handAssets).filter((w) => w.weight > 0);
  if (weights.length === 0) return null;
  return pickWeighted(weights, random).asset;
}

/** spec §2.8 DrawCard：抽卡 + 碎杯/重置附加 + 呕吐之吻清牌 + 灵魂下一轮候选 */
export function drawCardPhase(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  let hand = [...state.hand];
  const logs: string[] = [];

  const pushCard = (asset: string) => {
    if (hand.length >= handLimit(state, asm)) return false;
    const def = playerSkillByAsset.get(asset);
    hand.push({ asset, remainingTurns: def?.passive ? 2 : null, faceDown: false });
    return true;
  };

  // 基础抽卡（实现补充假设：每轮抽 1 张）
  const handAssets = () => hand.map((h) => h.asset);
  for (let i = 0; i < asm.a4_defaultDrawCountPerTurn; i += 1) {
    const asset = drawOneSkillCard(handAssets(), random);
    if (asset && pushCard(asset)) logs.push(`抽卡：获得「${playerSkillByAsset.get(asset)?.name ?? asset}」`);
  }

  // spec §4 碎杯破局/重置一饮附加查验
  for (const bonus of state.pendingTrick.pendingDrawBonuses) {
    for (let i = 0; i < bonus.count; i += 1) {
      if (clampRoll(random) * 100 < bonus.chance) {
        if (pushCard(bonus.asset)) logs.push('附加抽卡：获得查验');
      }
    }
  }

  // spec §6 灵魂下一轮 DrawSkillItemCandidates 加权抽
  for (const cand of state.nextRoundBuffs.drawSkillItemCandidates) {
    for (let i = 0; i < cand.count; i += 1) {
      if (pushCard(cand.skill)) logs.push('灵魂加持：获得候选卡');
    }
  }

  // spec §4 呕吐之吻：下次抽牌后手牌清空/仅剩查验
  if (state.pendingTrick.pukeyKissReplacements !== null) {
    hand = state.pendingTrick.pukeyKissReplacements.map((asset) => ({ asset, remainingTurns: null, faceDown: false }));
    logs.push(hand.length > 0 ? `呕吐之吻：手牌仅剩 ${hand.length} 张查验` : '呕吐之吻：手牌清空');
  }

  return {
    ...state,
    phase: 'drawCard',
    hand,
    pendingTrick: {
      ...state.pendingTrick,
      pendingDrawBonuses: [],
      pukeyKissReplacements: null,
    },
    log: [...state.log, ...logs],
  };
}

// ---------- spec §2.9 女神规则提案（A5） ----------

/** spec §2.9 + §5: 生成规则提案。规则池来自关卡 FamSkillItems 加权；连携按 FamSkillComboBaseChance 触发双规则。 */
export function proposeRules(state: EngineState, random: RandomFn = Math.random): EngineState {
  if (state.phase !== 'drawCard') return state;
  const level = levels[state.levelIndex] ?? levels[0];
  const entries = level.famSkillItems.filter((e) => famRuleByAsset.get(e.skill));
  if (entries.length === 0) {
    return { ...state, phase: 'ruleProposal', proposedRules: [], proposedChangeCost: 0 };
  }
  const picked = pickWeighted(entries, random);
  const rules = [picked.skill];
  const changeCost = picked.changeCost;

  // spec §2 连携：FamSkillComboBaseChance（L2 0.4/L3 0.7/L4 1.0）概率触发双规则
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
      // bRandomPair：随机第二规则
      const others = entries.filter((e) => e.skill !== picked.skill);
      if (others.length > 0) rules.push(pickWeighted(others, random).skill);
    }
  }

  return {
    ...state,
    phase: 'ruleProposal',
    proposedRules: rules,
    proposedChangeCost: changeCost,
    log: [...state.log, `女神提案规则：${rules.map((r) => famRuleByAsset.get(r)?.name ?? r).join(' + ')}`],
  };
}

/** spec §2 (A5): 接受提案 —— 修饰作用于下一轮（A12 持续一轮） */
export function acceptRuleProposal(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'ruleProposal') return state;
  return startRound({ ...state, modifiers: compileModifiers(state.proposedRules) }, random, asm);
}

/** spec §2 (A5): 拒绝提案 —— 无规则修饰 */
export function rejectRuleProposal(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'ruleProposal') return state;
  return startRound({ ...state, modifiers: emptyModifiers() }, random, asm);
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

  // spec §3 (A7): 补杯；首轮外桌面若有空位按 pattern 补 3 杯一批
  const glasses = refillGlasses(next.glasses, next.unlockedDrinks, mods, random, asm);

  return {
    ...next,
    phase: 'playDrinkToBoard',
    turnCount: next.turnCount + 1,
    glasses,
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

/** 从 drawCard 阶段推进：提案规则（若玩家拒绝/接受后由 startRound 收尾） */
export function advanceAfterDraw(state: EngineState, random: RandomFn = Math.random): EngineState {
  if (state.phase !== 'drawCard') return state;
  return proposeRules(state, random);
}

// ---------- spec §8: 胜利后继续/离开 ----------

/** spec §8 BustBartender：继续喝（连战）—— 梵醉意清零重新开局，玩家醉意保留 */
export function chooseContinue(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'continueOrLeave') return state;
  const isFinalRound = state.roundIndex >= (levels[state.levelIndex]?.rounds.length ?? 1) - 1;
  const nextRoundIndex = isFinalRound ? state.roundIndex : state.roundIndex + 1; // 无尽/同轮重战占位（实现补充假设）
  const glasses = dealTable(state.unlockedDrinks, emptyModifiers(), random, asm);
  return {
    ...state,
    phase: 'playDrinkToBoard',
    roundIndex: nextRoundIndex,
    turnCount: 1,
    bartenderAlcohol: 0,
    bartenderLimit: computeBartenderLimit(state.levelIndex, nextRoundIndex, state.difficulty),
    modifiers: emptyModifiers(),
    glasses,
    playerGlassIds: [],
    bartenderGlassIds: [],
    proposedRules: [],
    winner: null,
    log: [...state.log, `选择继续喝：梵以新上限 ${computeBartenderLimit(state.levelIndex, nextRoundIndex, state.difficulty)} 重新入局`],
  };
}

/** spec §8 BustBartender：离开酒吧 —— 进入灵魂酒吧（spec §6） */
export function chooseLeave(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'continueOrLeave') return state;
  const offers = drawSoulOffers(state, 'Win', random, asm);
  return {
    ...state,
    phase: 'soulBar',
    soulOffers: offers,
    playerAlcohol: Math.max(0, state.playerAlcohol - 4), // 实现补充假设：休息醒酒 4 点
    log: [...state.log, '离开酒吧，进入灵魂酒吧'],
  };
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

/** spec §6: 契约灵魂 —— AcquireEffect 即得 + PassiveEffect 常驻 + NextRoundEffect 下一轮 */
export function contractSoul(state: EngineState, soulAsset: string): EngineState {
  if (state.phase !== 'soulBar' || !state.soulOffers.includes(soulAsset)) return state;
  const soul = soulByAsset.get(soulAsset);
  if (!soul || state.coins < soul.requiredCoin) return state;

  let next: EngineState = {
    ...state,
    coins: state.coins - soul.requiredCoin,
    ownedSouls: [...state.ownedSouls, soulAsset],
    soulOffers: state.soulOffers.filter((a) => a !== soulAsset),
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

/** 灵魂酒吧离开：推进关卡（spec §1 晋级条件检查，数据已证实） */
export function leaveSoulBar(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'soulBar') return state;
  const level = levels[state.levelIndex] ?? levels[0];
  const isFinalRoundOfLevel = state.roundIndex >= level.rounds.length - 1;

  let nextLevelIndex = state.levelIndex;
  let nextRoundIndex = state.roundIndex + 1;
  if (isFinalRoundOfLevel) {
    // spec §1 晋级条件：钥匙/批准/胜场（数据已证实）
    const nextLevel = levels[state.levelIndex + 1];
    if (nextLevel) {
      const hasKeys = nextLevel.advanceKeyItems.every((k) => state.keyItems.includes(k));
      const scriptOk = !nextLevel.requireScriptApproval; // 实现注：脚本批准属剧情层，默认放行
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

  const glasses = dealTable(state.unlockedDrinks, emptyModifiers(), random, asm);
  return {
    ...state,
    phase: 'playDrinkToBoard',
    levelIndex: nextLevelIndex,
    roundIndex: nextRoundIndex,
    turnCount: 1,
    bartenderAlcohol: 0,
    bartenderLimit: computeBartenderLimit(nextLevelIndex, nextRoundIndex, state.difficulty),
    modifiers: emptyModifiers(),
    glasses,
    playerGlassIds: [],
    bartenderGlassIds: [],
    proposedRules: [],
    winner: null,
    log: [...state.log, `进入关卡 ${nextLevelIndex + 1} 第 ${nextRoundIndex + 1} 轮`],
  };
}
