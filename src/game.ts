import {
  allDrinks,
  allLevels,
  allPlayerSkills,
  allSouls,
  drinkByAsset,
  famSkillByAsset,
  mainRule,
  playerSkillByAsset,
  soulByAsset,
  type DrinkDefinition,
  type PlayerSkillDefinition,
} from './gameData';

export type Phase = 'intro' | 'choose' | 'reveal' | 'result' | 'shop' | 'gameOver' | 'victory';
export type Difficulty = 'normal' | 'hard';
export type Winner = 'player' | 'goddess' | 'draw' | null;

export type TableGlass = {
  id: number;
  asset: string;
  name: string;
  alcohol: number;
  baseAlcohol: number;
  icon: string | null;
  revealed: boolean;
  multiplied: boolean;
  attachedSkill: string | null;
};

export type GameState = {
  phase: Phase;
  difficulty: Difficulty;
  levelIndex: number; // 0..4 (DA_GameLevel_01..05)
  roundIndex: number; // 0..rounds.length-1 within current level
  turnCount: number;
  playerAlcohol: number;
  goddessAlcohol: number;
  playerLimit: number;
  goddessLimit: number;
  coins: number;
  toleranceShield: number;
  currentTurn: 'player' | 'goddess';
  roundStarter: 'player' | 'goddess';
  selectedGlass: number | null;
  goddessGlass: number | null;
  glasses: TableGlass[];
  unlockedDrinks: string[];
  playerHandSkills: string[];
  ownedSouls: string[];
  shopOffers: string[];
  unlockedEndings: string[];
  activeBgm: string | null;
  lastFamSkill: string | null;
  lastMessage: string;
  winner: Winner;
};

function clampRoll(random: () => number): number {
  const r = random();
  return Number.isFinite(r) ? Math.min(Math.max(r, 0), 1 - Number.EPSILON) : 0;
}

function pickWeighted<T extends { weight: number }>(items: T[], random: () => number): T {
  const total = items.reduce((sum, item) => sum + Math.max(0, item.weight), 0);
  if (total <= 0) return items[0];
  let roll = clampRoll(random) * total;
  for (const item of items) {
    roll -= Math.max(0, item.weight);
    if (roll < 0) return item;
  }
  return items[items.length - 1];
}

function pickRandom<T>(items: T[], random: () => number): T {
  return items[Math.floor(clampRoll(random) * items.length)];
}

export function resolveBattleBgm(levelIndex: number, maxAlcohol: number): string | null {
  const level = allLevels[levelIndex] ?? allLevels[0];
  if (!level || level.battleBgmByAlcohol.length === 0) return null;
  let chosen = level.battleBgmByAlcohol[0].sound;
  for (const entry of level.battleBgmByAlcohol) {
    if (maxAlcohol >= entry.minAlcohol) chosen = entry.sound;
  }
  return chosen;
}

export function computeGoddessLimit(levelIndex: number, roundIndex: number, difficulty: Difficulty): number {
  const level = allLevels[levelIndex] ?? allLevels[0];
  const round = level?.rounds[roundIndex] ?? level?.rounds[0];
  const base = round?.famAlcoholMax ?? 12;
  return difficulty === 'hard' ? Math.round(base * mainRule.hardFamAlcoholMultiplier) : base;
}

function applyTransformRule(drink: DrinkDefinition, unlockedDrinks: string[], random: () => number): DrinkDefinition {
  for (const rule of mainRule.transformRules) {
    if (rule.sourceDrink !== drink.asset || !rule.targetDrink) continue;
    if (rule.requireTargetUnlocked && !unlockedDrinks.includes(rule.targetDrink)) continue;
    if (clampRoll(random) * 100 < rule.rate) {
      return drinkByAsset.get(rule.targetDrink) ?? drink;
    }
  }
  return drink;
}

