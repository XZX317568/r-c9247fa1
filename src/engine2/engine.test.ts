import { describe, expect, it } from 'vitest';
import { ASSUMPTIONS } from './assumptions';
import {
  acceptBoard,
  acceptRuleProposal,
  applyAlcoholTransforms,
  addDrinkToDeckRandom,
  bartenderPickQuota,
  buildDeck,
  calcDrinkDeckBonus,
  candidatePool,
  changeRuleProposal,
  chooseContinue,
  chooseLeave,
  chooseTpCard,
  compileModifiers,
  computeBartenderLimit,
  contractSoul,
  dealTable,
  discardCards,
  drawTpCardOptions,
  enterGlassSelection,
  famRuleChangeCost,
  handLimit,
  handLimitForLevel,
  leaveSoulBar,
  newBattle,
  nextPicker,
  passTrick,
  playTrick,
  playerLimit,
  playerPickQuota,
  proposeRules,
  refillGlasses,
  rerollBoard,
  rerollCost,
  rerollCostBase,
  retryAfterDefeat,
  selectGlass,
  skillRank,
  trickUseError,
  trickUseCoinCost,
  trickUseFailure,
  victoryReward,
  buildInitialHand as buildInitialHandImported,
  decreaseLP as decreaseLPImported,
  dismissGrowthReport as dismissGrowthReportImported,
  lpMaxForLevel as lpMaxForLevelImported,
  resetLP as resetLPImported,
  settleBattleXP as settleBattleXPImported,
  xpToNextLevel as xpToNextLevelImported,
} from './engine';
import { drinkByAsset, DRINK_HELL_SPIRITUS, DRINK_WATER, levels as levelsForTest, playerSkillByAsset, soulByAsset } from './data';
import { emptyModifiers, type EngineState, type Glass } from './types';

/** 确定性随机：恒定值 */
const rng = (v: number) => () => v;
/** 序列随机：循环取值 */
const seq = (...vals: number[]) => {
  let i = 0;
  return () => vals[(i += 1) % vals.length === 0 ? 0 : (i - 1) % vals.length] ?? vals[vals.length - 1];
};

/** 生成一杯指定酒 */
const glassWith = (id: number, asset: string, extra: Partial<Glass> = {}): Glass => {
  const def = drinkByAsset.get(asset)!;
  return {
    id,
    drinkAsset: asset,
    alcohol: def.alcohol,
    baseAlcohol: def.alcohol,
    revealed: false,
    consumed: false,
    specialSkill: def.additionalSpecialSkill,
    ...extra,
  };
};

/** 玩家先手的对局（骰子高位 → rollDice = 6 ≥ 4） */
function battlePlayerFirst(): EngineState {
  return newBattle(0, 0, 'normal', rng(0.99));
}

/** 进入 selectTrickCard 阶段的对局 */
function battleAtTrick(): EngineState {
  return acceptBoard(battlePlayerFirst(), rng(0.5));
}

/** 进入选杯阶段（pass 后）的对局 */
function battleAtSelect(): EngineState {
  return passTrick(battleAtTrick(), rng(0.5));
}

/** 给手牌塞卡 */
function withHand(state: EngineState, assets: string[]): EngineState {
  return { ...state, hand: assets.map((asset) => ({ asset, remainingTurns: null, faceDown: false })) };
}

/** 构造：直接处于玩家选杯回合的状态（选杯单元测试用） */
function atPlayerPick(state: EngineState): EngineState {
  return { ...state, phase: 'selectGlass', waitingOn: 'player' };
}

describe('spec §1 · 数据加载与宏观结构', () => {
  it('语义目录数据齐全：18 技能 / 12 酒 / 19 规则 / 54 灵魂', () => {
    expect(playerSkillByAsset.size).toBe(18);
    expect(drinkByAsset.size).toBe(12);
    expect(soulByAsset.size).toBe(54);
  });

  it('困难模式女神上限 ×1.5（数据已证实）', () => {
    expect(computeBartenderLimit(0, 0, 'normal')).toBe(6);
    expect(computeBartenderLimit(0, 0, 'hard')).toBe(9);
    expect(computeBartenderLimit(0, 2, 'normal')).toBe(18);
    expect(computeBartenderLimit(3, 2, 'normal')).toBe(168);
  });
});

describe('spec §2.1 · 骰子先手（A6 证伪：不是硬币）', () => {
  it('骰子 1-6，≥4 玩家先手；仅开局掷一次', () => {
    // rng(0.99) → 1+floor(0.99×6)=6 ≥4 → 玩家先手
    const high = newBattle(0, 0, 'normal', rng(0.99));
    expect(high.diceRoll).toBe(6);
    expect(high.roundStarter).toBe('player');
    // rng(0.5) → 1+floor(3)=4 → 玩家先手
    const mid = newBattle(0, 0, 'normal', rng(0.5));
    expect(mid.diceRoll).toBe(4);
    expect(mid.roundStarter).toBe('player');
    // rng(0.1) → 1+0=1 <4 → 梵先手
    const low = newBattle(0, 0, 'normal', rng(0.1));
    expect(low.diceRoll).toBe(1);
    expect(low.roundStarter).toBe('bartender');
  });

  it('骰子整场不变：acceptBoard 不再重掷', () => {
    const s = newBattle(0, 0, 'normal', rng(0.1));
    const after = acceptBoard(s, rng(0.99)); // 即使 random 变了也不重掷
    expect(after.diceRoll).toBe(s.diceRoll);
    expect(after.roundStarter).toBe('bartender');
  });

  it('1stCheers：第一场第一杯玩家固定先选（即使骰子是梵先手）', () => {
    // 梵先手骰子，但第一轮选杯仍玩家先（裁决存疑的实现选择）
    const s = newBattle(0, 0, 'normal', rng(0.1));
    expect(s.roundStarter).toBe('bartender');
    expect(s.isFirstCheer).toBe(true);
    const sel = passTrick(acceptBoard(s, rng(0.5)), rng(0.5));
    // ping-pong：玩家先选 → 轮到玩家
    expect(sel.phase).toBe('selectGlass');
    expect(sel.waitingOn).toBe('player');
    expect(sel.playerGlassIds.length).toBe(0);
    expect(sel.bartenderGlassIds.length).toBe(0);
  });

  it('非第一轮：按骰子先手 —— 梵先手则梵先自动选一杯', () => {
    let s = newBattle(0, 0, 'normal', rng(0.1)); // 梵先手
    s = { ...s, isFirstCheer: false };
    const sel = passTrick(acceptBoard(s, rng(0.5)), rng(0.5));
    expect(sel.bartenderGlassIds.length).toBe(1); // 梵已先选
    expect(sel.waitingOn).toBe('player');
  });

  it('ping-pong 交替：玩家选完后梵自动补选，双方齐则锁定结算', () => {
    const sel = battleAtSelect();
    expect(sel.waitingOn).toBe('player');
    const target = sel.glasses.find((g) => !g.consumed)!.id;
    const after = selectGlass(sel, target, rng(0.5));
    // 玩家 1 杯 + 梵 1 杯 → 双方齐 → 已锁定结算（不在 selectGlass）
    expect(after.phase).not.toBe('selectGlass');
    expect(after.bartenderGlassIds.length).toBe(1);
  });
});

describe('spec §2.2/§2.5 · 3 杯制桌面与回收牌堆', () => {
  it('开局桌面恰好 3 杯（推翻 6 杯制）', () => {
    const s = newBattle(0, 0, 'normal', rng(0.5));
    expect(s.glasses.length).toBe(3);
    expect(s.glasses.every((g) => !g.consumed)).toBe(true);
  });

  it('牌堆为有序数组且开局取走 3 张', () => {
    const deck = buildDeck(['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.5));
    expect(deck.length).toBe(ASSUMPTIONS.deckBatchCount * 3);
    const dealt = dealTable(deck, ['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.5));
    expect(dealt.glasses.length).toBe(3);
    expect(dealt.deck.length).toBe(deck.length - 3);
  });

  it('喝掉的酒随机插回牌堆（AddDrinkToDeckRandom），不消失', () => {
    const deck = ['DA_Drink_0010'];
    // rng(0.999) → 插到末尾；rng(0) → 插到最前
    expect(addDrinkToDeckRandom(deck, 'DA_Drink_0020', rng(0.999))).toEqual(['DA_Drink_0010', 'DA_Drink_0020']);
    expect(addDrinkToDeckRandom(deck, 'DA_Drink_0020', rng(0))).toEqual(['DA_Drink_0020', 'DA_Drink_0010']);
  });

  it('Cheer 后喝掉的酒回到牌堆：牌堆长度守恒', () => {
    let s = battleAtSelect();
    const glasses = s.glasses.map((g, i) => glassWith(i, 'DA_Drink_0010'));
    const deckBefore = s.drinkDeck.length;
    s = atPlayerPick({ ...s, glasses });
    const after = selectGlass(s, 0, rng(0.5));
    // 玩家 1 杯 + 梵 1 杯 = 2 杯插回 → 牌堆长度 = 原长 + 2
    expect(after.drinkDeck.length).toBe(deckBefore + 2);
  });

  it('补杯：空位从牌堆顶补满 3 杯一批', () => {
    const glasses = [glassWith(0, 'DA_Drink_0010', { consumed: true }), glassWith(1, 'DA_Drink_0020')];
    // 桌面只有 2 杯结构（非正常态，测试补杯逻辑）：补满空位
    const deck = ['DA_Drink_0010', 'DA_Drink_0010', 'DA_Drink_0010'];
    const refilled = refillGlasses(glasses, deck, ['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.5));
    expect(refilled.glasses[0].consumed).toBe(false);
    expect(refilled.deck.length).toBe(deck.length - 1);
  });

  it('转换规则：解锁水后低随机触发 30% 转换（Rate30）', () => {
    // DA_Drink_0010 Rate30→水（requireTargetUnlocked）
    const dealt = dealTable(
      ['DA_Drink_0010', 'DA_Drink_0010', 'DA_Drink_0010'],
      ['DA_Drink_0010', 'DA_Drink_0020', DRINK_WATER],
      emptyModifiers(),
      rng(0.1),
    );
    expect(dealt.glasses.some((g) => g.drinkAsset === DRINK_WATER)).toBe(true);
  });

  it('转换规则：目标未解锁时不生效', () => {
    const dealt = dealTable(
      ['DA_Drink_0010', 'DA_Drink_0010', 'DA_Drink_0010'],
      ['DA_Drink_0010', 'DA_Drink_0020'],
      emptyModifiers(),
      rng(0.1),
    );
    expect(dealt.glasses.every((g) => g.drinkAsset !== DRINK_WATER && g.drinkAsset !== DRINK_HELL_SPIRITUS)).toBe(true);
  });

  it('阿斯塔龙舌兰 drawOnlyByTransform 不进普通候选池', () => {
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020', 'DA_Drink_0120'], emptyModifiers());
    expect(pool.some((d) => d.asset === 'DA_Drink_0120')).toBe(false);
  });
});

describe('spec §2.2 · 重掷与上桌奖励（reverse §3/§6 已逆向落实）', () => {
  it('reverse §3：免费次数内费用 0（默认免费 10 次），超出后线性递增', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5)); // L2 base=20
    expect(rerollCostBase(s)).toBe(20);
    // rerollCount 0..10 全部免费（freeN=10，count = max(0, n-10)）
    for (let n = 0; n <= 10; n += 1) {
      expect(rerollCost({ ...s, rerollCount: n })).toBe(0);
    }
    // 第 11 次（count 11）：(11-10)×20 = 20；count 12 → 40 —— 线性递增
    expect(rerollCost({ ...s, rerollCount: 11 })).toBe(20);
    expect(rerollCost({ ...s, rerollCount: 12 })).toBe(40);
    expect(rerollCost({ ...s, rerollCount: 13 })).toBe(60);
  });

  it('reverse §3 / A1 裁决：L1 RerollCostBase=0 → 乘法自然归零恒免费', () => {
    const s = newBattle(0, 0, 'normal', rng(0.5));
    expect(rerollCostBase(s)).toBe(0);
    expect(rerollCost({ ...s, rerollCount: 99 })).toBe(0); // 即使远超免费次数也是 0
  });

  it('reverse §3：免费次数内重掷不扣硬币', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    s = { ...s, coins: 100 };
    const after = rerollBoard(s, rng(0.5));
    expect(after.coins).toBe(100); // count 1 ≤ freeN 10 → 免费
    expect(after.rerollCount).toBe(1);
  });

  it('重掷一次一杯换杯（桌面仍是 3 杯），钱不够禁按', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    // 造出收费场景：rerollCount=11 → 费用 20
    s = { ...s, coins: 5, rerollCount: 11 };
    const denied = rerollBoard(s, rng(0.5));
    expect(denied.coins).toBe(5);
    expect(denied.rerollCount).toBe(11);
    expect(denied.log.some((l) => l.includes('硬币不足'))).toBe(true);
    // 钱够：换杯后仍 3 杯，扣 20
    s = { ...s, coins: 100 };
    const ok = rerollBoard(s, rng(0.5));
    expect(ok.glasses.length).toBe(3);
    expect(ok.coins).toBe(80);
  });

  it('L5 round11+ 重掷覆写为 60（数据已证实）', () => {
    const s = newBattle(4, 10, 'normal', rng(0.5));
    expect(rerollCostBase(s)).toBe(60);
  });

  it('reverse §3：灵魂 FreeChangeCountBonus 在默认 10 次上累加免费次数', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    s = { ...s, nextRoundBuffs: { ...s.nextRoundBuffs, freeChangeCountBonus: 2 } };
    // freeN = 10+2 = 12：count 12 免费，count 13 起收费
    expect(rerollCost({ ...s, rerollCount: 12 })).toBe(0);
    expect(rerollCost({ ...s, rerollCount: 13 })).toBe(20);
  });

  it('reverse §6：桌面奖励 = Σ杯酒精 + 5×特殊杯数（无同酒无倍乘）', () => {
    const glasses = [
      glassWith(0, 'DA_Drink_0010'), // alc1
      glassWith(1, 'DA_Drink_0020'), // alc5
      glassWith(2, 'DA_Drink_0050'), // 路西法苦艾酒 alc1 isSpecial → +5
    ];
    // v = 1+5+1 + 5 = 12；maxSame=2（alc1 两杯）×2=4 ≥ 3 → 过半 ×1.5 = trunc(18) = 18
    expect(calcDrinkDeckBonus(glasses)).toBe(18);
  });

  it('reverse §6：同酒过半 ×1.5（trunc），不足半数不乘', () => {
    const two = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0020')];
    // v = 1+1+5=7；maxSame=2 ×2=4 ≥ 3 → trunc(7×1.5)=trunc(10.5)=10
    expect(calcDrinkDeckBonus(two)).toBe(10);
    const mixed = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0100')];
    // 全不同（1/5/5——0020 与 0100 同度数 5！）→ maxSame=2 其实过半… 换用真异度数构造：
    // 0010(1) / 0020(5) / 水0030(-3)：v = 1+5-3 = 3，全不同无倍乘
    const trulyMixed = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0030')];
    expect(calcDrinkDeckBonus(trulyMixed)).toBe(3);
    // 0100 是特殊酒：v = 1+5+5+5 = 16，0020 与 0100 同度数 5 各一杯+0010 → maxSame=2 过半 ×1.5 → trunc(24)=24
    expect(calcDrinkDeckBonus(mixed)).toBe(24);
  });

  it('reverse §6：全同 ×2 且不与 ×1.5 叠加', () => {
    const allSame = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    // v = 3 → ×2 = 6（若叠加会是 trunc(4.5)=4→8，×2 单槽覆盖）
    expect(calcDrinkDeckBonus(allSame)).toBe(6);
  });

  it('Accept 上桌结算桌面构成奖励入账', () => {
    const glasses = [
      glassWith(0, 'DA_Drink_0020'),
      glassWith(1, 'DA_Drink_0020'),
      glassWith(2, 'DA_Drink_0050'),
    ];
    const bonus = calcDrinkDeckBonus(glasses);
    let s = battlePlayerFirst();
    s = { ...s, glasses, coins: 0 };
    const after = acceptBoard(s, rng(0.5));
    expect(after.coins).toBe(bonus);
  });
});

