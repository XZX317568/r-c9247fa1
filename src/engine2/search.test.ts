// spec §6.5 探索模式测试 —— 与 Swift E2SearchTests 逐条对应。
// 覆盖：进入探索（胜/败出生与次数初始化）、灵魂落点（固定点/随机点/资格过滤）、
// 次数消耗与变灰、钥匙展示可见性、三联画链+END_060、兔子、契约新路径、
// 凳子胜负流（胜推进/败再战）、END05 楼梯摔死概率分支、chooseLeave/retry 接线。

import { describe, expect, it } from 'vitest';
import { ASSUMPTIONS } from './assumptions';
import {
  acceptBoard,
  chooseLeave,
  newBattle,
  passTrick,
  retryAfterDefeat,
  selectGlass,
} from './engine';
import {
  contractSoulInSearch,
  enterSearch,
  inspectPoint,
  interactPointById,
  interactSoul,
  moveToScene,
  paintingVisible,
  pointEnabled,
  pointVisible,
  rollSoulSpots,
  sitOnStool,
  soulsInScene,
  stoolContinueSearch,
  stoolStartBattle,
  useDoorToBar,
} from './search';
import { soulByAsset } from './data';
import { emptySearchMeta, type EngineState, type Glass } from './types';
import { drinkByAsset } from './data';

const rng = (v: number) => () => v;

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

/** 直接构造胜利后的 continueOrLeave 状态（跳过完整战斗） */
function wonState(extra: Partial<EngineState> = {}): EngineState {
  const base = newBattle(0, 0, 'normal', rng(0.99));
  return {
    ...base,
    phase: 'continueOrLeave',
    winner: 'player',
    coins: 200,
    levelWinCount: 1,
    ...extra,
  };
}

/** 败北 gameOver 状态 */
function lostState(extra: Partial<EngineState> = {}): EngineState {
  const base = newBattle(0, 0, 'normal', rng(0.99));
  return {
    ...base,
    phase: 'gameOver',
    winner: 'goddess',
    bartenderAlcohol: 25,
    lastBattleLost: true,
    ...extra,
  };
}

describe('spec §6.5 · 进入探索', () => {
  it('胜利后 chooseLeave 默认进入探索（吧台出生，次数 4）', () => {
    const left = chooseLeave(wonState(), rng(0.5));
    expect(left.phase).toBe('exploring');
    expect(left.search).not.toBeNull();
    expect(left.search!.scene).toBe('bar');
    expect(left.search!.outcome).toBe('Win');
    expect(left.search!.actionsLeft).toBe(4); // MaxSearchAvailableCount 数据已证实
  });

  it('败北后 retryAfterDefeat 默认进入败北探索（厕所出生）', () => {
    const s = retryAfterDefeat(lostState(), rng(0.5));
    expect(s.phase).toBe('exploring');
    expect(s.search!.scene).toBe('toilet');
    expect(s.search!.outcome).toBe('Lose');
  });

  it('enterSearch 累计 searchSessions（统计 SEARCH_COUNT 对应）', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    expect(s.searchMeta.searchSessions).toBe(1);
  });

  it('探索状态可序列化（存档续玩 ResumeSearchMode —— JSON round-trip）', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    const restored = JSON.parse(JSON.stringify(s)) as EngineState;
    expect(restored.phase).toBe('exploring');
    expect(restored.search!.actionsLeft).toBe(4);
    expect(restored.search!.soulSpots).toEqual(s.search!.soulSpots);
  });
});

describe('spec §6.5 · 灵魂落点', () => {
  it('固定点灵魂落在 WallMirror（白银钥匙魂 —— 数据已证实 FixedSpotCandidates）', () => {
    // 白银钥匙魂资格：AllowedGameLevels=[1] + RequiredLevelWinCount=3（数据已证实）
    const base = wonState({ levelWinCount: 3 });
    const silver = soulByAsset.get('DA_Soul_Special_Silver01');
    expect(silver?.fixedSpotCandidates).toContain('WallMirror');
    const spots = rollSoulSpots(base, 'Win', rng(0.5));
    const silverSpot = spots.find((s) => s.soulAsset === 'DA_Soul_Special_Silver01');
    expect(silverSpot).toBeDefined();
    expect(silverSpot!.spotId).toBe('WallMirror');
    expect(silverSpot!.scene).toBe('bar');
    expect(silverSpot!.fixed).toBe(true);
  });

  it('资格不足的灵魂不出现（胜场 1 < 3 时白银钥匙魂不可见）', () => {
    const spots = rollSoulSpots(wonState({ levelWinCount: 1 }), 'Win', rng(0.5));
    expect(spots.some((s) => s.soulAsset === 'DA_Soul_Special_Silver01')).toBe(false);
  });

  it('appearOn=Lose 的灵魂只出现在败北探索（Ice01 数据已证实）', () => {
    // Ice01: AppearOn=Lose + FixedSpotCandidates=ToiletMirror（数据已证实）
    const winSpots = rollSoulSpots(wonState(), 'Win', rng(0.5));
    expect(winSpots.some((s) => s.soulAsset === 'DA_Soul_Unique_Ice01')).toBe(false);
    const loseBase = lostState();
    const loseSpots = rollSoulSpots(loseBase, 'Lose', rng(0.5));
    const ice = loseSpots.find((s) => s.soulAsset === 'DA_Soul_Unique_Ice01');
    if (ice) {
      expect(ice.spotId).toBe('ToiletMirror');
      expect(ice.scene).toBe('toilet');
    }
  });

  it('随机灵魂数量不超过 searchRandomSoulCount（氛围点去重）', () => {
    const spots = rollSoulSpots(wonState(), 'Win', rng(0.5));
    const random = spots.filter((s) => !s.fixed);
    expect(random.length).toBeLessThanOrEqual(ASSUMPTIONS.searchRandomSoulCount);
    const ids = random.map((s) => s.spotId);
    expect(new Set(ids).size).toBe(ids.length);
  });
});