export function dealTableGlasses(unlockedDrinks: string[], random = Math.random): TableGlass[] {
  const pattern = pickWeighted(mainRule.deckPatterns, random);
  const pool = unlockedDrinks
    .map((asset) => drinkByAsset.get(asset))
    .filter((d): d is DrinkDefinition => d !== undefined && !d.drawOnlyByTransform);

  const weakPool = pool.filter((d) => d.alcohol <= 2);
  const strongPool = pool.filter((d) => d.alcohol > 2);
  const fallbackWeak = drinkByAsset.get('DA_Drink_0010') ?? allDrinks[0];
  const fallbackStrong = drinkByAsset.get('DA_Drink_0020') ?? allDrinks[1] ?? allDrinks[0];

  const chosen: DrinkDefinition[] = [];
  for (let i = 0; i < pattern.strongCount; i += 1) {
    const base = strongPool.length > 0 ? pickRandom(strongPool, random) : fallbackStrong;
    chosen.push(applyTransformRule(base, unlockedDrinks, random));
  }
  for (let i = 0; i < pattern.weakCount; i += 1) {
    const base = weakPool.length > 0 ? pickRandom(weakPool, random) : fallbackWeak;
    chosen.push(applyTransformRule(base, unlockedDrinks, random));
  }

  // Fisher-Yates shuffle
  for (let i = chosen.length - 1; i > 0; i -= 1) {
    const j = Math.floor(clampRoll(random) * (i + 1));
    [chosen[i], chosen[j]] = [chosen[j], chosen[i]];
  }

  return chosen.map((drink, id) => {
    const skillEntry = drink.additionalSkills.length > 0
      ? pickWeighted(drink.additionalSkills, random)
      : null;
    return {
      id,
      asset: drink.asset,
      name: drink.name,
      alcohol: drink.alcohol,
      baseAlcohol: drink.alcohol,
      icon: drink.icon,
      revealed: false,
      multiplied: false,
      attachedSkill: skillEntry?.skill ?? null,
    };
  });
}

function drawShopOffers(ownedSouls: string[], random: () => number): string[] {
  const available = allSouls.filter((s) => !ownedSouls.includes(s.asset) && s.drawWeight > 0);
  const offers: string[] = [];
  const pool = [...available];
  while (offers.length < 3 && pool.length > 0) {
    const weighted = pool.map((s) => ({ soul: s, weight: s.drawWeight }));
    const picked = pickWeighted(weighted, random).soul;
    offers.push(picked.asset);
    const idx = pool.findIndex((s) => s.asset === picked.asset);
    if (idx >= 0) pool.splice(idx, 1);
  }
  return offers;
}

export function newGame(difficulty: Difficulty = 'normal', unlockedEndings: string[] = [], random = Math.random): GameState {
  const unlockedDrinks = [...mainRule.initialUnlockedDrinks];
  const goddessLimit = computeGoddessLimit(0, 0, difficulty);
  return {
    phase: 'intro',
    difficulty,
    levelIndex: 0,
    roundIndex: 0,
    turnCount: 1,
    playerAlcohol: 0,
    goddessAlcohol: 0,
    playerLimit: mainRule.initialAlcoholMax,
    goddessLimit,
    coins: 0,
    toleranceShield: 0,
    currentTurn: 'player',
    roundStarter: 'player',
    selectedGlass: null,
    goddessGlass: null,
    glasses: dealTableGlasses(unlockedDrinks, random),
    unlockedDrinks,
    playerHandSkills: ['DA_SkillItemV2_0001', 'DA_SkillItemV2_0002'],
    ownedSouls: [],
    shopOffers: [],
    unlockedEndings: [...unlockedEndings],
    activeBgm: resolveBattleBgm(0, 0),
    lastFamSkill: null,
    lastMessage: `欢迎来到地狱酒馆（第 1 关 · ${difficulty === 'hard' ? '困难' : '普通'}）。掷硬币决定先手。`,
    winner: null,
  };
}