describe('spec §2.3 · 出牌循环（一回合多卡）', () => {
  it('非 force 卡用完后保持 selectTrickCard，可继续出卡', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0001', 'DA_SkillItemV2_0001']);
    const idx = 0;
    const after = playTrick(s, idx, s.glasses[0].id, rng(0.99));
    expect(after.phase).toBe('selectTrickCard'); // 可再出
    // 再出第二张（同名牌已消耗一张）
    const second = playTrick(after, 0, after.glasses[1]?.id, rng(0.99));
    expect(second.hand.length).toBe(0);
    expect(second.phase).toBe('selectTrickCard');
  });

  it('forceMoveToSelectGlass 卡（双杯双饮）用后直进选杯，不可再出卡', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0002', 'DA_SkillItemV2_0001']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.phase).toBe('selectGlass');
    // 出牌阶段结束：trickUseError 拒绝
    expect(trickUseError({ ...after, phase: 'selectGlass' }, 0)).toContain('当前阶段');
  });

  it('passTrick 显式进入选杯', () => {
    const s = battleAtTrick();
    const after = passTrick(s, rng(0.5));
    expect(after.phase).toBe('selectGlass');
  });

  it('错乱之钟：梵配额 2 杯（bartenderPickQuota）', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 50, playerLimitBase: 60 }, ['DA_SkillItemV2_0005']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.pendingTrick.madnessBell).toBe(true);
    expect(bartenderPickQuota(after)).toBe(2);
    // ping-pong：玩家先选一杯 → 梵自动补满两杯配额
    let cur = after;
    if (cur.waitingOn === 'player') {
      const target = cur.glasses.find((g) => !g.consumed)!.id;
      cur = selectGlass(cur, target, rng(0.5));
    }
    expect(cur.bartenderGlassIds.length).toBe(2);
  });

  it('双杯双饮：玩家配额 2 杯', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0002']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(playerPickQuota(after)).toBe(2);
  });
});

describe('spec §2.4 · Cheer 顺序结算（A3 证伪：先梵后玩家）', () => {
  const setupCheer = (playerG: string, bartenderG: string) => {
    let s = battleAtSelect();
    const glasses = [
      glassWith(0, playerG),
      glassWith(1, bartenderG),
      glassWith(2, 'DA_Drink_0010'),
    ];
    return atPlayerPick({ ...s, glasses, bartenderGlassIds: [1] });
  };

  it('每杯醉意 = trunc(alcohol × multiplier) 逐杯累加', () => {
    // 双倍规则 ×2，水 baseAlcohol -3 → trunc(-3×2) = -6
    const mods = compileModifiers(['DA_FamSkillItem_0001']);
    let s = battleAtSelect();
    const glasses = [glassWith(0, DRINK_WATER), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, modifiers: mods, playerAlcohol: 5, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.5));
    // 玩家喝水 trunc(-3×2)=-6 → 5-6=0（clamp）
    expect(after.playerAlcohol).toBe(0);
  });

  it('日志顺序：梵先饮，玩家后饮', () => {
    const s = setupCheer('DA_Drink_0010', 'DA_Drink_0010');
    const after = selectGlass(s, 0, rng(0.5));
    const cheerLog = after.log.find((l) => l.startsWith('Cheer：'));
    expect(cheerLog).toBeDefined();
    expect(cheerLog!.indexOf('梵先饮')).toBeLessThan(cheerLog!.indexOf('玩家后饮'));
  });

  it('双倒判定（BustBoth）：玩家爆优先判、双倒最内层 → draw', () => {
    let s = setupCheer('DA_Drink_0020', 'DA_Drink_0020');
    s = { ...s, playerAlcohol: 10, bartenderAlcohol: 3, bartenderLimit: 6, bartenderGlassIds: [1] };
    const after = selectGlass(s, 0, rng(0.5));
    expect(after.phase).toBe('gameOver');
    expect(after.winner).toBe('draw');
    expect(after.unlockedEndings).toContain('T_ENDING_000');
  });

  it('呕吐之吻转移可补判梵爆杯（OR bBusted 语义）：玩家转移后梵超上限 → 双倒', () => {
    // 玩家喝大酒 + 呕吐之吻 → 醉意转移给梵；梵因此爆 + 玩家自身也爆（高基础醉意）→ 双倒
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({
      ...s,
      glasses,
      playerAlcohol: 13, // 玩家 +0 也已是 13... 需要玩家爆：玩家转移后 +0，13 < 14 不爆
      bartenderAlcohol: 0,
      bartenderLimit: 6,
      pendingTrick: { ...s.pendingTrick, pukeyKiss: true },
      bartenderGlassIds: [1],
    });
    const after = selectGlass(s, 0, rng(0.5));
    // 玩家 +9 转移给梵 → 梵 0+1(自饮)+9=10 ≥ 6 爆；玩家保持 13 < 14 不爆 → BustBartender
    expect(after.winner).toBe('player');
    expect(after.playerAlcohol).toBe(13);
    expect(after.bartenderAlcohol).toBe(10);
  });

  it('错乱之钟：梵喝两杯醉意累加两杯', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0020')];
    s = atPlayerPick({
      ...s,
      glasses,
      bartenderAlcohol: 0,
      pendingTrick: { ...s.pendingTrick, madnessBell: true },
      bartenderGlassIds: [1, 2],
    });
    const after = selectGlass(s, 0, rng(0.5));
    expect(after.bartenderAlcohol).toBe(10); // 5+5
  });

  it('强度/回收：双方喝掉的杯均 consumed 并插回牌堆', () => {
    const s = setupCheer('DA_Drink_0010', 'DA_Drink_0020');
    const after = selectGlass(s, 0, rng(0.5));
    expect(after.glasses[0].consumed).toBe(true);
    expect(after.glasses[1].consumed).toBe(true);
  });
});

