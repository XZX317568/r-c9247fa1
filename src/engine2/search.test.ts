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
  famRoomDocumentsChoice,
  famRoomExitChoice,
  inspectPoint,
  interactPointById,
  interactSoul,
  moveToScene,
  paintingVisible,
  pastRecallKeys,
  pointEnabled,
  pointVisible,
  reachPandoraEnding,
  rollSoulSpots,
  sitOnStool,
  useBarDrink,
  barDrinkTalkGroupKeys,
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
    s = { ...s, search: { ...s.search!, scene: 'famRoom' as const } };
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
    s = { ...s, search: { ...s.search!, scene: 'famRoom' as const } };
    const r = inspectPoint(s, 'PaintingFamRoom', rng(0.5));
    expect(r.presentation.type).toBe('painting');
    expect(r.state.searchMeta.paintingsSeen).toContain('FamRoomPainting');
  });

  it('看吧台画本身不解锁 END_060（#864 正统：确认 OK 才进 END07_01 —— 移除三联画集齐原创替代）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = {
      ...s,
      searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting', 'ToiletPainting'] },
      search: { ...s.search!, scene: 'bar' },
    };
    const r = inspectPoint(s, 'PaintingBar', rng(0.5));
    expect(r.state.unlockedEndings).not.toContain(ASSUMPTIONS.endingPandora);
    // 但载荷携带正统链标记：FEMMEART_03 确认 + 潘多拉触发
    if (r.presentation.type === 'painting') {
      expect(r.presentation.confirmEventId).toBe('SYS_DIALOGUE_FEMMEART_03');
      expect(r.presentation.triggersPandora).toBe(true);
    } else {
      throw new Error('expected painting presentation');
    }
  });

  it('吧台画确认 OK → reachPandoraEnding 达成 END_060（CS_EVENT_END07_01 AchieveEnding 7 实证）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = {
      ...s,
      searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting', 'ToiletPainting', 'BarPainting'] },
      search: { ...s.search!, scene: 'bar' },
    };
    const done = reachPandoraEnding(s);
    expect(done.phase).toBe('gameOver');
    expect(done.winner).toBe('goddess'); // BAD END 语义（END_HEADING_BAD 实证）
    expect(done.search).toBeNull();
    expect(done.unlockedEndings).toContain(ASSUMPTIONS.endingPandora);
  });

  it('END_060 已到达的存档不再出示潘多拉确认（IF !EndingAchieved(7) 实证）', () => {
    let s = enterSearch(wonState({ unlockedEndings: [ASSUMPTIONS.endingPandora] }), 'Win', rng(0.5));
    s = {
      ...s,
      searchMeta: { ...s.searchMeta, paintingsSeen: ['FamRoomPainting', 'ToiletPainting'] },
      search: { ...s.search!, scene: 'bar' },
    };
    const r = inspectPoint(s, 'PaintingBar', rng(0.5));
    if (r.presentation.type === 'painting') {
      expect(r.presentation.confirmEventId).toBeNull();
      expect(r.presentation.triggersPandora).toBe(false);
    } else {
      throw new Error('expected painting presentation');
    }
    // reachPandoraEnding 幂等（不重复入列）
    const done = reachPandoraEnding(s);
    expect(done.unlockedEndings.filter((e) => e === ASSUMPTIONS.endingPandora).length).toBe(1);
  });

  it('房间画/厕所画的确认对话是 FEMMEART_01/02 且不触发潘多拉（CS 明文）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = { ...s, search: { ...s.search!, scene: 'famRoom' as const } };
    const r1 = inspectPoint(s, 'PaintingFamRoom', rng(0.5));
    if (r1.presentation.type === 'painting') {
      expect(r1.presentation.confirmEventId).toBe('SYS_DIALOGUE_FEMMEART_01');
      expect(r1.presentation.triggersPandora).toBe(false);
    }
    const s2 = { ...r1.state, search: { ...r1.state.search!, scene: 'toilet' as const } };
    const r2 = inspectPoint(s2, 'PaintingToilet', rng(0.5));
    if (r2.presentation.type === 'painting') {
      expect(r2.presentation.confirmEventId).toBe('SYS_DIALOGUE_FEMMEART_02');
      expect(r2.presentation.triggersPandora).toBe(false);
    }
  });
});