export function startGame(state: GameState, coin: number, random = Math.random): GameState {
  const firstTurn = coin % 2 ? 'player' : 'goddess';
  const glasses = dealTableGlasses(state.unlockedDrinks, random);
  const goddessGlass = firstTurn === 'goddess' ? pickRandom(glasses, random).id : null;
  return {
    ...state,
    phase: 'choose',
    currentTurn: firstTurn,
    roundStarter: firstTurn,
    selectedGlass: null,
    goddessGlass,
    glasses,
    lastMessage: firstTurn === 'player'
      ? '硬币落定：你先手。可先发动技能，或直接挑一杯酒。'
      : '硬币落定：女神先手落杯。按下下方按钮后轮到你。',
  };
}

export function giveTurnToPlayer(state: GameState): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'goddess' || state.goddessGlass === null) return state;
  return {
    ...state,
    currentTurn: 'player',
    lastMessage: '女神已先手锁定一杯。挑一杯不同的酒，或发动你的技能。',
  };
}

export function selectGlass(state: GameState, id: number): GameState {
  if (
    state.phase !== 'choose'
    || state.currentTurn !== 'player'
    || id === state.goddessGlass
    || !state.glasses.some((g) => g.id === id)
  ) {
    return state;
  }
  if (state.selectedGlass === id) {
    return { ...state, selectedGlass: null, lastMessage: '已取消选择。挑好后再确认碰杯。' };
  }
  const glass = state.glasses.find((g) => g.id === id)!;
  const label = glass.revealed ? `${glass.name}（酒精度 ${glass.alcohol >= 0 ? '+' : ''}${glass.alcohol}）` : `第 ${id + 1} 号酒杯`;
  return {
    ...state,
    selectedGlass: id,
    lastMessage: `已选中 ${label}。点击「确认并揭晓」干杯。`,
  };
}

export function usePlayerSkill(state: GameState, skillAsset: string, targetGlassId?: number, random = Math.random): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'player') return state;
  const handIdx = state.playerHandSkills.indexOf(skillAsset);
  if (handIdx < 0) return state;
  const skill: PlayerSkillDefinition | undefined = playerSkillByAsset.get(skillAsset)
    ?? allPlayerSkills.find((s) => s.asset === skillAsset);
  if (!skill) return state;

  const nextHand = [...state.playerHandSkills];
  nextHand.splice(handIdx, 1);

  const effectStr = skill.effects.join(' ');
  const targetId = targetGlassId ?? state.selectedGlass ?? state.glasses.find((g) => g.id !== state.goddessGlass)?.id;

  // 1. 查杯 (CheckGlassAlcohol)
  if (effectStr.includes('CheckGlassAlcohol') || skill.asset === 'DA_SkillItemV2_0001') {
    const target = state.glasses.find((g) => g.id === targetId && !g.revealed)
      ?? state.glasses.find((g) => !g.revealed);
    if (!target) return state;
    const glasses = state.glasses.map((g) => (g.id === target.id ? { ...g, revealed: true } : g));
    return {
      ...state,
      glasses,
      playerHandSkills: nextHand,
      lastMessage: `发动「${skill.name}」：看穿了第 ${target.id + 1} 号酒杯是「${target.name}」（酒精度 ${target.alcohol >= 0 ? '+' : ''}${target.alcohol}）！`,
    };
  }

  // 2. 酒精度翻倍 (MultiplyAlcohol)
  if (effectStr.includes('MultiplyAlcohol') || skill.asset === 'DA_SkillItemV2_0002') {
    const target = state.glasses.find((g) => g.id === targetId) ?? state.glasses[0];
    const glasses = state.glasses.map((g) => (g.id === target.id ? { ...g, alcohol: g.alcohol * 2, multiplied: true } : g));
    return {
      ...state,
      glasses,
      playerHandSkills: nextHand,
      lastMessage: `发动「${skill.name}」：第 ${target.id + 1} 号酒杯的酒精效果已翻倍！`,
    };
  }

  // 3. 提升酒量上限 (AddAlcoholMax)
  if (effectStr.includes('AddAlcoholMax')) {
    return {
      ...state,
      playerLimit: state.playerLimit + 2,
      playerHandSkills: nextHand,
      lastMessage: `发动「${skill.name}」：你的酒量上限提升了 2 点（当前上限 ${state.playerLimit + 2}）！`,
    };
  }

  // 4. 耐受护盾 (Tolerance)
  if (effectStr.includes('Tolerance')) {
    return {
      ...state,
      toleranceShield: state.toleranceShield + 2,
      playerHandSkills: nextHand,
      lastMessage: `发动「${skill.name}」：获得 2 点酒精耐受护盾，抵消下一次醉意。`,
    };
  }

  // 5. 硬币恢复 (RecoverByCoinFlip)
  if (effectStr.includes('RecoverByCoinFlip')) {
    const heads = clampRoll(random) < 0.5;
    const recovered = heads ? Math.min(state.playerAlcohol, 3) : 0;
    return {
      ...state,
      playerAlcohol: state.playerAlcohol - recovered,
      playerHandSkills: nextHand,
      lastMessage: heads
        ? `发动「${skill.name}」：硬币正面！醒酒恢复了 ${recovered} 点醉意。`
        : `发动「${skill.name}」：硬币反面，未能醒酒。`,
    };
  }

  // 默认技能效果：醒酒 1 点并揭示一杯
  const hidden = state.glasses.find((g) => !g.revealed);
  const glasses = hidden
    ? state.glasses.map((g) => (g.id === hidden.id ? { ...g, revealed: true } : g))
    : state.glasses;
  return {
    ...state,
    glasses,
    playerAlcohol: Math.max(0, state.playerAlcohol - 1),
    playerHandSkills: nextHand,
    lastMessage: `发动「${skill.name}」：醉意 -1${hidden ? `，并看穿了第 ${hidden.id + 1} 号酒杯` : ''}。`,
  };
}