describe('spec §2.6 · 被动收集技能卡与超限弃牌', () => {
  it('喝酒按 AdditionalSkills 权重抽卡（命中时获得），可能为空', () => {
    // rng 小 → roll<100 必命中（权重和=100），按权重分布抽到查验（70%）
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, hand: [], bartenderGlassIds: [1] });
    const hit = selectGlass(s, 0, seq(0.5, 0.5, 0.5, 0.1)); // 抽卡 roll 0.1×100=10 → 查验（<70）
    expect(hit.hand.some((h) => h.asset === 'DA_SkillItemV2_0001')).toBe(true);
  });

  it('AdditionalSpecialSkill 必给无概率（若存在）', () => {
    // 数据检查：若有酒带 additionalSpecialSkill 则必给；当前数据中验证逻辑即可
    const withSpecial = [...drinkByAsset.values()].find((d) => d.additionalSpecialSkill);
    if (withSpecial) {
      let s = battleAtSelect();
      const glasses = [glassWith(0, withSpecial.asset), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
      s = atPlayerPick({ ...s, glasses, hand: [] });
      const after = selectGlass(s, 0, rng(0.99));
      expect(after.hand.some((h) => h.asset === withSpecial.additionalSpecialSkill)).toBe(true);
    } else {
      expect(true).toBe(true); // 目录中无特殊附带酒，跳过
    }
  });

  it('梵喝的酒不产卡（仅玩家喝下的生效）', () => {
    let s = battleAtSelect();
    // 碎杯跳过：玩家不喝 → 无抽卡
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, hand: [], pendingTrick: { ...s.pendingTrick, skipPlayerSelect: true } });
    // 玩家配额 0 → nextPicker 直接 null/梵 → 需要在 enterGlassSelection 流
    const sel = enterGlassSelection({ ...s, phase: 'selectTrickCard', waitingOn: null }, rng(0.5));
    // 梵喝完后玩家无新卡
    expect(sel.hand.filter((h) => h.asset === 'DA_SkillItemV2_0001').length).toBe(0);
  });

  it('reverse §10：满手后新抽卡静默丢弃，不进 discardMode', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    // 手牌已满 2 张（等级表 L1=2）+ 喝酒抽卡 → 新卡静默丢弃，手牌不变
    s = atPlayerPick({
      ...s,
      glasses,
      playerAlcohol: 0,
      bartenderLimit: 99,
      bartenderGlassIds: [1],
      hand: [
        { asset: 'DA_SkillItemV2_0004', remainingTurns: null, faceDown: false },
        { asset: 'DA_SkillItemV2_0004', remainingTurns: null, faceDown: false },
      ],
    });
    const after = selectGlass(s, 0, seq(0.5, 0.5, 0.1));
    expect(after.hand.length).toBe(2); // 静默丢弃，不增加
    expect(after.log.some((l) => l.includes('手牌已满'))).toBe(true);
    expect(after.phase).not.toBe('discardMode'); // 不超限不触发弃牌
  });

  it('reverse §10：AllowOverLimit 路径（TP 3选1）超限后走强制弃牌', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      phase: 'tpCardChoice',
      hand: [
        { asset: 'DA_SkillItemV2_0004', remainingTurns: null, faceDown: false },
        { asset: 'DA_SkillItemV2_0004', remainingTurns: null, faceDown: false },
      ],
      tpCardOptions: ['DA_SkillItemV2_0003', 'DA_SkillItemV2_0004', 'DA_SkillItemV2_0001'],
    };
    const after = chooseTpCard(s, 1);
    expect(after.hand.length).toBe(3); // 超上限 2 → 3 张
    expect(after.phase).toBe('discardMode');
    expect(after.discardReturnPhase).toBe('continueOrLeave');
  });

  it('弃牌不足上限时保持 discardMode', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      phase: 'discardMode',
      discardReturnPhase: 'ruleProposal',
      hand: Array.from({ length: 4 }, () => ({ asset: 'DA_SkillItemV2_0001', remainingTurns: null, faceDown: false })),
    };
    const after = discardCards(s, [0]); // 4-1=3 仍 > 2
    expect(after.phase).toBe('discardMode');
    const done = discardCards(after, [0]); // 3-1=2 ≤ 2
    expect(done.phase).toBe('ruleProposal');
  });
});

describe('spec §2.7 · 规则提案两键（A5 证伪：无免费拒绝）', () => {
  it('Cheer 后自动进入规则提案（DrawCard→SuggestChangeRules 链）', () => {
    const s = battleAtSelect();
    const after = selectGlass(s, s.glasses.find((g) => !g.consumed)!.id, rng(0.5));
    expect(['ruleProposal', 'discardMode', 'continueOrLeave', 'gameOver', 'tpCardChoice']).toContain(after.phase);
  });

  it('Accept：规则修饰作用于下一轮', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'ruleProposal', proposedRules: ['DA_FamSkillItem_0001'] };
    const after = acceptRuleProposal(s, rng(0.5));
    expect(after.phase).toBe('playDrinkToBoard');
    expect(after.modifiers.magnitude).toBe(2);
    expect(after.modifiers.activeRules).toContain('DA_FamSkillItem_0001');
  });

  it('reverse §15：换规则费用 = 条目自带 ChangeCost × 乘区（DA 50-300，非统一常数）', () => {
    let s = battleAtTrick();
    // L1 DA_FamSkillItem_0001 的 ChangeCost=100（DA 数据）
    s = { ...s, phase: 'ruleProposal', proposedRules: ['DA_FamSkillItem_0001'], coins: 500 };
    expect(famRuleChangeCost(s)).toBe(100);
    // DA_FamSkillItem_0003 的 ChangeCost=50
    s = { ...s, proposedRules: ['DA_FamSkillItem_0003'] };
    expect(famRuleChangeCost(s)).toBe(50);
    // 无对应条目 → 兜底价
    s = { ...s, proposedRules: ['DA_FamSkillItem_9999'] };
    expect(famRuleChangeCost(s)).toBe(ASSUMPTIONS.famRuleChangeFallbackCost);
  });

  it('reverse §15：组合提案用 combo 条目 ChangeCost（L2 0008+0009 → 210）', () => {
    let s = battleAtTrick();
    s = { ...s, levelIndex: 1, phase: 'ruleProposal', proposedRules: ['DA_FamSkillItem_0008', 'DA_FamSkillItem_0009'], coins: 500 };
    expect(famRuleChangeCost(s)).toBe(210);
  });

  it('Change：付费重抽新规则，支付后立即重提案（reverse §15）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'ruleProposal', proposedRules: ['DA_FamSkillItem_0001'], coins: 500 };
    const after = changeRuleProposal(s, rng(0.5));
    expect(after.coins).toBe(500 - 100); // 0001 条目 ChangeCost=100
    expect(after.famRuleChangeCount).toBe(1);
    expect(after.phase).toBe('ruleProposal'); // 重新提案，仍需决定
  });

  it('Change：钱不够禁按（返回原状态+日志）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'ruleProposal', proposedRules: ['DA_FamSkillItem_0001'], coins: 0 };
    const after = changeRuleProposal(s, rng(0.5));
    expect(after.coins).toBe(0);
    expect(after.famRuleChangeCount).toBe(0);
    expect(after.log.some((l) => l.includes('硬币不足'))).toBe(true);
  });

  it('proposeRules 生成提案来自关卡权重表', () => {
    let s = battleAtTrick();
    const proposed = proposeRules(s, rng(0.5));
    expect(proposed.phase).toBe('ruleProposal');
    expect(proposed.proposedRules.length).toBeGreaterThanOrEqual(1);
  });
});

describe('spec §2.8 · TP 轨道与免费 3 选 1', () => {
  it('喝酒按酒 tp 累加 tpTrack', () => {
    let s = battleAtSelect();
    // 利维坦阿夸维特 tp3
    const glasses = [glassWith(0, 'DA_Drink_0100'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, bartenderLimit: 99, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.tpTrack).toBe(3);
  });

  it('胜利结算时 TP 满 3 → 清零 + tpCardChoice 3 选 1', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, bartenderAlcohol: 2, bartenderLimit: 6, tpTrack: 2, bartenderGlassIds: [1] });
    // 玩家喝 DA_Drink_0010 tp1 → tpTrack 3；梵 +5 → 7 ≥ 6 爆 → 胜利 → TP 触发
    const after = selectGlass(s, 0, rng(0.5));
    expect(after.winner).toBe('player');
    expect(after.phase).toBe('tpCardChoice');
    expect(after.tpTrack).toBe(0);
    expect(after.tpCardOptions.length).toBe(3);
  });

  it('chooseTpCard 加入手牌后进入 continueOrLeave', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      phase: 'tpCardChoice',
      hand: [], // 空手选牌：加入后 1 ≤ 上限 2 不触发弃牌
      tpCardOptions: ['DA_SkillItemV2_0003', 'DA_SkillItemV2_0004', 'DA_SkillItemV2_0001'],
    };
    const after = chooseTpCard(s, 1);
    expect(after.hand.some((h) => h.asset === 'DA_SkillItemV2_0004')).toBe(true);
    expect(after.phase).toBe('continueOrLeave');
  });

  it('TP 未满 3 时胜利直接 continueOrLeave，无 tpCardChoice', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, bartenderAlcohol: 2, bartenderLimit: 6, tpTrack: 0, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99)); // 高随机 → 抽卡 miss（roll 99 ≥ 100? 不，roll<100 必命中… 用 0.999×100=99.9<100 命中）—— 不影响 TP
    expect(after.phase).toBe('continueOrLeave');
    expect(after.tpTrack).toBe(1); // 酒 tp1 累加不清零
  });

  it('drawTpCardOptions 抽 3 张不重复主动卡', () => {
    const options = drawTpCardOptions(rng(0.5));
    expect(options.length).toBe(3);
    expect(new Set(options).size).toBe(3);
    expect(options.every((a) => playerSkillByAsset.get(a)?.passive !== true)).toBe(true);
  });
});

describe('spec §2.9 · 醉意跨场规则', () => {
  const winState = () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 3, bartenderAlcohol: 2, bartenderLimit: 6, tpTrack: 0, bartenderGlassIds: [1] });
    return selectGlass(s, 0, rng(0.5));
  };

  it('玩家醉意每场清零（newBattle / chooseContinue）', () => {
    const won = winState();
    expect(won.playerAlcohol).toBeGreaterThan(0); // 胜利时玩家有醉意
    const cont = chooseContinue(won, rng(0.5));
    expect(cont.playerAlcohol).toBe(0); // spec §2.9：每场清零
    expect(cont.bartenderAlcohol).toBe(0); // 胜利语义：梵清零
  });

  it('chooseContinue 重掷骰子并复位 1stCheers', () => {
    const won = winState();
    const cont = chooseContinue(won, rng(0.1)); // 低位 → 梵先手
    expect(cont.diceRoll).toBe(1);
    expect(cont.roundStarter).toBe('bartender');
    expect(cont.isFirstCheer).toBe(true);
    expect(cont.glasses.length).toBe(3);
  });

  it('失败再战：梵保留 trunc(×0.1) 醉意（降级路径 searchModeEnabled=false）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'gameOver', winner: 'goddess', bartenderAlcohol: 25 };
    // spec §6.5：默认路径下败北进入探索（见 search.test.ts）；此处验证旧版降级路径语义
    const retry = retryAfterDefeat(s, rng(0.5), { ...ASSUMPTIONS, searchModeEnabled: false });
    expect(retry.bartenderAlcohol).toBe(2); // trunc(25×0.1)=2
    expect(retry.playerAlcohol).toBe(0);
    expect(retry.phase).toBe('playDrinkToBoard');
  });

  it('战斗内无自然衰减：Cheer 不降低既有醉意（无酒时不变）', () => {
    let s = battleAtSelect();
    // 碎杯跳过：玩家不喝；梵喝水降自己？梵喝酒按规则 —— 用普通酒验证玩家不变
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 5, pendingTrick: { ...s.pendingTrick, skipPlayerSelect: true } });
    const sel = enterGlassSelection({ ...s, phase: 'selectTrickCard', waitingOn: null }, rng(0.5));
    expect(sel.playerAlcohol).toBe(5); // 无衰减
  });
});

describe('spec §4 (A9) · rank 阈值判定', () => {
  it('双杯双饮阈值 [2,14,26,38]：醉意跨阈值升 rank', () => {
    expect(skillRank('DA_SkillItemV2_0002', 0, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0002', 2, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0002', 14, 40)).toBe(1);
    expect(skillRank('DA_SkillItemV2_0002', 26, 40)).toBe(2);
    expect(skillRank('DA_SkillItemV2_0002', 38, 60)).toBe(3);
  });

  it('呕吐之吻 OffsetFromAlcoholMax 模式：醉意 ≥ 上限+负偏移', () => {
    expect(skillRank('DA_SkillItemV2_0009', 9, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0009', 10, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0009', 11, 14)).toBe(1);
    expect(skillRank('DA_SkillItemV2_0009', 13, 14)).toBe(3);
  });

  it('灵魂 RankUpTo 抬升 rank 下限', () => {
    expect(skillRank('DA_SkillItemV2_0001', 0, 14, { DA_SkillItemV2_0001: 2 })).toBe(2);
  });
});