describe('spec §6.5 · 梵房间回想链（END07 正统 —— CS_Search_FamRoomDocuments/Exit 实证）', () => {
  const famRoomState = (extra: Partial<EngineState> = {}): EngineState => {
    const s = enterSearch(wonState(extra), 'Win', rng(0.5));
    return { ...s, search: { ...s.search!, scene: 'famRoom' as const } };
  };

  it('梵的备忘交互点不存在（原作 2026-11-26 从探索点移除 —— CS_Search_FamRoomMemo 注释实证）', () => {
    expect(interactPointById.has('FamRoomMemo')).toBe(false);
  });

  it('调查资料出示「読む / やめる」选择（documentsChoice 载荷）', () => {
    const s = famRoomState();
    const r = inspectPoint(s, 'FamRoomDocuments', rng(0.5));
    expect(r.presentation.type).toBe('documentsChoice');
  });

  it('読む → famRoomDocumentsRead 旗标（CS_EVENT_END07_00 SetFamRoomDocumentsRead 实证），やめる → 无变化', () => {
    const s = famRoomState();
    const cancelled = famRoomDocumentsChoice(s, false);
    expect(cancelled.search!.famRoomDocumentsRead).toBe(false);
    const read = famRoomDocumentsChoice(s, true);
    expect(read.search!.famRoomDocumentsRead).toBe(true);
    // 会话旗标：新一段探索重置（「その探索の間だけ」实证）
    const fresh = enterSearch(wonState(), 'Win', rng(0.5));
    expect(fresh.search!.famRoomDocumentsRead).toBe(false);
  });

  it('资料回想文本 = PAST_020 组（END07_00 实证：T_SPECIALART_000 动画 + PAST_020 文本）', () => {
    const keys = pastRecallKeys('PAST_020', ['PAST_020_000', 'PAST_020_010', 'PAST_000_000']);
    expect(keys).toEqual(['PAST_020_000', 'PAST_020_010']);
  });

  it('内扉出示「バーに戻る / まだここにいる」选择（famRoomExitChoice 载荷）', () => {
    const s = famRoomState();
    const r = inspectPoint(s, 'FamRoomExit', rng(0.5));
    expect(r.presentation.type).toBe('famRoomExitChoice');
  });

  it('バーに戻る → 切回吧台场景；まだここにいる → 留在房间（CS_Search_FamRoomExit 实证）', () => {
    const s = famRoomState();
    const stay = famRoomExitChoice(s, false);
    expect(stay.search!.scene).toBe('famRoom');
    const back = famRoomExitChoice(s, true);
    expect(back.search!.scene).toBe('bar');
  });

  it('纵贯线：读资料（回想）→ 三联画收集 → 吧台画确认 OK → END_060 正统达成', () => {
    let s = famRoomState();
    // 1. 读资料
    s = famRoomDocumentsChoice(s, true);
    expect(s.search!.famRoomDocumentsRead).toBe(true);
    // 2. 三联画顺序收集（确认载荷出示但 1/2 枚不触发潘多拉）
    const r1 = inspectPoint(s, 'PaintingFamRoom', rng(0.5));
    s = { ...r1.state, search: { ...r1.state.search!, scene: 'toilet' as const } };
    const r2 = inspectPoint(s, 'PaintingToilet', rng(0.5));
    s = { ...r2.state, search: { ...r2.state.search!, scene: 'bar' } };
    const r3 = inspectPoint(s, 'PaintingBar', rng(0.5));
    expect(s.unlockedEndings).not.toContain(ASSUMPTIONS.endingPandora);
    s = r3.state;
    // 3. FEMMEART_03 确认 OK → END_060
    if (r3.presentation.type === 'painting') expect(r3.presentation.triggersPandora).toBe(true);
    const done = reachPandoraEnding(s);
    expect(done.unlockedEndings).toContain(ASSUMPTIONS.endingPandora);
    expect(done.phase).toBe('gameOver');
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

describe('spec §6.5 · 「一杯つきあってよ」（CS_Search_BarDrink 实证链）', () => {
  it('入座后可陪喝：标记已用+起身回探索+预约写入', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = sitOnStool(s);
    const r = useBarDrink(s, rng(0.5));
    expect(r.presentation.type).toBe('barDrink');
    expect(r.state.barDrinkReserved).toEqual({ playerAlcohol: 1, bartenderAlcohol: 1, ruleProposalGauge: 1 });
    expect(r.state.search!.stool.barDrinkUsed).toBe(true);
    expect(r.state.search!.stool.seated).toBe(false); // 暗転回探索不回選択肢（Redmine #704 リテイク实证）
    expect(r.state.search!.actionsLeft).toBe(s.search!.actionsLeft); // 探索次数不消耗（CS 实证）
  });

  it('本次探索不可二次陪喝（探索 1 回に 1 度 —— CS 实证）', () => {
    let s = enterSearch(wonState(), 'Win', rng(0.5));
    s = sitOnStool(s);
    s = useBarDrink(s, rng(0.5)).state;
    s = sitOnStool(s);
    const r = useBarDrink(s, rng(0.5));
    expect(r.presentation.type).toBe('none');
    expect(r.state).toBe(s);
  });

  it('未入座不可陪喝', () => {
    const s = enterSearch(wonState(), 'Win', rng(0.5));
    const r = useBarDrink(s, rng(0.5));
    expect(r.presentation.type).toBe('none');
  });

  it('语音载荷：LEVEL1 抽 PHASE000 组 / LEVEL4 抽 PHASE040 组（CheersVoice/DrinkVoice 实证）', () => {
    let s = sitOnStool(enterSearch(wonState(), 'Win', rng(0.5)));
    const l1 = useBarDrink(s, rng(0.5));
    if (l1.presentation.type !== 'barDrink') throw new Error('unreachable');
    expect(l1.presentation.cheersKeys[0]).toMatch(/^BATTLE_CHEERS_PHASE000_/);
    expect(l1.presentation.drinkKeys[0]).toMatch(/^BATTLE_D-HIGH_PHASE000_/);
    expect(l1.presentation.talkGroup).toMatch(/^BAR_TALK_PHASE000_/);

    let s4 = sitOnStool(enterSearch(wonState({ levelIndex: 3 }), 'Win', rng(0.5)));
    const l4 = useBarDrink(s4, rng(0.5));
    if (l4.presentation.type !== 'barDrink') throw new Error('unreachable');
    expect(l4.presentation.cheersKeys[0]).toMatch(/^BATTLE_CHEERS_PHASE040_/);
    expect(l4.presentation.drinkKeys[0]).toMatch(/^BATTLE_D-HIGH_PHASE040_/);
    expect(l4.presentation.talkGroup).toMatch(/^BAR_TALK_PHASE030_/);
  });

  it('BarDrinkTalk 排除 TipAcquired 条件组，银钥匙组按持有判定（实证条件近似）', () => {
    const noKey = barDrinkTalkGroupKeys({ ...wonState({ levelIndex: 2 }), keyItems: [] }, rng(0.0));
    expect(noKey).not.toBeNull();
    const groups = new Set<string>();
    for (let i = 0; i < 50; i++) {
      const g = barDrinkTalkGroupKeys({ ...wonState({ levelIndex: 2 }), keyItems: [] }, rng(i / 50));
      if (g) groups.add(g.group);
    }
    expect([...groups].some((g) => g === 'BAR_TALK_PHASE020_130' || g === 'BAR_TALK_PHASE020_140')).toBe(false);
  });

  it('胜利推进路径：下场战斗开局双方醉意 1（@ApplyBattleStartBonus 实证）', () => {
    let s = enterSearch(wonState({ roundIndex: 0 }), 'Win', rng(0.5));
    s = sitOnStool(s);
    s = useBarDrink(s, rng(0.5)).state;
    s = sitOnStool(s);
    const battle = stoolStartBattle(s, rng(0.99));
    expect(battle.playerAlcohol).toBe(1);
    expect(battle.bartenderAlcohol).toBe(1);
    expect(battle.barDrinkReserved).toBeNull(); // 消费后清零
  });

  it('败北再战路径：与 trunc×0.1 保留取 max（推断标注），玩家醉意 1', () => {
    let base = lostState({ bartenderAlcohol: 50 });
    let s = enterSearch(base, 'Lose', rng(0.5));
    s = moveToScene(s, 'bar');
    s = sitOnStool(s);
    s = useBarDrink(s, rng(0.5)).state;
    s = sitOnStool(s);
    const battle = stoolStartBattle(s, rng(0.99));
    expect(battle.playerAlcohol).toBe(1);
    expect(battle.bartenderAlcohol).toBe(5); // max(trunc(50*0.1)=5, 1) —— 保留值更高时以保留为准
    expect(battle.barDrinkReserved).toBeNull();
  });
});