export function confirmSelection(state: GameState): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'player' || state.selectedGlass === null) return state;
  return { ...state, phase: 'reveal', lastMessage: '酒杯已锁定，准备干杯揭晓！' };
}

export function resolveRound(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'reveal' || state.selectedGlass === null) return state;
  const chosen = state.glasses.find((g) => g.id === state.selectedGlass);
  const opponentPool = state.glasses.filter((g) => g.id !== state.selectedGlass);
  if (!chosen || opponentPool.length === 0) return state;

  const preselected = state.goddessGlass !== null
    ? opponentPool.find((g) => g.id === state.goddessGlass)
    : undefined;
  const goddessDrink = preselected ?? pickRandom(opponentPool, random);

  // 女神技能触发（按关卡权重有 30% 概率触发）
  const level = allLevels[state.levelIndex] ?? allLevels[0];
  let famSkillNotice = '';
  let lastFamSkill: string | null = null;
  let extraPlayerAlcohol = 0;
  if (level?.famSkillItems.length > 0 && clampRoll(random) < 0.3) {
    const pickedFam = pickWeighted(level.famSkillItems, random);
    const famDef = pickedFam.skill ? famSkillByAsset.get(pickedFam.skill) : null;
    if (famDef) {
      lastFamSkill = famDef.name;
      extraPlayerAlcohol = 1;
      famSkillNotice = ` 女神发动「${famDef.name}」（额外 +1 醉意）！`;
    }
  }

  let playerDelta = chosen.alcohol + extraPlayerAlcohol;
  let nextShield = state.toleranceShield;
  if (playerDelta > 0 && nextShield > 0) {
    const absorbed = Math.min(playerDelta, nextShield);
    playerDelta -= absorbed;
    nextShield -= absorbed;
  }

  const playerAlcohol = Math.max(0, state.playerAlcohol + playerDelta);
  const goddessAlcohol = Math.max(0, state.goddessAlcohol + goddessDrink.alcohol);
  const playerOver = playerAlcohol >= state.playerLimit;
  const goddessOver = goddessAlcohol >= state.goddessLimit;

  const revealedGlasses = state.glasses.map((g) => (
    g.id === chosen.id || g.id === goddessDrink.id ? { ...g, revealed: true } : g
  ));

  // 喝下酒杯后获得附带技能（手牌上限 4 张）
  const nextHand = [...state.playerHandSkills];
  if (chosen.attachedSkill && nextHand.length < 4) {
    nextHand.push(chosen.attachedSkill);
  }

  const nextStarter = state.roundStarter === 'player' ? 'goddess' : 'player';
  const activeBgm = resolveBattleBgm(state.levelIndex, Math.max(playerAlcohol, goddessAlcohol));

  if (playerOver && goddessOver) {
    const endings = state.unlockedEndings.includes('T_ENDING_000')
      ? state.unlockedEndings
      : [...state.unlockedEndings, 'T_ENDING_000'];
    return {
      ...state,
      phase: 'gameOver',
      playerAlcohol,
      goddessAlcohol,
      toleranceShield: nextShield,
      glasses: revealedGlasses,
      playerHandSkills: nextHand,
      unlockedEndings: endings,
      activeBgm,
      lastFamSkill,
      winner: 'draw',
      lastMessage: `你喝了「${chosen.name}」，女神喝了「${goddessDrink.name}」。${famSkillNotice}双双醉倒，本局平手！`,
    };
  }

  if (playerOver) {
    const endings = state.unlockedEndings.includes('T_ENDING_010')
      ? state.unlockedEndings
      : [...state.unlockedEndings, 'T_ENDING_010'];
    return {
      ...state,
      phase: 'gameOver',
      playerAlcohol,
      goddessAlcohol,
      toleranceShield: nextShield,
      glasses: revealedGlasses,
      playerHandSkills: nextHand,
      unlockedEndings: endings,
      activeBgm,
      lastFamSkill,
      winner: 'goddess',
      lastMessage: `「${chosen.name}」后劲太强（+${playerDelta}），${famSkillNotice}你先醉倒了！`,
    };
  }

  if (goddessOver) {
    const rewardCoins = 40 + state.levelIndex * 15 + state.roundIndex * 10;
    const isFinalRoundOfFinalLevel = state.levelIndex >= allLevels.length - 1
      && state.roundIndex >= (level?.rounds.length ?? 1) - 1;

    if (isFinalRoundOfFinalLevel) {
      const endingId = state.difficulty === 'hard' ? 'T_ENDING_100' : 'T_ENDING_020';
      const endings = state.unlockedEndings.includes(endingId)
        ? state.unlockedEndings
        : [...state.unlockedEndings, endingId];
      return {
        ...state,
        phase: 'victory',
        playerAlcohol,
        goddessAlcohol,
        toleranceShield: nextShield,
        coins: state.coins + rewardCoins,
        glasses: revealedGlasses,
        playerHandSkills: nextHand,
        unlockedEndings: endings,
        activeBgm,
        lastFamSkill,
        winner: 'player',
        lastMessage: `女神喝下「${goddessDrink.name}」彻底醉倒！恭喜通关全部 5 关，解锁结局！`,
      };
    }

    return {
      ...state,
      phase: 'shop',
      playerAlcohol: Math.max(0, playerAlcohol - 4),
      goddessAlcohol,
      toleranceShield: nextShield,
      coins: state.coins + rewardCoins,
      glasses: revealedGlasses,
      playerHandSkills: nextHand,
      shopOffers: drawShopOffers(state.ownedSouls, random),
      activeBgm: level?.searchBgm ?? activeBgm,
      lastFamSkill,
      winner: 'player',
      lastMessage: `女神喝下「${goddessDrink.name}」醉倒了！获得 ${rewardCoins} 硬币，进入灵魂酒吧补给。`,
    };
  }

  return {
    ...state,
    phase: 'result',
    playerAlcohol,
    goddessAlcohol,
    toleranceShield: nextShield,
    currentTurn: nextStarter,
    roundStarter: nextStarter,
    selectedGlass: null,
    goddessGlass: state.goddessGlass ?? goddessDrink.id,
    glasses: revealedGlasses,
    playerHandSkills: nextHand,
    activeBgm,
    lastFamSkill,
    winner: null,
    lastMessage: `你喝了「${chosen.name}」（${playerDelta >= 0 ? '+' : ''}${playerDelta}），女神喝了「${goddessDrink.name}」（${goddessDrink.alcohol >= 0 ? '+' : ''}${goddessDrink.alcohol}）。${famSkillNotice}`,
  };
}