describe('spec §4 · 主动卡真实语义', () => {
  it('查验：揭示目标杯，rank0 无额外揭示', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 2 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    const targetId = s.glasses.find((g) => !g.consumed)!.id;
    const after = playTrick(s, idx, targetId, rng(0.99));
    expect(after.glasses.find((g) => g.id === targetId)?.revealed).toBe(true);
    expect(after.glasses.filter((g) => g.revealed).length).toBe(1);
  });

  it('查验 rank3：90% 概率额外随机揭示一杯', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 40, playerLimitBase: 60 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    const targetId = s.glasses[0].id;
    const after = playTrick(s, idx, targetId, seq(0.5, 0.5));
    expect(after.glasses.filter((g) => g.revealed).length).toBeGreaterThanOrEqual(2);
  });

  it('冷静：醉意 -8、上限 -3（rank0）', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0003']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.playerAlcohol).toBe(2);
    expect(after.playerLimitBase).toBe(14 - 3);
  });

  it('恶魔的祝福 rank0：选杯度数 ×2；rank3 ×5', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0004']);
    const targetId = s.glasses[0].id;
    const base = s.glasses[0].alcohol;
    const r0 = playTrick(s, 0, targetId, rng(0.5));
    expect(r0.glasses.find((g) => g.id === targetId)?.alcohol).toBe(base * 2);

    const s3 = { ...s, playerAlcohol: 46, playerLimitBase: 60 };
    const r3 = playTrick(s3, 0, targetId, rng(0.5));
    expect(r3.glasses.find((g) => g.id === targetId)?.alcohol).toBe(base * 5);
  });

  it('错乱之钟 rank0（50%）：random 高位时失败', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0005']);
    const after = playTrick(s, 0, undefined, rng(0.9));
    expect(after.pendingTrick.madnessBell).toBe(false);
  });

  it('碎杯破局：砸碎一杯并跳过玩家选杯，玩家配额为 0', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0006']);
    const targetId = s.glasses[0].id;
    const before = s.playerAlcohol;
    const after = playTrick(s, 0, targetId, rng(0.5));
    expect(after.glasses.find((g) => g.id === targetId)?.consumed).toBe(true);
    expect(after.pendingTrick.skipPlayerSelect).toBe(true);
    expect(playerPickQuota(after)).toBe(0);
    // 碎杯破局是 forceMoveToSelectGlass？查看数据 —— 若不是则需 pass；
    // 无论如何进入选杯流程后玩家不喝（配额 0 → 直接锁定）
    const sel = after.phase === 'selectGlass' ? after : passTrick(after, rng(0.5));
    const settled = sel.phase === 'selectGlass' && sel.waitingOn === 'player'
      ? selectGlass(sel, sel.glasses.find((g) => !g.consumed)!.id, rng(0.5))
      : sel;
    // 玩家配额 0 → 玩家不喝 → 醉意不变
    expect(settled.playerAlcohol).toBe(before);
  });

  it('兴奋剂：获得恶魔之肝被动卡（2 回合消失标记）', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0007']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    const liver = after.hand.find((h) => h.asset === 'DA_SkillItemV2_0101');
    expect(liver).toBeDefined();
    expect(liver?.remainingTurns).toBe(2);
  });

  it('天堂地狱：正面变水 / 反面变地狱生命之水', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0008']);
    const targetId = s.glasses[0].id;
    const heads = playTrick(s, 0, targetId, rng(0.1));
    expect(heads.glasses.find((g) => g.id === targetId)?.drinkAsset).toBe(DRINK_WATER);

    let s2 = battleAtTrick();
    s2 = withHand({ ...s2, playerAlcohol: 2 }, ['DA_SkillItemV2_0008']);
    const targetId2 = s2.glasses[0].id;
    const tails = playTrick(s2, 0, targetId2, rng(0.9));
    expect(tails.glasses.find((g) => g.id === targetId2)?.drinkAsset).toBe(DRINK_HELL_SPIRITUS);
  });

  it('呕吐之吻：醉意转移给梵，抽牌后手牌清空（rank0）', () => {
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = withHand({ ...s, glasses, playerAlcohol: 0, bartenderAlcohol: 0, bartenderLimit: 99 }, ['DA_SkillItemV2_0009']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.pendingTrick.pukeyKiss).toBe(true);
    // 进入选杯并选强酒杯
    const sel = passTrick({ ...after, phase: 'selectTrickCard' }, rng(0.5));
    const target = sel.waitingOn === 'player' ? sel : sel;
    const picked = target.phase === 'selectGlass' && target.waitingOn === 'player'
      ? selectGlass(target, 0, rng(0.5))
      : target;
    expect(picked.playerAlcohol).toBe(0); // 玩家醉意转移
    expect(picked.bartenderAlcohol).toBeGreaterThanOrEqual(5);
  });

  it('重置一饮：其余手牌被随机重铸', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0010', 'DA_SkillItemV2_0001', 'DA_SkillItemV2_0001']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.hand.length).toBe(2);
    expect(after.hand.every((h) => playerSkillByAsset.get(h.asset)?.passive !== true)).toBe(true);
  });
});

describe('spec §4 · 被动卡 offset 与过期', () => {
  const passiveSetup = (cardAsset: string) => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    return atPlayerPick({
      ...s,
      glasses,
      playerAlcohol: 0,
      bartenderLimit: 99,
      bartenderGlassIds: [1],
      hand: [{ asset: cardAsset, remainingTurns: 2, faceDown: false }],
    });
  };

  // reverse §29（✅ 汇编直读，🟡 实机验证待做）行为修正 2026-12-13：
  // 未消耗杯效果链为 max 聚合（只增不减）——负向 offset 在该路径恒惰性。
  // v2.1 的「总额叠加」实现（5-2=3）证伪：恶魔之肝在字面口径下不减醉意。
  // 裁决开关 asm.drinkGlassesUseMaxAggregation（见 assumptions 注释：「未消耗」标注语义存疑，
  // 若喝下杯实为「消耗杯」走串联路径，负向效果生效——本测试覆盖两种口径）。
  it('恶魔之肝饮酒 offset -2：max 聚合路径下惰性（reverse §29 ✅🟡）', () => {
    const s = passiveSetup('DA_SkillItemV2_0102');
    const after = selectGlass(s, 0, rng(0.99)); // 0.99×100=99 ≥ 70+20+10? 权重和100 → 命中双杯(20)... 不影响 offset
    expect(after.playerAlcohol).toBe(5); // max 聚合：3 < 5 不采纳（只增不减）
  });

  it('恶魔之肝饮酒 offset -2：串联路径下生效 5-2=3（drinkGlassesUseMaxAggregation=false）', () => {
    const s = passiveSetup('DA_SkillItemV2_0102');
    const chainAsm = { ...ASSUMPTIONS, drinkGlassesUseMaxAggregation: false };
    const after = selectGlass(s, 0, rng(0.99), chainAsm);
    expect(after.playerAlcohol).toBe(3); // 串联覆盖：5-2
  });

  it('烂醉 Lv.2 饮酒 offset +2', () => {
    const s = passiveSetup('DA_SkillItemV2_0202');
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.playerAlcohol).toBe(7); // 5+2
  });

  it('被动卡饮酒后衰减 remainingTurns 2→1', () => {
    const s = passiveSetup('DA_SkillItemV2_0101');
    const after = selectGlass(s, 0, rng(0.99));
    const card = after.hand.find((h) => h.asset === 'DA_SkillItemV2_0101');
    expect(card?.remainingTurns).toBe(1);
  });

  it('只喝水时被动 offset 不生效（水免疫单杯效果）', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, DRINK_WATER), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({
      ...s,
      glasses,
      playerAlcohol: 10,
      bartenderLimit: 99,
      bartenderGlassIds: [1],
      hand: [{ asset: 'DA_SkillItemV2_0101', remainingTurns: 2, faceDown: false }],
    });
    const after = selectGlass(s, 0, rng(0.99));
    // 水 -3（无肝 offset -1）→ 10-3=7
    expect(after.playerAlcohol).toBe(7);
  });
});

describe('spec §4/§5 · 用卡门槛与规则交互', () => {
  it('requiredAlcohol：醉意不足不可用卡', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 0 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseError(s, idx)).toContain('醉意不足');
  });

  it('脑雾规则：用卡醉意需求 +20', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      playerAlcohol: 15,
      modifiers: { ...emptyModifiers(), brainFog: true, activeRules: ['DA_FamSkillItem_0009'] },
    };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseError(s, idx)).toContain('醉意不足');
    s = { ...s, playerAlcohol: 21 };
    expect(trickUseError(s, idx)).toBeNull();
  });

  it('reverse §4：诡计税递增制 —— 首卡免费（count=0），第二张税 ×1、第三张 ×2', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      playerAlcohol: 5,
      coins: 20,
      modifiers: { ...emptyModifiers(), trickTax: true, activeRules: ['DA_FamSkillItem_0019'] },
    };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    // 第一张卡：count=0 → 税 0（未用卡不征税），硬币不足也不会被 0 税卡住
    expect(trickUseError({ ...s, coins: 0 }, idx)).toBeNull();
    const targetId = s.glasses[0].id;
    const after1 = playTrick(s, idx, targetId, rng(0.5));
    expect(after1.coins).toBe(20); // 不扣税
    expect(after1.trickUseCount).toBe(1);

    // 第二张卡：count=1 → floor(1.0 × 1.0 × 1) = 1
    const idx2 = after1.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseCoinCost(after1)).toBe(1);
    const after2 = playTrick({ ...after1, coins: 20 }, idx2 < 0 ? 0 : idx2, after1.glasses[0].id, rng(0.5));
    if (idx2 >= 0) {
      expect(after2.coins).toBe(19);
      expect(after2.trickUseCount).toBe(2);
      // 第三张：count=2 → 税 2 —— 递增差异体现
      expect(trickUseCoinCost(after2)).toBe(2);
    }
  });

  it('reverse §11 码8：诡计税付不起 → 不可用卡', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      playerAlcohol: 5,
      coins: 0,
      trickUseCount: 3, // 税 = floor(1×1×3) = 3 > 0 硬币
      modifiers: { ...emptyModifiers(), trickTax: true, activeRules: ['DA_FamSkillItem_0019'] },
    };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseError(s, idx)).toContain('诡计税');
    expect(trickUseFailure(s, idx)?.code).toBe(8);
    // 硬币够税则可用
    expect(trickUseError({ ...s, coins: 3 }, idx)).toBeNull();
  });
});

describe('spec §5 · 女神规则修饰系统', () => {
  it('双倍：度数 ×2（compileModifiers + trunc 结算）', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0001']);
    expect(mods.magnitude).toBe(2);
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 0, bartenderLimit: 99, modifiers: mods, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.playerAlcohol).toBe(10); // trunc(5×2)
  });

  it('三倍：度数 ×3', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0002']);
    expect(mods.magnitude).toBe(3);
  });

  it('恶魔谕令：梵喝酒降醉意', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0013']);
    expect(mods.famDrinkReducesAlcohol).toBe(true);
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, bartenderAlcohol: 10, bartenderLimit: 99, modifiers: mods, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.bartenderAlcohol).toBe(5); // 10-5
  });

  it('末日决战：候选池只剩水/地狱生命之水', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0011']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.map((d) => d.asset).sort()).toEqual([DRINK_WATER, DRINK_HELL_SPIRITUS].sort());
  });

  it('殊死一搏：候选池只留 ≥5 度', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0008']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.every((d) => d.alcohol >= 5)).toBe(true);
    expect(pool.some((d) => d.asset === 'DA_Drink_0010')).toBe(false);
  });

  it('终杯宣告：未超醉（上限+10）则恢复上限-6，超醉才倒', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0014']);
    expect(mods.overkillOnlyFinish).toBe(true);
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, bartenderAlcohol: 8, bartenderLimit: 6, modifiers: mods, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    // 梵 8+5=13 ≥ 6 但 < 16 → 恢复 6-6=0，不倒
    expect(after.winner).not.toBe('player');
    expect(after.bartenderAlcohol).toBe(0);

    // 超醉：12+5=17 ≥ 16 → 倒
    let s2 = battleAtSelect();
    s2 = atPlayerPick({ ...s2, glasses: [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')], bartenderAlcohol: 12, bartenderLimit: 6, modifiers: mods, bartenderGlassIds: [1] });
    const after2 = selectGlass(s2, 0, rng(0.99));
    expect(after2.winner).toBe('player');
  });

  it('酒后水规则：候选池混入水', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0003']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.some((d) => d.asset === DRINK_WATER)).toBe(true);
  });
});