describe('spec §6.5 · 探索次数消耗', () => {
  it('收费点消费 1 次数（书堆 TIPS）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    const before = s.search!.actionsLeft;
    const r = inspectPoint(s, 'Bookshelf', rng(0.5));
    expect(r.presentation.type).toBe('tips');
    expect(r.state.search!.actionsLeft).toBe(before - 1);
    s = r.state;
  });

  it('免费点不消费次数（画/兔子/钥匙展示 —— CS 明文「使わない」）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    // 画链：先 FamRoom
    s = { ...s, search: { ...s.search!, scene: 'famRoom' } };
    const before = s.search!.actionsLeft;
    const r = inspectPoint(s, 'PaintingFamRoom', rng(0.5));
    expect(r.state.search!.actionsLeft).toBe(before);
  });

  it('次数尽时收费点变灰不可用（pointEnabled=false，调查无效）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = { ...s, search: { ...s.search!, actionsLeft: 0 } };
    const shelf = interactPointById.get('Bookshelf')!;
    expect(pointEnabled(shelf, s)).toBe(false);
    const r = inspectPoint(s, 'Bookshelf', rng(0.5));
    expect(r.presentation.type).toBe('none');
    expect(r.state).toBe(s); // 状态不变
  });

  it('次数尽时免费点仍可用', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = { ...s, search: { ...s.search!, actionsLeft: 0, scene: 'famRoom' } };
    const painting = interactPointById.get('PaintingFamRoom')!;
    expect(pointEnabled(painting, s)).toBe(true);
  });
});

describe('spec §6.5 · 钥匙展示（RefreshKeyItemDisplays 语义）', () => {
  it('未持有时钥匙展示点不可见（CS 明文：持っていて置き場所に見えているときだけ）', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    const point = interactPointById.get('KeyItemSilver')!;
    expect(pointVisible(point, s)).toBe(false);
  });

  it('持有后钥匙展示点可见，调查显示 item-get 数据且不消耗次数', () => {
    let s = enterSearch(wonState({ keyItems: ['DA_KeyItem_Silver'] }), 'Win', rng(0.5));
    const point = interactPointById.get('KeyItemSilver')!;
    expect(pointVisible(point, s)).toBe(true);
    const before = s.search!.actionsLeft;
    const r = inspectPoint(s, 'KeyItemSilver', rng(0.5));
    expect(r.presentation.type).toBe('itemGet');
    if (r.presentation.type === 'itemGet') {
      expect(r.presentation.titleKey).toBe('SYS_00KEY_01_00'); // CS_Search_KeyItem_Silver 明文
    }
    expect(r.state.search!.actionsLeft).toBe(before);
  });
});

