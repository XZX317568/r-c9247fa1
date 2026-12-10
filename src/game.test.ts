import { describe, expect, it } from 'vitest';
import { newGame, nextRound, resolveRound, selectGlass, startGame } from './game';

describe('core drink-off prototype', () => {
  it('coin toss starts a player turn on odd results', () => {
    expect(startGame(newGame(), 1).currentTurn).toBe('player');
    expect(startGame(newGame(), 2).currentTurn).toBe('goddess');
  });
  it('allows selection only during the player choice phase', () => {
    const ready = startGame(newGame(), 1);
    expect(ready.glasses[0].sourceAsset).toBe('DA_Drink_0010');
    expect(selectGlass(ready, 1).phase).toBe('reveal');
    expect(selectGlass(newGame(), 1).phase).toBe('intro');
  });
  it('resolves a round and starts the next one', () => {
    const ready = selectGlass(startGame(newGame(), 1), 0);
    const result = resolveRound(ready, () => 0);
    expect(result.phase).toBe('result');
    expect(result.playerAlcohol).toBe(0);
    expect(nextRound(result).phase).toBe('choose');
  });
  it('ends the game when the player exceeds the alcohol limit', () => {
    const state = { ...startGame(newGame(), 1), playerAlcohol: 7 };
    const result = resolveRound(selectGlass(state, 2), () => 0);
    expect(result.phase).toBe('gameOver');
    expect(result.winner).toBe('goddess');
  });
});