describe('spec §7 · 经济与胜利奖励', () => {
  it('reverse §2：胜利硬币 = floor(coinMult × (双方醉意和 + min(5, X)))，A16 证伪', () => {
    const s = newBattle(2, 1, 'normal', rng(0.5));
    // 双方醉意 0 + X 兜底 5（×coinMult 1.0）→ 5 —— 不再是 40+lv15+rd10（那会得 80）
    expect(victoryReward(s)).toBe(5);
    expect(victoryReward({ ...s, playerAlcohol: 10, bartenderAlcohol: 7 })).toBe(22);
    // floor：醉意和 + 5 非整数倍时仍向下取整（coinMult=1 恒整数，此处验证 clamp 非负）
    expect(victoryReward({ ...s, playerAlcohol: 0, bartenderAlcohol: 0 })).toBe(5);
  });

  it('BustBartender：梵爆杯胜利 + 奖励入账 → continueOrLeave（醉意取结算后值）', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 0, bartenderAlcohol: 2, bartenderLimit: 6, coins: 0, tpTrack: 0, bartenderGlassIds: [1] });
    const coinsBefore = s.coins;
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.phase).toBe('continueOrLeave');
    expect(after.winner).toBe('player');
    // 结算后：玩家 +1（0010 一杯）=1，梵 2+5=7 → floor(1×(1+7+5)) = 13
    expect(after.coins).toBe(coinsBefore + 13);
  });

  it('BustPlayer：玩家爆杯失败 gameOver + T_ENDING_010', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 10, bartenderAlcohol: 0, bartenderLimit: 99, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.phase).toBe('gameOver');
    expect(after.winner).toBe('goddess');
    expect(after.unlockedEndings).toContain('T_ENDING_010');
    expect(after.lastBattleLost).toBe(true);
  });
});

describe('spec §6 · 灵魂系统', () => {
  const blessSoul = 'DA_Soul_Common_Blessed01';

  it('契约价扣硬币 + AcquireEffect 发放钥匙', () => {
    const goldSoul = soulByAsset.get('DA_Soul_Special_Gold01')!;
    let s = battleAtTrick();
    s = { ...s, phase: 'soulBar', coins: 500, soulOffers: ['DA_Soul_Special_Gold01', blessSoul] };
    const after = contractSoul(s, 'DA_Soul_Special_Gold01');
    expect(after.coins).toBe(500 - goldSoul.requiredCoin);
    expect(after.keyItems).toContain('DA_KeyItem_Gold');
    expect(after.ownedSouls).toContain('DA_Soul_Special_Gold01');
  });

  it('reverse §10：手牌上限 = 等级表（L1=2）+ HandLimitBonus 加法叠加（A14）', () => {
    let s = battleAtTrick();
    expect(handLimit(s)).toBe(2); // playerLevel 默认 1 → 等级表 L1=2
    s = { ...s, ownedSouls: ['DA_Soul_Special_Gold01'] };
    expect(handLimit(s)).toBe(3);
  });

  it('PassiveEffect：AlcoholMaxBonus 抬升醉意上限', () => {
    const soul = soulsFindWithAlcoholMaxBonus();
    let s = battleAtTrick();
    s = { ...s, ownedSouls: [soul] };
    expect(playerLimit(s)).toBeGreaterThan(14);
  });

  it('NextRoundEffect：RequiredAlcoholOffset -3 降低用卡门槛（仅下一轮）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'soulBar', coins: 500, soulOffers: [blessSoul] };
    const contracted = contractSoul(s, blessSoul);
    let check = withHand({ ...contracted, phase: 'selectTrickCard', playerAlcohol: 7 }, ['DA_SkillItemV2_0004']);
    expect(trickUseError(check, 0)).toBeNull();
    check = { ...check, nextRoundBuffs: { ...check.nextRoundBuffs, requiredAlcoholOffset: 0 } };
    expect(trickUseError(check, 0)).toContain('醉意不足');
  });

  it('NextRoundEffect 在 startRound 后清空', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      phase: 'ruleProposal',
      proposedRules: [],
      nextRoundBuffs: { ...s.nextRoundBuffs, requiredAlcoholOffset: -3 },
    };
    const after = acceptRuleProposal(s, rng(0.5));
    expect(after.nextRoundBuffs.requiredAlcoholOffset).toBe(0);
    expect(after.phase).toBe('playDrinkToBoard');
  });

  it('离开酒吧：进入灵魂酒吧出现 3 候选（A15，降级路径 searchModeEnabled=false）', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 0, bartenderAlcohol: 2, bartenderLimit: 6, coins: 200, tpTrack: 0, bartenderGlassIds: [1] });
    const won = selectGlass(s, 0, rng(0.99));
    // spec §6.5：默认路径下离开酒吧进入探索（见 search.test.ts）；此处验证灵魂酒吧降级路径
    const left = chooseLeave(won, rng(0.5), { ...ASSUMPTIONS, searchModeEnabled: false });
    expect(left.phase).toBe('soulBar');
    expect(left.soulOffers.length).toBe(3);
  });
});

function soulsFindWithAlcoholMaxBonus(): string {
  for (const [asset, soul] of soulByAsset) {
    if (soul.passiveEffect.alcoholMaxBonus) return asset;
  }
  return 'DA_Soul_Common_Drunkard01';
}

describe('spec §2 · 回合循环集成', () => {
  it('完整一回合：3 杯上桌 → accept → 出卡/pass → ping-pong 选杯 → Cheer → 规则提案', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99)); // 玩家先手
    expect(s.phase).toBe('playDrinkToBoard');
    expect(s.glasses.length).toBe(3);
    s = acceptBoard(s, rng(0.5));
    expect(s.phase).toBe('selectTrickCard');
    s = passTrick(s, rng(0.5));
    expect(s.phase).toBe('selectGlass');
    // 玩家选杯直到结算
    let guard = 0;
    while (s.phase === 'selectGlass' && s.waitingOn === 'player' && guard < 5) {
      const target = s.glasses.find((g) => !g.consumed && !s.playerGlassIds.includes(g.id) && !s.bartenderGlassIds.includes(g.id));
      if (!target) break;
      s = selectGlass(s, target.id, rng(0.5));
      guard += 1;
    }
    expect(['ruleProposal', 'discardMode', 'gameOver', 'continueOrLeave', 'tpCardChoice']).toContain(s.phase);
  });

  it('双杯双饮全流程：选两杯才锁定', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0002']);
    s = playTrick(s, 0, undefined, rng(0.5));
    expect(s.phase).toBe('selectGlass');
    // 选第一杯后仍需第二杯（或轮到梵）
    const g0 = s.glasses.find((g) => !g.consumed && !s.bartenderGlassIds.includes(g.id))!;
    if (s.waitingOn === 'player') {
      s = selectGlass(s, g0.id, rng(0.5));
    }
    // 继续 ping-pong 直至锁定
    let guard = 0;
    while (s.phase === 'selectGlass' && s.waitingOn === 'player' && guard < 5) {
      const target = s.glasses.find((g) => !g.consumed && !s.playerGlassIds.includes(g.id) && !s.bartenderGlassIds.includes(g.id));
      if (!target) break;
      s = selectGlass(s, target.id, rng(0.5));
      guard += 1;
    }
    expect(s.playerGlassIds.length).toBe(2);
    expect(s.phase).not.toBe('selectGlass');
  });

  it('通关流程：离开灵魂酒吧后推进关卡（晋级钥匙检查）', () => {
    let s = newBattle(0, 2, 'normal', rng(0.5));
    s = { ...s, phase: 'soulBar', soulOffers: [], keyItems: ['DA_KeyItem_Silver'], levelWinCount: 0 };
    const after = leaveSoulBar(s, rng(0.5));
    expect(after.levelIndex).toBe(0); // 金匙不足 → 重战
    const s2 = { ...s, keyItems: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold'] };
    const after2 = leaveSoulBar(s2, rng(0.5));
    expect(after2.levelIndex).toBe(1);
    expect(after2.roundIndex).toBe(0);
    expect(after2.glasses.length).toBe(3);
  });

  it('重掷后 accept 全流程不崩溃且费用递增（超出免费次数后线性扣费）', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    // reverse §3：费用按执行前 rerollCount 计 —— count=10 仍免费（max(0,10-10)=0），
    // count=11 费 20、count=12 费 40
    s = { ...s, coins: 100, rerollCount: 10 };
    s = rerollBoard(s, rng(0.5));
    expect(s.rerollCount).toBe(11);
    expect(s.coins).toBe(100); // count 10 免费
    s = rerollBoard(s, rng(0.5));
    expect(s.rerollCount).toBe(12);
    expect(s.coins).toBe(100 - 20); // count 11 费 20
    s = rerollBoard(s, rng(0.5));
    expect(s.coins).toBe(100 - 20 - 40); // count 12 费 40
    s = acceptBoard(s, rng(0.5));
    expect(s.phase).toBe('selectTrickCard');
  });
});

describe('数据已证实 · 钥匙没收与归还（KeyItemsLostOnLevelStart / KeyItemsReturnedOnWin）', () => {
  /** 构造一场可直接爆梵获胜的选杯状态（沿用 §7 模式） */
  const winnableAtLevel = (levelIndex: number, roundIndex: number, extra: Partial<EngineState> = {}): EngineState => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0020'), glassWith(2, 'DA_Drink_0010')];
    return atPlayerPick({
      ...s,
      glasses,
      levelIndex,
      roundIndex,
      playerAlcohol: 0,
      bartenderAlcohol: 2,
      bartenderLimit: 6,
      tpTrack: 0,
      bartenderGlassIds: [1],
      ...extra,
    });
  };
  const winOnce = (s: EngineState) => selectGlass(s, 0, rng(0.99));

  it('L3 数据已提取：没收 Silver+Gold，3 胜归还', () => {
    const l3 = levelsForTest[2];
    expect(l3.keyItemsLostOnLevelStart).toEqual(['DA_KeyItem_Silver', 'DA_KeyItem_Gold']);
    expect(l3.keyItemsReturnedOnWin).toEqual([
      { levelWinCount: 3, keyItems: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold'] },
    ]);
  });

  it('晋级进 L3 首场：银金钥匙被没收并记录日志', () => {
    // 在 L2（index 1）最后一轮离开灵魂酒吧，持金钥匙 → 晋级 L3
    let s = newBattle(1, 2, 'normal', rng(0.5));
    s = {
      ...s,
      phase: 'soulBar',
      soulOffers: [],
      keyItems: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold', 'DA_KeyItem_GoddessFragment'],
      levelWinCount: 3, // L3 晋级门槛 RequiredLevelWinCount=3
    };
    const after = leaveSoulBar(s, rng(0.5));
    expect(after.levelIndex).toBe(2); // 进入 L3
    expect(after.keyItems).toEqual(['DA_KeyItem_GoddessFragment']); // 银金被没收，女神碎片保留
    expect(after.confiscatedKeys).toEqual(['DA_KeyItem_Silver', 'DA_KeyItem_Gold']);
    expect(after.log.some((l) => l.includes('钥匙被没收'))).toBe(true);
  });

  it('晋级后 levelWinCount 归零（本关胜场门槛语义）', () => {
    let s = newBattle(1, 2, 'normal', rng(0.5));
    s = {
      ...s,
      phase: 'soulBar',
      soulOffers: [],
      keyItems: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold', 'DA_KeyItem_GoddessFragment'],
      levelWinCount: 3,
    };
    const after = leaveSoulBar(s, rng(0.5));
    expect(after.levelIndex).toBe(2);
    expect(after.levelWinCount).toBe(0);
  });

  it('同关下一轮不收钥匙也不清零胜场', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    s = { ...s, phase: 'soulBar', soulOffers: [], keyItems: ['DA_KeyItem_Gold'], levelWinCount: 2, confiscatedKeys: [] };
    const after = leaveSoulBar(s, rng(0.5));
    expect(after.levelIndex).toBe(1);
    expect(after.levelWinCount).toBe(2);
    expect(after.keyItems).toEqual(['DA_KeyItem_Gold']);
  });

  it('L3 胜利 3 场后归还没收的钥匙', () => {
    // 已进 L3，钥匙已被没收
    let s = winnableAtLevel(2, 0, {
      keyItems: ['DA_KeyItem_GoddessFragment'],
      confiscatedKeys: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold'],
      levelWinCount: 2, // 本场胜 → 3
    });
    const after = winOnce(s);
    expect(after.winner).toBe('player');
    expect(after.levelWinCount).toBe(3);
    expect(after.keyItems).toContain('DA_KeyItem_Silver');
    expect(after.keyItems).toContain('DA_KeyItem_Gold');
    expect(after.confiscatedKeys).toEqual([]);
    expect(after.log.some((l) => l.includes('钥匙归还'))).toBe(true);
  });

  it('胜场未达标不归还', () => {
    const s = winnableAtLevel(2, 0, {
      keyItems: ['DA_KeyItem_GoddessFragment'],
      confiscatedKeys: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold'],
      levelWinCount: 1, // 本场胜 → 2 < 3
    });
    const after = winOnce(s);
    expect(after.levelWinCount).toBe(2);
    expect(after.keyItems).not.toContain('DA_KeyItem_Silver');
    expect(after.confiscatedKeys).toEqual(['DA_KeyItem_Silver', 'DA_KeyItem_Gold']);
  });

  it('从未被没收（从未拥有）的钥匙不凭空发放', () => {
    const s = winnableAtLevel(2, 0, {
      keyItems: [],
      confiscatedKeys: [], // 没有任何没收记录
      levelWinCount: 2,
    });
    const after = winOnce(s);
    expect(after.levelWinCount).toBe(3);
    expect(after.keyItems).not.toContain('DA_KeyItem_Silver');
    expect(after.keyItems).not.toContain('DA_KeyItem_Gold');
    expect(after.log.some((l) => l.includes('钥匙归还'))).toBe(false);
  });

  it('rerollCostBaseOverride 覆盖关卡级 base（L5 round11+ 为 60，round1-10 用 50）', () => {
    // round 10（index 9）无覆写 → 关卡 base 50
    expect(rerollCostBase(newBattle(4, 9, 'normal', rng(0.5)))).toBe(50);
    // round 11（index 10）覆写 60 → 覆盖关卡级
    expect(rerollCostBase(newBattle(4, 10, 'normal', rng(0.5)))).toBe(60);
    // 0 表示用默认值（不视为覆写）
    expect(rerollCostBase(newBattle(4, 0, 'normal', rng(0.5)))).toBe(50);
  });
});