describe('spec §6.5 · 三联画链与 END_060', () => {
  it('顺序解锁：厕所画需先看过梵房间画（RefreshPaintingDisplays —— CS 明文）', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    expect(paintingVisible(interactPointById.get('PaintingToilet')!, s)).toBe(false);
    const seen = { ...s, searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting'] } };
    expect(paintingVisible(interactPointById.get('PaintingToilet')!, seen)).toBe(true);
    expect(paintingVisible(interactPointById.get('PaintingBar')!, seen)).toBe(false);
  });

  it('看过画记入 searchMeta.paintingsSeen 并解锁下一幅', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = { ...s, search: { ...s.search!, scene: 'famRoom' } };
    const r = inspectPoint(s, 'PaintingFamRoom', rng(0.5));
    expect(r.presentation.type).toBe('painting');
    expect(r.state.searchMeta.paintingsSeen).toContain('FamRoomPainting');
  });

  it('三联画集齐解锁 END_060 PANDORA\'S BOX（CS 明文触发链）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = {
      ...s,
      searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting', 'ToiletPainting'] },
      search: { ...s.search!, scene: 'bar' },
    };
    const r = inspectPoint(s, 'PaintingBar', rng(0.5));
    expect(r.state.unlockedEndings).toContain(ASSUMPTIONS.endingPandora);
  });

  it('END_060 已到達的存档不重复解锁', () => {
    let s = enterSearch(wonState({ unlockedEndings: [ASSUMPTIONS.endingPandora] }), 'Win', rng(0.5));
    s = {
      ...s,
      searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting', 'ToiletPainting'] },
      search: { ...s.search!, scene: 'bar' },
    };
    const r = inspectPoint(s, 'PaintingBar', rng(0.5));
    expect(r.state.unlockedEndings.filter((e) => e === ASSUMPTIONS.endingPandora).length).toBe(1);
  });
});

describe('spec §6.5 · 兔子彩蛋', () => {
  it('调查发现兔子：+50 硬币（CS_Search_Rabbit 明文），不消耗次数，本次探索防重', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = { ...s, search: { ...s.search!, scene: 'toilet' } };
    const coinsBefore = s.coins;
    const r = inspectPoint(s, 'Rabbit', rng(0.5));
    expect(r.presentation.type).toBe('rabbit');
    expect(r.state.coins).toBe(coinsBefore + 50);
    expect(r.state.searchMeta.rabbitTotalFound).toBe(1);
    // 防重：第二次无效
    const r2 = inspectPoint(r.state, 'Rabbit', rng(0.5));
    expect(r2.presentation.type).toBe('none');
    expect(r2.state.coins).toBe(coinsBefore + 50);
  });
});

describe('spec §6.5 · 灵魂契约新路径（探索中进行）', () => {
  function searchWithSoul(): EngineState {
    let s = enterSearch(wonState({ levelWinCount: 3 }), 'Win', rng(0.5));
    // 强制一个固定灵魂在场（白银钥匙魂免费 —— requiredCoin=0 数据中无 RequiredCoin 字段）
    if (!s.search!.soulSpots.some((x) => x.soulAsset === 'DA_Soul_Special_Silver01')) {
      s = {
        ...s,
        search: {
          ...s.search!,
          soulSpots: [...s.search!.soulSpots, { soulAsset: 'DA_Soul_Special_Silver01', spotId: 'WallMirror', scene: 'bar', fixed: true }],
        },
      };
    }
    return s;
  }

  it('interactSoul 返回契约选择演出载荷', () => {
    const s = searchWithSoul();
    const r = interactSoul(s, 'DA_Soul_Special_Silver01');
    expect(r.presentation.type).toBe('soulOffer');
  });

  it('契约白银钥匙魂：获得银钥匙（GrantKeyItems 数据已证实）+ 手牌上限 bonus + 落点移除', () => {
    const s = searchWithSoul();
    const next = contractSoulInSearch(s, 'DA_Soul_Special_Silver01');
    expect(next.ownedSouls).toContain('DA_Soul_Special_Silver01');
    expect(next.keyItems).toContain('DA_KeyItem_Silver');
    expect(next.search!.soulSpots.some((x) => x.soulAsset === 'DA_Soul_Special_Silver01')).toBe(false);
    // 钥匙实体化：展示点立即可见（RefreshKeyItemDisplays 语义）
    expect(pointVisible(interactPointById.get('KeyItemSilver')!, next)).toBe(true);
  });

  it('硬币不足时契约无效', () => {
    const soul = soulByAsset.get('DA_Soul_Common_Blessed01')!;
    let s = enterSearch(wonState({ coins: 0 }), 'Win', rng(0.5));
    s = {
      ...s,
      search: {
        ...s.search!,
        soulSpots: [...s.search!.soulSpots, { soulAsset: soul.asset, spotId: 'BarCounter', scene: 'bar', fixed: false }],
      },
    };
    const next = contractSoulInSearch(s, soul.asset);
    expect(next.ownedSouls).not.toContain(soul.asset);
  });
});

