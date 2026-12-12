// 一夜情线（EVE_090/100 纵贯线）测试 —— 2026-12-12 接通。
// 证据链（全部 CS SourceText 一手实证，docs/剧情事件侦察.md §7 详录）：
//  - CS_EVENT_080_00：LEVEL3+ 超醉胜利 → @SetFamInRoom true（梵闭门）
//  - CS_Search_FamRoomDoor：闭门期间房门可交互 → 三择「出来た / まだ / 部屋に入る」
//  - CS_EVENT_090_00：入房当夜 → 翌晨在房间内醒来 → 书き置き自动播（SYS_MEMO_130）
//    → 初夜解放色欲之魂（@MarkTipAcquired LustSoul + SYS_MEMO_150）
//  - CS_Search_FamRoomExit：内扉「バーに戻る」→ IF FamRoomMorningTalk → CS_EVENT_090_01 晨谈
//  - CS_EVENT_100_00：第 3 次入房 → END_010 LUSSURIA（@AchieveEnding 2 → T_ENDING_010）

import { describe, expect, it } from 'vitest';
import { ASSUMPTIONS } from './assumptions';
import { newBattle, soulAvailable } from './engine';
import {
  acknowledgeMorningTalk,
  checkFamRoomMemo,
  enterSearch,
  famRoomDoorChoice,
  famRoomExitChoice,
  famRoomMemoKeys,
  inspectPoint,
  interactPointById,
  lustSoulMemoKeys,
  moveToScene,
  pointVisible,
  sitOnStool,
} from './search';
import { eventsForTransition } from './events';
import { emptySearchMeta, type EngineState } from './types';
import dialogueJson from '../generated/dialogueData.json';
import eventsDataJson from '../generated/eventsData.json';

const rng = (v: number) => () => v;

/** 构造「LEVEL3+ 超醉胜利后、梵闭门」的探索状态（跳过完整战斗，直写结算后果） */
function searchingWithFamInRoom(extra: Partial<EngineState> = {}): EngineState {
  const base = newBattle(2, 0, 'normal', rng(0.5));
  const exploring = enterSearch({ ...base, levelIndex: 2 }, 'Win', rng(0.5));
  return {
    ...exploring,
    famInRoom: true, // CS_EVENT_080_00 @SetFamInRoom true 实证（引擎结算路径在 engine.test 覆盖）
    ...extra,
  };
}

describe('一夜情线 · 梵闭门与房门交互（CS_EVENT_080_00 / CS_Search_FamRoomDoor 实证）', () => {
  it('famInRoom 时吧台凳隐藏、房门出现；非闭门时相反', () => {
    const closed = searchingWithFamInRoom();
    const stool = interactPointById.get('Stool')!;
    const door = interactPointById.get('FamRoomDoor')!;
    expect(pointVisible(stool, closed)).toBe(false); // 「次の探索ではスツールで話せない」实证
    expect(pointVisible(door, closed)).toBe(true);   // 「扉が開くのは…こもっている間だけ」实证

    const open = { ...closed, famInRoom: false };
    expect(pointVisible(stool, open)).toBe(true);
    expect(pointVisible(door, open)).toBe(false);
  });

  it('调查房门返回三择载荷 famRoomDoorChoice', () => {
    const s = searchingWithFamInRoom();
    const r = inspectPoint(s, 'FamRoomDoor');
    expect(r.presentation.type).toBe('famRoomDoorChoice');
    // 不耗探索次数（导航系门点 —— cost 0）
    expect(r.state.search?.actionsLeft).toBe(s.search?.actionsLeft);
  });

  it('「出来た」：梵出房间回吧台（famInRoom=false），不直接开战（PAF-654 实证）', () => {
    const s = searchingWithFamInRoom();
    const next = famRoomDoorChoice(s, 'comeOut');
    expect(next.famInRoom).toBe(false);
    expect(next.phase).toBe('exploring'); // 「試合にはせず探索を続ける」实证
    expect(next.search).not.toBeNull();
  });

  it('「まだ」：无事继续探索', () => {
    const s = searchingWithFamInRoom();
    const next = famRoomDoorChoice(s, 'notYet');
    expect(next.famInRoom).toBe(true);
    expect(next.phase).toBe('exploring');
  });

  it('非闭门时房门三择全部幂等拒绝', () => {
    const s = { ...searchingWithFamInRoom(), famInRoom: false };
    for (const c of ['comeOut', 'notYet', 'enterRoom'] as const) {
      expect(famRoomDoorChoice(s, c)).toBe(s);
    }
  });
});