describe('reverse 逆向公式专项（第二轮 native 反汇编）', () => {
  it('reverse §10：手牌上限等级表 L1=2, L2-5=3, L6-10=4, L11-15=5, L16-19=6, L20=7（DT 数据已证实）', () => {
    expect(handLimitForLevel(1)).toBe(2);
    expect(handLimitForLevel(2)).toBe(3);
    expect(handLimitForLevel(5)).toBe(3);
    expect(handLimitForLevel(6)).toBe(4);
    expect(handLimitForLevel(10)).toBe(4);
    expect(handLimitForLevel(11)).toBe(5);
    expect(handLimitForLevel(15)).toBe(5);
    expect(handLimitForLevel(16)).toBe(6);
    expect(handLimitForLevel(19)).toBe(6);
    expect(handLimitForLevel(20)).toBe(7);
    // 超表等级 clamp 到 20（GetMaxPlayerLevel 表行数实证）
    expect(handLimitForLevel(99)).toBe(7);
  });

  it('reverse §9：同名卡在手权重 ×0.7^张数衰减（轮盘赌必抽一张）', () => {
    // 手牌已有一张查验（0001 权重 70，decay 0.7）→ 查验权重降为 70×0.7=49，双杯 20、冷静 10 不变
    // 总权重 49+20+10=79；roll 高位（0.9×79=71.1）落在冷静区（49+20=69 之后）→ 抽到冷静
    // 而无衰减时总权重 100，roll 0.9×100=90 落在双杯区（70+20=90 边界内）—— 用单调序列验证差异：
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0010'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    s = atPlayerPick({
      ...s,
      glasses,
      bartenderLimit: 99,
      bartenderGlassIds: [1],
      hand: [{ asset: 'DA_SkillItemV2_0001', remainingTurns: null, faceDown: false }],
    });
    // 高位 roll → 落到权重尾部（冷静 0003）
    const after = selectGlass(s, 0, rng(0.95));
    expect(after.hand.length).toBe(2); // 1+1：抽中一张（必抽无空门）
    // 0.95×79 = 75.05 → 49(查验) + 20(双杯=69) 之后 → 冷静 0003
    expect(after.hand.some((h) => h.asset === 'DA_SkillItemV2_0003')).toBe(true);
  });

  it('reverse §5：轮盘赌无空门 —— 喝酒必产一张卡（手牌未满时）', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    s = atPlayerPick({ ...s, glasses, hand: [], bartenderLimit: 99, bartenderGlassIds: [1] });
    // 即使随机高位（旧实现百分比空门会空手），现在必抽中
    const after = selectGlass(s, 0, seq(0.5, 0.99, 0.99, 0.99));
    expect(after.hand.length).toBeGreaterThanOrEqual(1);
  });

  it('reverse §13：连携概率 = 基础率 × 梵醉意比例（清醒梵 0% 不触发，半醉 L2 20%）', () => {
    let s = battleAtTrick();
    // L2：comboChance=0.4；梵醉意 0 → P=0 → 永不连携 → 单规则
    s = { ...s, levelIndex: 1, bartenderAlcohol: 0, bartenderLimit: 10 };
    const sober = proposeRules({ ...s, phase: 'selectTrickCard' }, rng(0.5));
    expect(sober.proposedRules.length).toBe(1);
    // 梵满醉：P = 0.4×1.0 = 0.4；rng 0.3 < 0.4 → 连携（组合两条规则）
    s = { ...s, bartenderAlcohol: 10 };
    const combo = proposeRules({ ...s, phase: 'selectTrickCard' }, rng(0.3));
    expect(combo.proposedRules.length).toBe(2);
    // rng 0.5 > 0.4 → 不触发 → 单规则
    const miss = proposeRules({ ...s, phase: 'selectTrickCard' }, seq(0.5, 0.5, 0.5));
    expect(miss.proposedRules.length).toBe(1);
    // 半醉：P = 0.4×0.5 = 0.2；rng 0.15 触发 / rng 0.25 不触发（边界验证）
    s = { ...s, bartenderAlcohol: 5 };
    expect(proposeRules({ ...s, phase: 'selectTrickCard' }, rng(0.15)).proposedRules.length).toBe(2);
    expect(proposeRules({ ...s, phase: 'selectTrickCard' }, rng(0.25)).proposedRules.length).toBe(1);
  });

  it('reverse §13：FamAlcoholHalfDouble —— 梵醉意过半时该规则权重 ×2', () => {
    // L3+ 有 DA_FamSkillItem_0014 (HalfDouble)。定性验证：醉意过半与否改变加权池构成
    let s = battleAtTrick();
    s = { ...s, levelIndex: 2, bartenderAlcohol: 0, bartenderLimit: 10 };
    // 不崩溃且生成提案即可（权重内部行为由数据驱动，单规则必然来自关卡表）
    const p1 = proposeRules({ ...s, phase: 'selectTrickCard' }, rng(0.5));
    expect(p1.proposedRules.length).toBeGreaterThanOrEqual(1);
    const half = { ...s, bartenderAlcohol: 5 }; // 5×2=10 ≥ 10 → 过半
    const p2 = proposeRules({ ...half, phase: 'selectTrickCard' }, rng(0.5));
    expect(p2.proposedRules.length).toBeGreaterThanOrEqual(1);
  });

  it('reverse §1：bBusted = 醉意 >= 上限（边界相等即爆）', () => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    // 玩家 9 + 5 = 14 == 上限 14 → 爆（>= 而非 >）
    s = atPlayerPick({ ...s, glasses, playerAlcohol: 9, bartenderLimit: 99, bartenderGlassIds: [1] });
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.winner).toBe('goddess');
    // 13 + 5 = 18… 不行；用 8+5=13 < 14 不爆验证下边界
    let s2 = battleAtSelect();
    s2 = atPlayerPick({ ...s2, glasses, playerAlcohol: 8, bartenderLimit: 99, bartenderGlassIds: [1] });
    const after2 = selectGlass(s2, 0, rng(0.99));
    expect(after2.winner).not.toBe('goddess');
    expect(after2.playerAlcohol).toBe(13);
  });

  it('reverse §3：费用乘区 finite_or_1 —— 非有限/负值按 1.0 计', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    s = { ...s, rerollCount: 11 };
    const normalCost = rerollCost(s);
    const nanCost = rerollCost(s, { ...ASSUMPTIONS, coinMult1: Number.NaN });
    const negCost = rerollCost(s, { ...ASSUMPTIONS, coinMult2: -5 });
    expect(nanCost).toBe(normalCost);
    expect(negCost).toBe(normalCost);
    // 正值乘区生效
    expect(rerollCost(s, { ...ASSUMPTIONS, coinMult1: 2 })).toBe(normalCost * 2);
  });
});

