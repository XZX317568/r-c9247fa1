import { extractedDrinks } from './gameData';

export type Phase = 'intro' | 'coin' | 'choose' | 'reveal' | 'result' | 'gameOver';
export type Drink = { id: number; name: string; alcohol: number; trick?: 'safe' | 'strong' | 'reverse'; sourceAsset: string };
export type GameState = {
  phase: Phase;
  playerAlcohol: number;
  goddessAlcohol: number;
  playerLimit: number;
  goddessLimit: number;
  round: number;
  currentTurn: 'player' | 'goddess';
  selectedGlass: number | null;
  glasses: Drink[];
  lastMessage: string;
  winner: 'player' | 'goddess' | null;
};

// Five real extracted drink asset identifiers are used for the current table preview.
// Their effects are intentionally provisional until cooked properties are decoded.
const makeGlasses = (): Drink[] => extractedDrinks.slice(0, 5).map((source, id) => ({
  id,
  name: source.displayName,
  alcohol: source.alcohol,
  trick: source.trick,
  sourceAsset: source.sourceAsset,
}));

export function newGame(): GameState {
  return {
    phase: 'intro', playerAlcohol: 0, goddessAlcohol: 0,
    playerLimit: 8, goddessLimit: 8, round: 1,
    currentTurn: 'player', selectedGlass: null, glasses: makeGlasses(),
    lastMessage: '今晚的第一杯，由你来决定。', winner: null,
  };
}

export function startGame(state: GameState, coin: number): GameState {
  return { ...state, phase: 'choose', currentTurn: coin % 2 ? 'player' : 'goddess', lastMessage: coin % 2 ? '硬币落定：你先选。' : '硬币落定：女神先选。' };
}

export function selectGlass(state: GameState, id: number): GameState {
  if (state.phase !== 'choose' || state.currentTurn !== 'player' || !state.glasses.some((g) => g.id === id)) return state;
  return { ...state, selectedGlass: id, phase: 'reveal', lastMessage: '酒杯已经选好，看看女神会怎么做。' };
}

export function resolveRound(state: GameState, random = Math.random): GameState {
  if (state.phase !== 'reveal' || state.selectedGlass === null) return state;
  const chosen = state.glasses.find((g) => g.id === state.selectedGlass)!;
  const opponentPool = state.glasses.filter((g) => g.id !== chosen.id);
  const goddessDrink = opponentPool[Math.floor(random() * opponentPool.length)];
  const playerAlcohol = state.playerAlcohol + chosen.alcohol;
  const goddessAlcohol = state.goddessAlcohol + goddessDrink.alcohol;
  const loser = playerAlcohol > state.playerLimit ? 'player' : goddessAlcohol > state.goddessLimit ? 'goddess' : null;
  const outcome = loser === 'player' ? 'player' : loser === 'goddess' ? 'goddess' : null;
  const message = loser === 'player'
    ? `${chosen.name} 后劲太强，你先醉倒了。`
    : loser === 'goddess'
      ? `女神喝到了 ${goddessDrink.name}，她终于撑不住了。`
      : `你喝了 ${chosen.name}；女神拿起了 ${goddessDrink.name}。下一轮继续。`;
  return {
    ...state,
    phase: outcome ? 'gameOver' : 'result',
    playerAlcohol, goddessAlcohol,
    currentTurn: state.currentTurn === 'player' ? 'goddess' : 'player',
    selectedGlass: null,
    round: state.round + 1,
    lastMessage: message,
    winner: outcome === 'player' ? 'goddess' : outcome === 'goddess' ? 'player' : null,
  };
}

export function nextRound(state: GameState): GameState {
  if (state.phase !== 'result') return state;
  return { ...state, phase: 'choose', glasses: makeGlasses(), lastMessage: '新一轮开始，选一杯试试运气。' };
}