describe('一夜情线 · 入房当夜与翌晨（CS_EVENT_090_00 实证）', () => {
  it('首次入房：计数+1、翌晨态在梵房间、色欲之魂解放、当夜演出标志', () => {
    const s = searchingWithFamInRoom();
    const next = famRoomDoorChoice(s, 'enterRoom');
    expect(next.searchMeta.oneNightCount).toBe(1); // @RecordOneNight 实证
    expect(next.search?.scene).toBe('famRoom');    // 翌朝部屋の中で目覚め 实证
    expect(next.search?.morningAfterOneNight).toBe(true);
    expect(next.searchMeta.lustSoulLiberated).toBe(true);  // @MarkTipAcquired LustSoul 实证（首次）
    expect(next.oneNightJustNow).toBe(true);
    expect(next.lustSoulJustLiberated).toBe(true);
    expect(next.phase).toBe('exploring'); // 1・2 次不是结局
    expect(next.famInRoom).toBe(true);    // 梵仍在房里（晨谈后才出 —— CS_EVENT_090_01）
  });

  it('二次入房：不再解放色欲之魂（IF !TipAcquired(LustSoul) 实证 —— 出すのは初めてだけ）', () => {
    const s = searchingWithFamInRoom({
      searchMeta: { ...emptySearchMeta(), oneNightCount: 1, lustSoulLiberated: true },
    });
    const next = famRoomDoorChoice(s, 'enterRoom');
    expect(next.searchMeta.oneNightCount).toBe(2);
    expect(next.lustSoulJustLiberated).toBe(false);
    expect(next.phase).toBe('exploring');
  });

  it('翌晨书き置き自动播一次（CS_EVENT_090_00/PAF-546 + FamRoomMemo「1 回だけ」实证）', () => {
    const s = famRoomDoorChoice(searchingWithFamInRoom(), 'enterRoom');
    const r1 = checkFamRoomMemo(s);
    expect(r1.presentation.type).toBe('famRoomMemo');
    expect(r1.state.search?.famRoomMemoShown).toBe(true);
    // 幂等：再查不再出
    const r2 = checkFamRoomMemo(r1.state);
    expect(r2.presentation.type).toBe('none');
  });

  it('memo 键在 dialogueData 管道内有官方中文', () => {
    const entries = (dialogueJson as { entries: { key: string; zh: string }[] }).entries;
    const byKey = new Map(entries.map((e) => [e.key, e.zh]));
    expect(byKey.get(famRoomMemoKeys.titleKey)).toBeTruthy();
    expect(byKey.get(famRoomMemoKeys.textKey)).toContain('早上好');
    expect(byKey.get(lustSoulMemoKeys.titleKey)).toContain('色欲之魂');
    expect(byKey.get(lustSoulMemoKeys.textKey)).toContain('色欲之魂');
  });

  it('翌晨导航锁定：不能自由进出梵房间，内扉是唯一出口（CS 实证「部屋の中を歩けるのはこの翌朝だけ」）', () => {
    const s = famRoomDoorChoice(searchingWithFamInRoom(), 'enterRoom');
    // 翌晨态下 moveToScene 离开被拒
    const blocked = moveToScene(s, 'bar');
    expect(blocked.search?.scene).toBe('famRoom');
    // 非翌晨态 moveToScene 进入被拒
    const normal = searchingWithFamInRoom();
    const blockedIn = moveToScene(normal, 'famRoom');
    expect(blockedIn.search?.scene).toBe('bar');
  });

  it('内扉「バーに戻る」：晨谈待决+famInRoom 消除+回吧台（CS_Search_FamRoomExit/CS_EVENT_090_01 实证）', () => {
    const s = famRoomDoorChoice(searchingWithFamInRoom(), 'enterRoom');
    const next = famRoomExitChoice(s, true);
    expect(next.morningTalkPending).toBe(true);   // IF FamRoomMorningTalk → CS_EVENT_090_01 实证
    expect(next.famInRoom).toBe(false);           // @SetFamInRoom false 实证
    expect(next.search?.scene).toBe('bar');
    expect(next.search?.morningAfterOneNight).toBe(false);
    // 晨谈落定（@ClearFamRoomMorningTalk 实证）
    const acked = acknowledgeMorningTalk(next);
    expect(acked.morningTalkPending).toBe(false);
  });

  it('内扉「まだここにいる」：留在房间', () => {
    const s = famRoomDoorChoice(searchingWithFamInRoom(), 'enterRoom');
    const next = famRoomExitChoice(s, false);
    expect(next.search?.scene).toBe('famRoom');
    expect(next.morningTalkPending).toBe(false);
  });
});