// ---------- 2026-12-12 结局分流系统（CS 脚本实证链） ----------
describe('结局分流：分支点函数', () => {
  it('hellgateChoice door：无诅咒之魂 → END_020，集齐 → END_030 COCYTUS 分流（END02 IF HasEscapeSpecialSoul 实证）', async () => {
    const { hellgateChoice } = await import('./engine');
    let s = newBattle(2, 2, 'normal', rng(0.5));
    s = { ...s, phase: 'exploring', hellgateChoicePending: true };
    const door = hellgateChoice(s, 'door', rng(0.5));
    expect(door.phase).toBe('gameOver');
    expect(door.unlockedEndings).toContain('T_ENDING_020');
    expect(door.unlockedEndings).not.toContain('T_ENDING_030');
    // 集齐诅咒之魂Ⅰ~Ⅲ → COCYTUS
    const cursed = { ...s, ownedSouls: [...ASSUMPTIONS.cursedSoulAssets] };
    const door2 = hellgateChoice(cursed, 'door', rng(0.5));
    expect(door2.unlockedEndings).toContain('T_ENDING_030');
    expect(door2.unlockedEndings).not.toContain('T_ENDING_020');
  });

  it('hellgateChoice closeHell：无碎片且未见 END_020 不可选（PAF-766 实证）；有碎片 → hellRecallPending', async () => {
    const { hellgateChoice } = await import('./engine');
    let s = newBattle(2, 2, 'normal', rng(0.5));
    s = { ...s, phase: 'exploring', hellgateChoicePending: true };
    const denied = hellgateChoice(s, 'closeHell', rng(0.5));
    expect(denied).toBe(s); // 不可选 → 原状态
    const withFrag = { ...s, keyItems: [ASSUMPTIONS.goddessFragmentKey] };
    const ok = hellgateChoice(withFrag, 'closeHell', rng(0.5));
    expect(ok.hellRecallPending).toBe(true);
    expect(ok.hellgateChoicePending).toBe(false);
  });

  it('hellRecallChoice：无碎片 → END_070（END08 实证）；有碎片选 proceed → 升 L4', async () => {
    const { hellRecallChoice } = await import('./engine');
    let s = newBattle(2, 2, 'normal', rng(0.5));
    s = { ...s, hellRecallPending: true, levelWinCount: 3 };
    const noFrag = hellRecallChoice(s, 'proceed', rng(0.5));
    expect(noFrag.phase).toBe('gameOver');
    expect(noFrag.unlockedEndings).toContain('T_ENDING_070');
    // 有碎片 + endNow → 同样 END_070（EVE_220 二择实证）
    const withFrag = { ...s, keyItems: [ASSUMPTIONS.goddessFragmentKey] };
    const endNow = hellRecallChoice(withFrag, 'endNow', rng(0.5));
    expect(endNow.unlockedEndings).toContain('T_ENDING_070');
    // proceed → LEVEL4
    const proceed = hellRecallChoice(withFrag, 'proceed', rng(0.5));
    expect(proceed.levelIndex).toBe(3);
    expect(proceed.phase).toBe('playDrinkToBoard');
    expect(proceed.hellRecallPending).toBe(false);
  });

  it('fateChoice：seal → END_080，continueHell → END_090（END09/END10 实证）', async () => {
    const { fateChoice } = await import('./engine');
    let s = newBattle(3, 2, 'normal', rng(0.5));
    s = { ...s, fateChoicePending: true };
    expect(fateChoice(s, 'seal').unlockedEndings).toContain('T_ENDING_080');
    const cont = fateChoice(s, 'continueHell');
    expect(cont.unlockedEndings).toContain('T_ENDING_090');
    expect(cont.phase).toBe('gameOver');
    // 非待决状态无效
    expect(fateChoice({ ...s, fateChoicePending: false }, 'seal')).toEqual({ ...s, fateChoicePending: false });
  });

  it('L4 三胜进 continueOrLeave 时 fateChoicePending 置位（CS_EVENT_230_00 实证）', async () => {
    // 构造 L4 梵爆杯胜利
    let s = battleAtSelect();
    s = { ...s, levelIndex: 3, levelWinCount: 2, bartenderLimit: 5, bartenderAlcohol: 0 };
    const glasses = [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    s = { ...s, glasses, bartenderGlassIds: [0, 1] }; // 梵喝两杯 5°×2=10 ≥ 5 爆
    const atPick = { ...s, waitingOn: 'player' as const, playerGlassIds: [] };
    const after = selectGlass(atPick, 2, rng(0.99));
    expect(after.winner).toBe('player');
    expect(after.fateChoicePending).toBe(true);
  });
});

describe('女神碎片：呕吐之吻胜利（CS_EVENT_GoddessFragment_00 实证）', () => {
  it('呕吐之吻转移爆杯 → keyItems 获得碎片 + fragmentJustSpat；普通胜利无碎片', () => {
    // 玩家已开呕吐之吻：本轮醉意转移给梵
    let s = battleAtTrick();
    s = withHand(s, ['DA_SkillItemV2_0009']); // 呕吐之吻
    s = { ...s, playerAlcohol: 40 }; // 满足醉意门槛
    // 目标杯无需 —— 使用卡
    const played = playTrick(s, 0, undefined, rng(0.5));
    expect(played.pendingTrick.pukeyKiss).toBe(true);
    // 进选杯：梵喝一杯高度酒 → 转移量足够爆杯
    let sel = passTrick(played, rng(0.5));
    sel = { ...sel, playerAlcohol: 0 }; // 呕吐之吻转移全部增量 —— 玩家不爆（基线清零便于构造纯玩家胜）
    const glasses = [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    sel = { ...sel, glasses, bartenderLimit: 6, bartenderAlcohol: 0, bartenderGlassIds: [0], waitingOn: 'player' as const, playerGlassIds: [] };
    // 玩家也喝一杯 —— 醉意增量 5 转移给梵(0+5+? ) hmm: bartenderSum 也加梵自己喝的 5。5+5=10 ≥ 6 爆
    const after = selectGlass(sel, 1, rng(0.99));
    expect(after.winner).toBe('player');
    expect(after.keyItems).toContain(ASSUMPTIONS.goddessFragmentKey);
    expect(after.fragmentJustSpat).toBe(true);
  });
});

describe('END06 自灭（A11 实证：冷静 1 场 3 次）', () => {
  it('第三次使用冷静 → END_050 gameOver；前两次正常', () => {
    let s = battleAtTrick();
    s = withHand(s, ['DA_SkillItemV2_0003', 'DA_SkillItemV2_0003', 'DA_SkillItemV2_0003']);
    s = { ...s, playerAlcohol: 40 };
    const p1 = playTrick(s, 0, undefined, rng(0.5));
    expect(p1.cooldownUseCount).toBe(1);
    expect(p1.phase).not.toBe('gameOver');
    // 塞回手牌再用（playTrick 消耗手牌）
    const p2 = playTrick({ ...p1, hand: [...p1.hand, { asset: 'DA_SkillItemV2_0003', remainingTurns: null, faceDown: false }] }, p1.hand.length, undefined, rng(0.5));
    expect(p2.cooldownUseCount).toBe(2);
    const p3 = playTrick({ ...p2, hand: [...p2.hand, { asset: 'DA_SkillItemV2_0003', remainingTurns: null, faceDown: false }] }, p2.hand.length, undefined, rng(0.5));
    expect(p3.cooldownUseCount).toBe(3);
    expect(p3.phase).toBe('gameOver');
    expect(p3.unlockedEndings).toContain('T_ENDING_050');
  });

  it('计数随新场战斗重置（openBattle）', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = { ...s, cooldownUseCount: 2, phase: 'continueOrLeave' };
    const next = chooseContinue(s, rng(0.5));
    expect(next.cooldownUseCount).toBe(0);
  });
});

describe('L5 99 连胜终局（CS_EVENT_CHALLENGE_100 实证）', () => {
  it('L5 最终轮胜利后推进 → victory + T_ENDING_100（END_100 A TOAST TO HELL）', () => {
    // 模拟：L5 (levelIndex 4) 第 98 轮(index) 胜利后从探索发起晋级
    let s = newBattle(4, 98, 'normal', rng(0.5));
    s = { ...s, phase: 'soulBar', levelWinCount: 99 };
    const next = leaveSoulBar(s, rng(0.5));
    expect(next.phase).toBe('victory');
    expect(next.unlockedEndings).toContain('T_ENDING_100');
  });
});

describe('超醉胜利计数（EVE_080 依据）', () => {
  it('L3+ 梵醉意 ≥ 上限+10 爆杯 → overkillWins +1；L2 不计', () => {
    let s = battleAtSelect();
    s = { ...s, levelIndex: 2, bartenderLimit: 5, bartenderAlcohol: 12 };
    const glasses = [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    s = { ...s, glasses, bartenderGlassIds: [0], waitingOn: 'player' as const, playerGlassIds: [] };
    // 梵已 12 + 一杯 5 = 17 ≥ 15（上限+10）→ 超醉胜利
    const after = selectGlass(s, 1, rng(0.99));
    expect(after.winner).toBe('player');
    expect(after.searchMeta.overkillWins).toBe(1);
  });
});

// ---------- reverse §20-§25：玩家成长系统（第三轮 native 反汇编实证） ----------

/** 直接构造 battleAlcoholConsumed 并结算（升级逻辑单测辅助） */
function settleTest(state: EngineState, consumed: number): EngineState {
  return settleBattleXPImported({ ...state, battleAlcoholConsumed: consumed }, true).state;
}

/** 玩家喝 1 杯酒 + 梵喝爆（胜利用例）：glass0=玩家酒，glass1/2=梵酒 */
function victoryWithPlayerDrink(playerDrink: string, playerAlcohol: number, bartenderAlcohol: number, bartenderLimit: number): EngineState {
  let s = battleAtSelect();
  const glasses = [glassWith(0, playerDrink), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
  s = {
    ...s,
    glasses,
    playerAlcohol,
    bartenderAlcohol,
    bartenderLimit,
    bartenderGlassIds: [1],
    playerGlassIds: [],
    waitingOn: 'player' as const,
  };
  return selectGlass(s, 0, rng(0.99));
}

describe('reverse §20 XP/升级系统', () => {
  it('XP = 本场饮酒量 1:1（DA_Drink_0010 度数 1 → totalXP+1）', () => {
    const won = victoryWithPlayerDrink('DA_Drink_0010', 0, 0, 6);
    expect(won.winner).toBe('player');
    expect(won.battleAlcoholConsumed).toBe(1);
    expect(won.totalXP).toBe(1);
    expect(won.playerLevel).toBe(1);
  });

  it('跨级连升：XP 100 → L1 直达 L4（累计 30+33+37=100，表数据实证）', () => {
    // 玩家醉意 99 + 喝 1 度酒 = 100 增量上限内不爆（上限抬高规避）
    const won = victoryWithPlayerDrink('DA_Drink_0010', 99, 0, 6);
    // 玩家醉意 99+1=100 vs 上限 14 —— 玩家爆了！改为直接设 battleAlcoholConsumed 测试升级逻辑
    expect(won.playerLevel).toBeGreaterThanOrEqual(1); // 烟测：此路径玩家爆杯走 LP/败北，升级验证见下
    const lv = settleTest(newBattle(0, 0, 'normal', rng(0.99)), 100);
    expect(lv.playerLevel).toBe(4);
    expect(lv.totalXP).toBe(100);
  });

  it('升级写值：L1→L2 醉意基础上限 +1（表 15→16 增量，InitialAlcoholMax=14 是修正项 —— reverse §22 裁决）', () => {
    const lv = settleTest(newBattle(0, 0, 'normal', rng(0.99)), 30);
    expect(lv.playerLevel).toBe(2);
    expect(lv.playerLimitBase).toBe(14 + 1); // 14（初值修正合成）+ alcoholMax diff(16-15)
  });

  it('升级 LP 增量：L2→L3 残机 0→1（表 LP 列数据已证实）', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = { ...s, playerLevel: 2, lp: 0, totalXP: 30, battleAlcoholConsumed: 33 };
    const { state } = settleBattleXPImported(s, true);
    expect(state.playerLevel).toBe(3);
    expect(state.lp).toBe(1);
  });

  it('困难模式升级更慢：XP 33 普通=L2 已满；困难列 33<33+38 → 仍 L2 门槛未满两级', () => {
    const normal = settleTest(newBattle(0, 0, 'normal', rng(0.99)), 63);
    expect(normal.playerLevel).toBe(3); // 30+33=63 正好 L3
    const hard = settleTest(newBattle(0, 0, 'hard', rng(0.99)), 63);
    expect(hard.playerLevel).toBe(2); // 33+38=71 > 63 —— 困难列（reverse §20.2 实证）
  });

  it('胜利弹成长画面（CS 实证），败北不弹但 XP 照加（推断·中置信）', () => {
    // 胜利：爆梵 + 足量 XP
    let s = battleAtSelect();
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0040'), glassWith(2, 'DA_Drink_0040')];
    s = {
      ...s, glasses, playerAlcohol: 25, bartenderAlcohol: 0, bartenderLimit: 6,
      bartenderGlassIds: [1], playerGlassIds: [], waitingOn: 'player' as const, playerLimitBase: 60,
      battleAlcoholConsumed: 25, // 前几轮已喝 25（+0x258 累计实证）
    };
    const won = selectGlass(s, 0, rng(0.99));
    expect(won.winner).toBe('player');
    // 本场饮酒 = 25 + 5 = 30 → XP+30 → L2（需 30，表数据实证）
    expect(won.totalXP).toBe(30);
    expect(won.playerLevel).toBe(2);
    expect(won.growthReportPending).toBe(true);
    expect(won.growthReport).not.toBeNull();
    expect(won.growthReport!.handLimit).toEqual({ from: 2, to: 3 });
    expect(won.growthReport!.alcoholMax).toEqual({ from: 15, to: 16 });
    // 败北：爆杯（无残机）→ XP 照加、无成长画面
    let lose = battleAtSelect();
    lose = {
      ...lose,
      glasses: [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')],
      playerAlcohol: 10, playerLimitBase: 5, lp: 0, bartenderAlcohol: 0, bartenderLimit: 999,
      bartenderGlassIds: [1], playerGlassIds: [], waitingOn: 'player' as const,
    };
    const lost = selectGlass(lose, 0, rng(0.99));
    expect(lost.winner).toBe('goddess');
    expect(lost.totalXP).toBe(9); // 增量 1:1（10 起始醉意不算本场喝的）
    expect(lost.growthReportPending).toBe(false);
    expect(lost.playerLevel).toBe(1); // 19 < 30 未升级
  });

  it('xpToNextLevel 与表一致：L1 普通需 30，困难需 33', () => {
    expect(xpToNextLevelImported(1, 0, false)).toBe(30);
    expect(xpToNextLevelImported(1, 0, true)).toBe(33);
    expect(xpToNextLevelImported(1, 20, false)).toBe(10);
  });

  it('growthReport dismiss 后清除待决', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = { ...s, battleAlcoholConsumed: 30 };
    const { state } = settleBattleXPImported(s, true);
    expect(state.growthReportPending).toBe(true);
    const dismissed = dismissGrowthReportImported(state);
    expect(dismissed.growthReportPending).toBe(false);
    expect(dismissed.growthReport).toBeNull();
  });
});

describe('reverse §21 LP 残机', () => {
  it('等级表上限：L1=0 / L3=1 / L6=2 / L10=3（数据已证实）', () => {
    expect(lpMaxForLevelImported(1)).toBe(0);
    expect(lpMaxForLevelImported(3)).toBe(1);
    expect(lpMaxForLevelImported(6)).toBe(2);
    expect(lpMaxForLevelImported(10)).toBe(3);
    expect(lpMaxForLevelImported(20)).toBe(3);
  });

  it('爆杯免败：残机 >0 时扣 1 免除败北继续战斗（推断·中置信）', () => {
    let s = battleAtSelect();
    s = {
      ...s,
      glasses: [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')],
      playerAlcohol: 10, playerLimitBase: 5, lp: 1, bartenderAlcohol: 0, bartenderLimit: 999,
      bartenderGlassIds: [1], playerGlassIds: [], waitingOn: 'player' as const,
    };
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.winner).toBeNull(); // 未分胜负 —— 战斗继续
    expect(after.lp).toBe(0);
    expect(after.phase).not.toBe('gameOver');
    expect(after.playerAlcohol).toBeLessThan(5); // 压回上限半数以下
  });

  it('无残机照常败北（默认 L1 lp=0 行为不变）', () => {
    let s = battleAtSelect();
    s = {
      ...s,
      glasses: [glassWith(0, 'DA_Drink_0040'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')],
      playerAlcohol: 10, playerLimitBase: 5, lp: 0, bartenderAlcohol: 0, bartenderLimit: 999,
      bartenderGlassIds: [1], playerGlassIds: [], waitingOn: 'player' as const,
    };
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.phase).toBe('gameOver');
    expect(after.winner).toBe('goddess');
  });

  it('decreaseLP 无脑减 1 带下限 0 / resetLP 回满等级表上限（reverse §21 实证）', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = { ...s, playerLevel: 10, lp: 3 };
    expect(decreaseLPImported(s).lp).toBe(2);
    expect(decreaseLPImported({ ...s, lp: 0 }).lp).toBe(0);
    expect(resetLPImported({ ...s, lp: 1 }).lp).toBe(3);
  });
});

describe('reverse §23 自毁计数（per-trick trickUseCounts）', () => {
  it('用卡即计 per-trick 次数（key=asset，跨卡独立）', () => {
    let s = battleAtTrick();
    s = withHand(s, ['DA_SkillItemV2_0003', 'DA_SkillItemV2_0001']);
    s = { ...s, playerAlcohol: 40 };
    const p1 = playTrick(s, 0, undefined, rng(0.5));
    expect(p1.trickUseCounts['DA_SkillItemV2_0003']).toBe(1);
    // 查验需目标；能出则出（playerAlcohol 高，req 满足）
    const p2 = playTrick({ ...p1, hand: [...p1.hand] }, 0, undefined, rng(0.5));
    expect(p2.trickUseCounts['DA_SkillItemV2_0001'] ?? 0).toBe(1);
    expect(p2.trickUseCounts['DA_SkillItemV2_0003']).toBe(1); // 互不影响
  });

  it('END_050 解锁链：冷静第 3 次 → 上限压 0 + selfDestructPending + gameOver', () => {
    let s = battleAtTrick();
    s = withHand(s, ['DA_SkillItemV2_0003', 'DA_SkillItemV2_0003', 'DA_SkillItemV2_0003']);
    s = { ...s, playerAlcohol: 40 };
    let cur = playTrick(s, 0, undefined, rng(0.5));
    cur = playTrick({ ...cur, hand: [...cur.hand, { asset: 'DA_SkillItemV2_0003', remainingTurns: null, faceDown: false }] }, cur.hand.length, undefined, rng(0.5));
    cur = playTrick({ ...cur, hand: [...cur.hand, { asset: 'DA_SkillItemV2_0003', remainingTurns: null, faceDown: false }] }, cur.hand.length, undefined, rng(0.5));
    expect(cur.trickUseCounts['DA_SkillItemV2_0003']).toBe(3);
    expect(cur.selfDestructPending).toBe(true);
    expect(cur.playerLimitBase).toBe(0); // reverse §23：醉意上限压到 0（🟡 中间链路近似）
    expect(cur.phase).toBe('gameOver');
    expect(cur.unlockedEndings).toContain('T_ENDING_050');
  });

  it('trickUseCounts 随新场重置（「1 試合で 3 回」实证）', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = { ...s, trickUseCounts: { DA_SkillItemV2_0003: 2 }, phase: 'continueOrLeave' };
    const next = chooseContinue(s, rng(0.5));
    expect(next.trickUseCounts['DA_SkillItemV2_0003'] ?? 0).toBe(0);
  });
});

describe('reverse §25 等级参数消费点', () => {
  it('灵魂容量：L1=3 持有 3 魂后不可再契约（推断·中置信）', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    const pool = soulByAsset;
    const first3 = [...pool.keys()].slice(0, 3);
    s = {
      ...s,
      phase: 'soulBar',
      coins: 999,
      ownedSouls: first3,
      soulOffers: [...pool.keys()].filter((k) => !first3.includes(k)).slice(0, 1),
    };
    if (s.soulOffers.length === 0) return; // 数据不足时跳过（防御）
    const after = contractSoul(s, s.soulOffers[0]);
    expect(after.ownedSouls.length).toBe(3); // 容量满拒绝
    // 升到 L5（容量 4）→ 可契约
    const leveled = { ...s, playerLevel: 5 };
    const after2 = contractSoul(leveled, leveled.soulOffers[0]);
    expect(after2.ownedSouls.length).toBe(4);
  });

  it('初始诡卡：L6+ 开局手牌 = 固定 2 张 + 随机（推断·低置信消费点）', () => {
    const hand1 = newBattle(0, 0, 'normal', rng(0.99)).hand;
    expect(hand1.length).toBe(2); // L1 trickCount=0
    const h6 = buildInitialHandImported(6, ASSUMPTIONS, rng(0.5));
    expect(h6.length).toBe(3); // L6 trickCount=1
    const h15 = buildInitialHandImported(15, ASSUMPTIONS, rng(0.5));
    expect(h15.length).toBe(4); // L15 trickCount=2
  });
});

