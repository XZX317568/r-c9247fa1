import { extractedDrinks } from './gameData';

export type Phase = 'intro' | 'choose' | 'reveal' | 'result' | 'gameOver';
export type Winner = 'player' | 'goddess' | 'draw' | null;
export type Drink = {
  id: number;
  name: string;
  alcohol: number;
  trick?: 'safe' | 'strong' | 'reverse';
  sourceAsset: string;
};

export type GameState = {
  phase: Phase;
  playerAlcohol: number;
  goddessAlcohol: number;
  playerLimit: number;
  goddessLimit: number;
  round: number;
  currentTurn: 'player' | 'goddess';
  roundStarter: 'player' | 'goddess';
  selectedGlass: number | null;
  goddessGlass: number | null;
  glasses: Drink[];
  lastMessage: string;
  winner: Winner;
};

// Values and effects are intentionally provisional until Unreal properties can be decoded.
const makeGlasses = (): Drink[] => extractedDrinks.slice(0, 5).map((source, id) => ({
  id,
  name: source.displayName,
  alcohol: source.alcohol,
  trick: source.trick,
  sourceAsset: source.sourceAsset,
}));

function randomIndex(length: number, random: () => number): number {
  const roll = random();
  const safeRoll = Number.isFinite(roll) ? Math.min(Math.max(roll, 0), 1 - Number.EPSILON) : 0;
  return Math.floor(safeRoll * length);
}

export function newGame(): GameState {
  return {
    phase: 'intro',
    playerAlcohol: 0,
    goddessAlcohol: 0,
    playerLimit: 8,
    goddessLimit: 8,
    round: 1,
    currentTurn: 'player',
    roundStarter: 'player',
    selectedGlass: null,
    goddessGlass: null,
    glasses: makeGlasses(),
    lastMessage: '今晚的第一杯，由你来决定。',
    winner: null,
  };
}

export function startGame(state: GameState, coin: number, random = Math.random): GameState {
  const firstTurn = coin % 2 ? 'player' : 'goddess';
  const firstGoddessGlass = firstTurn === 'goddess'
    ? state.glasses[randomIndex(state.glasses.length, random)].id
    : null;
  return {
    ...state,
    phase: 'choose',
    currentTurn: firstTurn,
    roundStarter: firstTurn,
    goddessGlass: firstGoddessGlass,
    lastMessage: firstTurn === 'player'
      ? '硬币落定：你先选。'
      : '硬币落定：女神先手落杯，按下按钮后轮到你。',
  };
}

export function giveTurnToPlayer(state: GameState): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'goddess' || state.goddessGlass === null) return state;
  return {
    ...state,
    currentTurn: 'player',
    lastMessage: '女神已经先手落杯。挑一杯不同的酒，确认后揭晓。',
  };
}

export function selectGlass(state: GameState, id: number): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'player'
    || id === state.goddessGlass
    || !state.glasses.some((glass) => glass.id === id)) {
    return state;
  }

  if (state.selectedGlass === id) {
    return { ...state, selectedGlass: null, lastMessage: '已取消选择。挑好后再确认碰杯。' };
  }

  const selected = state.glasses.find((glass) => glass.id === id)!;
  return {
    ...state,
    selectedGlass: id,
    lastMessage: `你选了${selected.name}。确认后揭晓双方酒杯。`,
  };
}

export function confirmSelection(state: GameState): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'player' || state.selectedGlass === null) return state;
  return { ...state, phase: 'reveal', lastMessage: '酒杯已经锁定，准备揭晓。' };
}

export function resolveRound(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'reveal' || state.selectedGlass === null) return state;

  const chosen = state.glasses.find((glass) => glass.id === state.selectedGlass);
  const opponentPool = state.glasses.filter((glass) => glass.id !== state.selectedGlass);
  if (!chosen || opponentPool.length === 0) return state;

  const preselected = state.goddessGlass === null
    ? undefined
    : opponentPool.find((glass) => glass.id === state.goddessGlass);
  const goddessDrink = preselected ?? opponentPool[randomIndex(opponentPool.length, random)];
  const playerAlcohol = state.playerAlcohol + chosen.alcohol;
  const goddessAlcohol = state.goddessAlcohol + goddessDrink.alcohol;
  const playerOverLimit = playerAlcohol > state.playerLimit;
  const goddessOverLimit = goddessAlcohol > state.goddessLimit;
  const phase: Phase = playerOverLimit || goddessOverLimit ? 'gameOver' : 'result';
  const winner: Winner = playerOverLimit && goddessOverLimit
    ? 'draw'
    : playerOverLimit
      ? 'goddess'
      : goddessOverLimit
        ? 'player'
        : null;

  const lastMessage = winner === 'draw'
    ? `你喝了${chosen.name}，女神喝了${goddessDrink.name}。两人都醉倒了，这局平手。`
    : winner === 'goddess'
      ? `${chosen.name} 后劲太强，你先醉倒了。`
      : winner === 'player'
        ? `女神喝到了${goddessDrink.name}，她终于撑不住了。`
        : `你喝了${chosen.name}；女神拿起了${goddessDrink.name}。下一轮继续。`;
  const nextStarter = state.roundStarter === 'player' ? 'goddess' : 'player';

  return {
    ...state,
    phase,
    playerAlcohol,
    goddessAlcohol,
    currentTurn: nextStarter,
    roundStarter: nextStarter,
    selectedGlass: null,
    goddessGlass: state.goddessGlass ?? goddessDrink.id,
    lastMessage,
    winner,
  };
}

export function nextRound(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'result') return state;
  const glasses = makeGlasses();
  const goddessGlass = state.roundStarter === 'goddess'
    ? glasses[randomIndex(glasses.length, random)].id
    : null;
  return {
    ...state,
    phase: 'choose',
    round: state.round + 1,
    currentTurn: state.roundStarter,
    selectedGlass: null,
    goddessGlass,
    glasses,
    lastMessage: state.roundStarter === 'player'
      ? '新一轮开始，这次你先选。'
      : '新一轮开始，女神先手落杯；按下按钮后轮到你。',
  };
}
