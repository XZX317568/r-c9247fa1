import { describe, expect, it } from 'vitest';
import {
  buySoul,
  computeGoddessLimit,
  confirmSelection,
  giveTurnToPlayer,
  leaveShopToNextStage,
  newGame,
  nextRound,
  resolveBattleBgm,
  resolveRound,
  selectGlass,
  startGame,
  usePlayerSkill,
} from './game';
import { allDrinks, allLevels, allPlayerSkills, allSouls, mainRule } from './gameData';

describe('PUKEY GODDESS SHOT TRICK 1:1 parsed rules engine', () => {
  it('loads real UE5.8 parsed datasets', () => {
    expect(mainRule.initialAlcoholMax).toBe(14);
    expect(allDrinks.length).toBe(12);
    expect(allLevels.length).toBe(5);
    expect(allPlayerSkills.length).toBe(18);
    expect(allSouls.length).toBe(54);
  });

  it('initializes level 1 round 1 with official limits for normal and hard difficulty', () => {
    const normal = newGame('normal', [], () => 0);
    expect(normal.playerLimit).toBe(14);
    expect(normal.goddessLimit).toBe(6);
    expect(normal.glasses.length).toBe(3);

    const hard = newGame('hard', [], () => 0);
    expect(hard.goddessLimit).toBe(Math.round(6 * mainRule.hardFamAlcoholMultiplier));
    expect(computeGoddessLimit(0, 1, 'normal')).toBe(12);
    expect(computeGoddessLimit(0, 2, 'normal')).toBe(18);
  });

  it('switches battle BGM dynamically based on alcohol threshold', () => {
    expect(resolveBattleBgm(0, 0)).toBe('bgm020-1');
    expect(resolveBattleBgm(0, 7)).toBe('bgm020-2');
    expect(resolveBattleBgm(0, 14)).toBe('bgm020-4');
  });

  it('handles coin toss and prevents selecting the goddess preselected glass', () => {
    const goddessFirst = startGame(newGame('normal', [], () => 0), 2, () => 0);
    expect(goddessFirst.currentTurn).toBe('goddess');
    expect(goddessFirst.goddessGlass).not.toBeNull();

    const playerTurn = giveTurnToPlayer(goddessFirst);
    expect(playerTurn.currentTurn).toBe('player');
    expect(selectGlass(playerTurn, playerTurn.goddessGlass!)).toBe(playerTurn);

    const otherId = playerTurn.glasses.find((g) => g.id !== playerTurn.goddessGlass)!.id;
    expect(selectGlass(playerTurn, otherId).selectedGlass).toBe(otherId);
  });

  it('supports real player skills: inspect glass and multiply alcohol', () => {
    const state = startGame(newGame('normal', [], () => 0), 1, () => 0);
    expect(state.glasses[0].revealed).toBe(false);

    const afterInspect = usePlayerSkill(state, 'DA_SkillItemV2_0001', 0, () => 0);
    expect(afterInspect.glasses[0].revealed).toBe(true);
    expect(afterInspect.playerHandSkills.length).toBe(1);

    const baseAlc = afterInspect.glasses[0].alcohol;
    const afterDouble = usePlayerSkill(afterInspect, 'DA_SkillItemV2_0002', 0, () => 0);
    expect(afterDouble.glasses[0].alcohol).toBe(baseAlc * 2);
    expect(afterDouble.glasses[0].multiplied).toBe(true);
  });

  it('transitions to soul shop when goddess gets drunk and advances to next stage', () => {
    const started = startGame(newGame('normal', [], () => 0), 1, () => 0);
    const forced = {
      ...started,
      goddessAlcohol: started.goddessLimit - 1,
      glasses: started.glasses.map((g, idx) => ({ ...g, alcohol: idx === 0 ? 1 : 5 })),
    };
    const resolved = resolveRound(confirmSelection(selectGlass(forced, 0)), () => 0.9);
    expect(resolved.phase).toBe('shop');
    expect(resolved.coins).toBeGreaterThan(0);
    expect(resolved.shopOffers.length).toBeGreaterThan(0);

    const rich = { ...resolved, coins: 999 };
    const offer = rich.shopOffers[0];
    const bought = buySoul(rich, offer);
    expect(bought.ownedSouls).toContain(offer);

    const nextStage = leaveShopToNextStage(bought, () => 0);
    expect(nextStage.phase).toBe('choose');
    expect(nextStage.roundIndex).toBe(1);
    expect(nextStage.goddessLimit).toBe(12);
  });

  it('ends game and unlocks ending when player exceeds alcohol limit', () => {
    const started = startGame(newGame('normal', [], () => 0), 1, () => 0);
    const nearLimit = {
      ...started,
      playerAlcohol: started.playerLimit - 1,
      glasses: started.glasses.map((g) => ({ ...g, alcohol: 5 })),
    };
    const resolved = resolveRound(confirmSelection(selectGlass(nearLimit, 0)), () => 0.9);
    expect(resolved.phase).toBe('gameOver');
    expect(resolved.winner).toBe('goddess');
    expect(resolved.unlockedEndings).toContain('T_ENDING_010');
  });

  it('continues to next turn on non-lethal round resolution', () => {
    const started = startGame(newGame('normal', [], () => 0), 1, () => 0);
    const safeGlasses = {
      ...started,
      glasses: started.glasses.map((g) => ({ ...g, alcohol: 1 })),
    };
    const resolved = resolveRound(confirmSelection(selectGlass(safeGlasses, 0)), () => 0.9);
    expect(resolved.phase).toBe('result');
    const next = nextRound(resolved, () => 0);
    expect(next.phase).toBe('choose');
    expect(next.turnCount).toBe(2);
  });
});