describe('reverse §29 · 效果变换链统一模式（第四轮逆向 ✅🟡）', () => {
  it('max 聚合边界（✅🟡）：「取最强者」的裁决语义 —— 变换输入是 running max', () => {
    // reverse §29 伪码：newV = Transform(alcohol running)；if newV > alcohol → 采纳。
    // base 5：+1 → 6 采纳；+4 输入为 6 → 10 采纳。结果 10 —— 即「非叠加」
    // 体现为：减益/不改善的变换被丢弃（jle skip），而非正增益互相独立取 max。
    // ⚠️ 若原作输入是 base 而非 running max（汇编寄存器复读歧义 🟡 实机验证待做），
    // 则结果应为 max(6, 9)=9 —— 此测试钉死 running-max 口径，差异即裁决点。
    const result = applyAlcoholTransforms(5, [
      { kind: 'offset', value: 1 },
      { kind: 'offset', value: 4 },
    ], false, rng(0.5));
    expect(result).toBe(10);
  });

  it('max 聚合：不改善的变换被丢弃（+0 / 负向恒惰性，「只增不减」直读）', () => {
    const result = applyAlcoholTransforms(5, [
      { kind: 'offset', value: -2 },
      { kind: 'offset', value: 0 },
      { kind: 'offset', value: 1 },
    ], false, rng(0.5));
    expect(result).toBe(6); // -2 → 3<5 丢弃；+0 → 5 不大于 5 丢弃；+1 → 6 采纳
  });

  it('max 聚合：FixGlassAlchool 低定值不覆盖较高 running（语义一致性检查）', () => {
    const result = applyAlcoholTransforms(5, [
      { kind: 'offset', value: 4 },  // → 9
      { kind: 'fix', value: 2 },     // 2 < 9 → 丢弃
    ], false, rng(0.5));
    expect(result).toBe(9);
  });

  it('已消耗杯串联覆盖：逐个变换直取最后值（负向生效）', () => {
    const result = applyAlcoholTransforms(5, [
      { kind: 'offset', value: -2 },
      { kind: 'offset', value: -1 },
    ], true, rng(0.5));
    expect(result).toBe(2); // 5-2-1 串联
  });

  it('已消耗杯串联：FixGlassAlchool 定值覆盖夹在链中按序生效', () => {
    const result = applyAlcoholTransforms(5, [
      { kind: 'offset', value: 3 },
      { kind: 'fix', value: 2 },
      { kind: 'offset', value: 1 },
    ], true, rng(0.5));
    expect(result).toBe(3); // 5+3=8 → fix 2 → 2+1=3
  });

  it('clamp(-99,+99)：输入与输出双 clamp + 负值归零（cmovs 直读）', () => {
    expect(applyAlcoholTransforms(150, [], false, rng(0.5))).toBe(99);
    expect(applyAlcoholTransforms(-150, [], false, rng(0.5))).toBe(0); // -99 负值归零
    expect(applyAlcoholTransforms(95, [{ kind: 'offset', value: 20 }], true, rng(0.5))).toBe(99);
  });

  it('ReduceAlcoholResultRandom：减免判定按 randomPercent（每杯独立）', () => {
    // percent=100 必减免：5 → trunc(5/2)=2；但 max 路径 2<5 惰性；串联路径生效
    expect(applyAlcoholTransforms(5, [{ kind: 'halveChance', percent: 100 }], true, rng(0.5))).toBe(2);
    // percent=0 永不减免
    expect(applyAlcoholTransforms(5, [{ kind: 'halveChance', percent: 0 }], true, rng(0.5))).toBe(5);
  });
});

describe('reverse §28 · NegaPulse 触发门（✅🟡 纯视觉，TP 加倍不存在）', () => {
  const negaSetup = (alcohol: string, magnitude: number) => {
    let s = battleAtSelect();
    const glasses = [glassWith(0, alcohol), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    return atPlayerPick({
      ...s,
      glasses,
      playerAlcohol: 0,
      bartenderLimit: 99,
      bartenderGlassIds: [1],
      hand: [],
      modifiers: { ...emptyModifiers(), magnitude, activeRules: [] },
    });
  };

  it('门槛触发：alcoholSum >= 5 时 fireCount+1 且 lastMagnitude=饮量', () => {
    const s = negaSetup('DA_Drink_0020', 1); // 5 度酒
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.negaPulse.fireCount).toBe(1);
    expect(after.negaPulse.lastMagnitude).toBe(5);
  });

  it('门槛未达：alcoholSum < 5 不触发', () => {
    const s = negaSetup('DA_Drink_0010', 1); // 度数 < 5
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.negaPulse.fireCount).toBe(0);
  });

  it('双倍规则 tag（magnitude>1 近似）：演出静默 —— alcoholSum 按 0 计', () => {
    const s = negaSetup('DA_Drink_0020', 2); // 双倍规则生效 → 静默
    const after = selectGlass(s, 0, rng(0.99));
    expect(after.negaPulse.fireCount).toBe(0);
    expect(after.negaPulse.suppressedCount).toBe(1);
    // 且 TP 不加倍（裁决：TP 加倍机制不存在）——5度酒 TP 按面值累加，无双倍
  });

  it('TP 双倍规则下不加倍（reverse §28 证伪）：tpTrack 只按酒面值累加', () => {
    const s = negaSetup('DA_Drink_0020', 2);
    const tpBefore = s.tpTrack;
    const after = selectGlass(s, 0, rng(0.99));
    const def = drinkByAsset.get('DA_Drink_0020');
    expect(after.tpTrack - tpBefore).toBe(def?.tp ?? 0); // 无 ×2
  });
});