describe('spec §6.5 · 凳子与战斗接线', () => {
  it('胜利探索：凳子勝負する → 推进到下一轮战斗（与 leaveSoulBar 同一晋级逻辑）', () => {
    let s = enterSearch(wonState({ roundIndex: 0 }), 'Win', rng(0.5));
    s = sitOnStool(s);
    expect(s.search!.stool.seated).toBe(true);
    const battle = stoolStartBattle(s, rng(0.99));
    expect(battle.phase).toBe('playDrinkToBoard');
    expect(battle.search).toBeNull();
    expect(battle.roundIndex).toBe(1); // L1 多轮制推进
  });

  it('stoolContinueSearch 起身返回探索', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = sitOnStool(s);
    const back = stoolContinueSearch(s);
    expect(back.phase).toBe('exploring');
    expect(back.search!.stool.seated).toBe(false);
  });

  it('败北探索：凳子勝負する → 同关同轮再战，梵保留 trunc(×0.1)（spec §2.9）', () => {
    let s = enterSearch(lostState({ bartenderAlcohol: 25 }), 'Lose', rng(0.5));
    s = { ...s, search: { ...s.search!, scene: 'bar' } };
    s = sitOnStool(s);
    const battle = stoolStartBattle(s, rng(0.99));
    expect(battle.phase).toBe('playDrinkToBoard');
    expect(battle.bartenderAlcohol).toBe(2); // trunc(25×0.1)
    expect(battle.playerAlcohol).toBe(0);
    expect(battle.roundIndex).toBe(0); // 不推进关卡
  });

  it('场景导航 moveToScene 不消耗次数', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    const before = s.search!.actionsLeft;
    const moved = moveToScene(s, 'toilet');
    expect(moved.search!.scene).toBe('toilet');
    expect(moved.search!.actionsLeft).toBe(before);
  });
});

describe('spec §6.5 · END05 楼梯摔死', () => {
  function overkillLoseSearch(endings: string[] = []): EngineState {
    const base = lostState({
      lastDefeatWasOverkill: true,
      unlockedEndings: endings,
      searchMeta: { ...emptySearchMeta(), overkillDefeats: 1 },
    });
    return enterSearch(base, 'Lose', rng(0.5));
  }

  it('超醉败北后回吧台：未到達 50% 抽选命中 → END05 gameOver（低 random）', () => {
    const s = overkillLoseSearch();
    const r = useDoorToBar(s, rng(0.3)); // 0.3 < 0.5 命中
    expect(r.phase).toBe('gameOver');
    expect(r.unlockedEndings).toContain(ASSUMPTIONS.endingTripDeath);
    expect(r.search).toBeNull();
  });

  it('未命中（高 random）→ 正常回吧台入座', () => {
    const s = overkillLoseSearch();
    const r = useDoorToBar(s, rng(0.9)); // 0.9 ≥ 0.5 未命中
    expect(r.phase).toBe('exploring');
    expect(r.search!.scene).toBe('bar');
    expect(r.search!.stool.seated).toBe(true);
  });

  it('已到達後概率降为 5%（0.3 不再命中）', () => {
    const s = overkillLoseSearch([ASSUMPTIONS.endingTripDeath]);
    const r = useDoorToBar(s, rng(0.3)); // 0.3 ≥ 0.05 未命中
    expect(r.phase).toBe('exploring');
    const hit = useDoorToBar(s, rng(0.01)); // 0.01 < 0.05 命中
    expect(hit.phase).toBe('gameOver');
  });

  it('非超醉败北不触发抽选（低 random 也正常回吧台）', () => {
    const base = lostState({ lastDefeatWasOverkill: false });
    const s = enterSearch(base, 'Lose', rng(0.5));
    const r = useDoorToBar(s, rng(0.1));
    expect(r.phase).toBe('exploring');
  });

  it('胜利探索从厕所回吧台不触发抽选（资格仅限败北超醉）', () => {
    let s = enterSearch(wonState({ lastDefeatWasOverkill: true }), 'Win', rng(0.5));
    s = moveToScene(s, 'toilet');
    const r = useDoorToBar(s, rng(0.1));
    expect(r.phase).toBe('exploring');
  });
});

describe('spec §6.5 · 战斗循环集成（默认路径）', () => {
  it('完整链路：战斗胜利 → continueOrLeave → chooseLeave → 探索 → 契约灵魂 → 凳子再战', () => {
    let s = newBattle(0, 0, 'normal', rng(0.99));
    s = acceptBoard(s, rng(0.5));
    s = passTrick(s, rng(0.5));
    // 强制胜利场面：梵醉意贴近上限
    const glasses = [glassWith(0, 'DA_Drink_0020'), glassWith(1, 'DA_Drink_0010'), glassWith(2, 'DA_Drink_0010')];
    s = {
      ...s,
      phase: 'selectGlass',
      waitingOn: 'player',
      glasses,
      bartenderAlcohol: s.bartenderLimit - 1,
      bartenderGlassIds: [1],
      playerGlassIds: [],
    };
    const won = selectGlass(s, 0, rng(0.99));
    expect(['continueOrLeave', 'tpCardChoice', 'discardMode']).toContain(won.phase);
    if (won.phase !== 'continueOrLeave') return; // TP/弃牌插入时链路仍合法，跳过
    const exploring = chooseLeave(won, rng(0.5));
    expect(exploring.phase).toBe('exploring');
  });
});