export function buySoul(state: GameState, soulAsset: string): GameState {
  if (state.phase !== 'shop' || !state.shopOffers.includes(soulAsset)) return state;
  const soul = soulByAsset.get(soulAsset);
  if (!soul || state.coins < soul.requiredCoin || state.ownedSouls.includes(soulAsset)) return state;

  const unlockedDrinks = [...state.unlockedDrinks];
  for (const drinkAsset of soul.unlockDrinks) {
    if (!unlockedDrinks.includes(drinkAsset)) unlockedDrinks.push(drinkAsset);
  }

  const nextLimit = soul.unlockDrinks.length === 0 ? state.playerLimit + 1 : state.playerLimit;
  return {
    ...state,
    coins: state.coins - soul.requiredCoin,
    playerLimit: nextLimit,
    unlockedDrinks,
    ownedSouls: [...state.ownedSouls, soulAsset],
    shopOffers: state.shopOffers.filter((id) => id !== soulAsset),
    lastMessage: `已契约灵魂「${soul.name}」！${soul.unlockDrinks.length > 0 ? '解锁了新酒杯！' : '酒量上限 +1！'}`,
  };
}

export function leaveShopToNextStage(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'shop') return state;
  const currentLevel = allLevels[state.levelIndex] ?? allLevels[0];
  let nextLevelIndex = state.levelIndex;
  let nextRoundIndex = state.roundIndex + 1;
  if (nextRoundIndex >= (currentLevel?.rounds.length ?? 1)) {
    nextLevelIndex = Math.min(allLevels.length - 1, state.levelIndex + 1);
    nextRoundIndex = 0;
  }

  const goddessLimit = computeGoddessLimit(nextLevelIndex, nextRoundIndex, state.difficulty);
  const glasses = dealTableGlasses(state.unlockedDrinks, random);
  return {
    ...state,
    phase: 'choose',
    levelIndex: nextLevelIndex,
    roundIndex: nextRoundIndex,
    turnCount: 1,
    goddessAlcohol: 0,
    goddessLimit,
    currentTurn: 'player',
    roundStarter: 'player',
    selectedGlass: null,
    goddessGlass: null,
    glasses,
    winner: null,
    activeBgm: resolveBattleBgm(nextLevelIndex, state.playerAlcohol),
    lastMessage: `进入第 ${nextLevelIndex + 1} 关 · 第 ${nextRoundIndex + 1} 轮（女神酒量上限 ${goddessLimit}），你先手！`,
  };
}

export function nextRound(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'result') return state;
  const glasses = dealTableGlasses(state.unlockedDrinks, random);
  const goddessGlass = state.roundStarter === 'goddess' ? pickRandom(glasses, random).id : null;
  return {
    ...state,
    phase: 'choose',
    turnCount: state.turnCount + 1,
    currentTurn: state.roundStarter,
    selectedGlass: null,
    goddessGlass,
    glasses,
    lastMessage: state.roundStarter === 'player'
      ? `第 ${state.turnCount + 1} 回合：你先手，请选杯或发动技能。`
      : `第 ${state.turnCount + 1} 回合：女神先手落杯，按下按钮后轮到你。`,
  };
}