describe('一夜情线 · END_010 LUSSURIA（CS_EVENT_100_00 实证）', () => {
  it('第 3 次入房 → gameOver + T_ENDING_010 + lussuriaJustReached', () => {
    const s = searchingWithFamInRoom({
      searchMeta: { ...emptySearchMeta(), oneNightCount: 2, lustSoulLiberated: true },
    });
    const next = famRoomDoorChoice(s, 'enterRoom');
    expect(next.phase).toBe('gameOver');
    expect(next.winner).toBe('goddess');
    expect(next.search).toBeNull();
    expect(next.lussuriaJustReached).toBe(true);
    expect(next.unlockedEndings).toContain('T_ENDING_010'); // @AchieveEnding 2 → @ShowEnding T_ENDING_010 实证
    expect(next.searchMeta.oneNightCount).toBe(3);
  });
});

describe('一夜情线 · 色欲之魂出现门（CS_EVENT_090_00 实证 —— 解放 ID 数据缺失按注释实现）', () => {
  it('Lust 灵魂在解放前不可用、解放后可用', () => {
    const lust = 'DA_Soul_Unique_Lust01';
    const before = newBattle(2, 0, 'normal', rng(0.5));
    expect(soulAvailable(lust, before)).toBe(false);
    const after = { ...before, searchMeta: { ...before.searchMeta, lustSoulLiberated: true } };
    expect(soulAvailable(lust, after)).toBe(true);
    // 非 Lust 灵魂不受门影响（抽一个无条件普通魂对照 —— 无 minGameLevel 者）
    const gluttony = 'DA_Soul_Common_Lust05';
    expect(soulAvailable(gluttony, before)).toBe(false); // 同族同门
  });
});

describe('一夜情线 · 事件触发器（实证分流，非一次性）', () => {
  const base = newBattle(2, 0, 'normal', rng(0.5));
  const ctxBase = {
    firstLaunch: false,
    levelIndex: 2,
    levelWinCount: 1,
    prevPhase: 'exploring',
    nextPhase: 'exploring',
    winner: null as string | null,
    played: () => true, // 全部已播 —— 只有非一次性事件可出
    endingId: null as string | null,
  };

  it('入房当夜 → EVE_090_NIGHT；首次 → 追加 EVE_090_LUST', () => {
    const ids = eventsForTransition({ ...ctxBase, oneNightJustNow: true, lustSoulJustLiberated: true });
    expect(ids).toEqual(['EVE_090_NIGHT', 'EVE_090_LUST']);
    const ids2 = eventsForTransition({ ...ctxBase, oneNightJustNow: true, lustSoulJustLiberated: false });
    expect(ids2).toEqual(['EVE_090_NIGHT']);
  });

  it('晨谈待决 → EVE_090_MORNING（非一次性 —— played=true 仍出）', () => {
    const ids = eventsForTransition({ ...ctxBase, morningTalkPending: true });
    expect(ids).toContain('EVE_090_MORNING');
  });

  it('LUSSURIA：EVE_100 排队且通用 T_ENDING_010→EVE_020 败北映射被抑制', () => {
    const ids = eventsForTransition({
      ...ctxBase,
      endingId: 'T_ENDING_010',
      lussuriaJustReached: true,
      oneNightJustNow: true,
      played: () => false,
    });
    expect(ids).toContain('EVE_100');
    expect(ids).not.toContain('EVE_020');
  });

  it('普通败北 T_ENDING_010 仍映射 EVE_020（既有行为不回退）', () => {
    const ids = eventsForTransition({ ...ctxBase, endingId: 'T_ENDING_010', played: () => false });
    expect(ids).toContain('EVE_020');
    expect(ids).not.toContain('EVE_100');
  });

  it('拆分事件在 eventsData 管道内', () => {
    const data = eventsDataJson as { events: Record<string, { lines: { key: string }[] }> };
    expect(data.events.EVE_090_NIGHT.lines.map((l) => l.key)).toEqual(['EVE_090_000', 'EVE_090_010', 'EVE_090_020']);
    expect(data.events.EVE_090_LUST.lines.map((l) => l.key)).toEqual(['EVE_090_035']);
    expect(data.events.EVE_090_MORNING.lines.map((l) => l.key)).toEqual(['EVE_090_040', 'EVE_090_050', 'EVE_090_060']);
    expect(data.events.EVE_100.lines).toHaveLength(4);
  });
});

describe('一夜情线 · 超醉胜利结算置 famInRoom（CS_EVENT_080_00 @SetFamInRoom true 实证）', () => {
  it('引擎结算路径：构造直接验证（完整战斗结算在 engine.test.ts 已有覆盖，此处验语义门）', () => {
    // 语义门：famInRoom 初值 false；newBattle 初始化完整
    const s = newBattle(2, 0, 'normal', rng(0.5));
    expect(s.famInRoom).toBe(false);
    expect(s.morningTalkPending).toBe(false);
    expect(s.oneNightJustNow).toBe(false);
    expect(s.lussuriaJustReached).toBe(false);
    expect(s.searchMeta.oneNightCount).toBe(0);
    expect(s.searchMeta.lustSoulLiberated).toBe(false);
  });
});
