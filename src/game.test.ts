import { describe, expect, it } from 'vitest';
import {
  confirmSelection,
  giveTurnToPlayer,
  newGame,
  nextRound,
  resolveRound,
  selectGlass,
  startGame,
} from './game';

function readyToReveal(glassId = 0) {
  return confirmSelection(selectGlass(startGame(newGame(), 1), glassId));
}

describe('core drink-off prototype', () => {
  it('starts with the coin-toss winner choosing first', () => {
    expect(startGame(newGame(), 1).currentTurn).toBe('player');
    const goddessStarts = startGame(newGame(), 2, () => 0);
    expect(goddessStarts.currentTurn).toBe('goddess');
    expect(goddessStarts.goddessGlass).toBe(0);
  });

  it('lets the goddess preselect before handing the turn to the player', () => {
    const state = startGame(newGame(), 2, () => 0);
    expect(giveTurnToPlayer(state).currentTurn).toBe('player');
    expect(giveTurnToPlayer(state).lastMessage).toContain('女神已经先手落杯');
    expect(giveTurnToPlayer(startGame(newGame(), 1))).toEqual(startGame(newGame(), 1));
  });

  it('requires a valid selection before confirming the reveal', () => {
    const ready = startGame(newGame(), 1);
    expect(confirmSelection(ready)).toBe(ready);
    expect(selectGlass(newGame(), 1).phase).toBe('intro');
    expect(selectGlass(ready, 999)).toBe(ready);
    expect(selectGlass(ready, 0).phase).toBe('choose');
    expect(confirmSelection(selectGlass(ready, 0)).phase).toBe('reveal');
  });

  it('prevents selecting the goddess cup when she has the first move', () => {
    const state = giveTurnToPlayer(startGame(newGame(), 2, () => 0));
    expect(selectGlass(state, state.goddessGlass!)).toBe(state);
    expect(selectGlass(state, 1).selectedGlass).toBe(1);
    const result = resolveRound(confirmSelection(selectGlass(state, 1)), () => 1);
    expect(result.goddessAlcohol).toBe(0);
  });

  it('allows the player to change or clear their selection before confirming', () => {
    const first = selectGlass(startGame(newGame(), 1), 0);
    expect(selectGlass(first, 1).selectedGlass).toBe(1);
    expect(selectGlass(first, 0).selectedGlass).toBeNull();
  });

  it('resolves against a different glass and increments the round only on continue', () => {
    const result = resolveRound(readyToReveal(0), () => 0);
    expect(result.phase).toBe('result');
    expect(result.playerAlcohol).toBe(0);
    expect(result.goddessAlcohol).toBe(1);
    expect(result.round).toBe(1);
    expect(nextRound(result, () => 0).phase).toBe('choose');
    expect(nextRound(result, () => 0).round).toBe(2);
    expect(nextRound(result, () => 0).currentTurn).toBe('goddess');
  });

  it('ends the game when the player exceeds the limit', () => {
    const state = { ...readyToReveal(2), playerAlcohol: 7 };
    const result = resolveRound(state, () => 0);
    expect(result.phase).toBe('gameOver');
    expect(result.winner).toBe('goddess');
  });

  it('ends the game when the goddess exceeds the limit', () => {
    const state = { ...readyToReveal(0), goddessAlcohol: 7 };
    const result = resolveRound(state, () => 1);
    expect(result.phase).toBe('gameOver');
    expect(result.winner).toBe('player');
  });

  it('reports a draw if both players exceed the limit in the same round', () => {
    const state = { ...readyToReveal(2), playerAlcohol: 7, goddessAlcohol: 7 };
    const result = resolveRound(state, () => 1);
    expect(result.phase).toBe('gameOver');
    expect(result.winner).toBe('draw');
  });

  it('safely clamps an out-of-range random value', () => {
    const result = resolveRound(readyToReveal(0), () => 1);
    expect(result.phase).toBe('result');
    expect(result.goddessAlcohol).toBe(3);
  });

  it('does not allow advancing from a non-result phase', () => {
    const state = startGame(newGame(), 1);
    expect(nextRound(state)).toBe(state);
  });
});
