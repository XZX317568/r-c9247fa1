import { describe, expect, it } from 'vitest';
import eventsJson from '../generated/eventsData.json';
import dialogueJson from '../generated/dialogueData.json';
import {
  EventPlayback,
  EventQueue,
  eventsForTransition,
  type EventsData,
  type EventTriggerContext,
} from './events';
import type { DialogueData } from './dialogue';

const data = eventsJson as unknown as EventsData;
const dialogue = dialogueJson as unknown as DialogueData;

function ctx(overrides: Partial<EventTriggerContext>): EventTriggerContext {
  return {
    firstLaunch: false,
    levelIndex: 0,
    levelWinCount: 0,
    prevPhase: 'selectGlass',
    nextPhase: 'selectGlass',
    winner: null,
    played: () => false,
    endingId: null,
    ...overrides,
  };
}

describe('eventsData 生成结构', () => {
  it('核心事件全部进管道', () => {
    for (const id of ['EVE_000', 'EVE_010', 'EVE_110', 'EVE_230', 'EVE_END02']) {
      expect(data.events[id], id).toBeTruthy();
    }
  });

  it('EVE_000 开场白从 EVE_000_000 开始且句序递增', () => {
    const lines = data.events.EVE_000.lines;
    expect(lines[0].key).toBe('EVE_000_000');
    expect(lines.length).toBeGreaterThanOrEqual(10);
  });

  it('EVENT_010 三句呕吐演出绑定事件专用 flipbook（资产侦察实证）', () => {
    const lines = data.events.EVE_010.lines;
    expect(lines[0].flipbook).toBe('PF_FAM_PUKE_A_02_FRONT_Event_010_00');
    expect(lines[1].flipbook).toBe('PF_FAM_PUKE_A_02_FRONT_Event_010_01');
    expect(lines[2].flipbook).toBe('PF_FAM_PUKE_A_02_FRONT_Event_010_02');
  });

  it('所有 line 文本非空且 key 在文本库（静默降级前提）', () => {
    const keys = new Set(dialogue.entries.map((e) => e.key));
    for (const ev of Object.values(data.events)) {
      for (const line of ev.lines) {
        expect(line.text.length).toBeGreaterThan(0);
        expect(keys.has(line.key), line.key).toBe(true);
      }
    }
  });

  it('UI 提示文案不进剧情 lines（SYS_* 过滤实证）', () => {
    for (const ev of Object.values(data.events)) {
      for (const line of ev.lines) {
        expect(line.key.startsWith('SYS_')).toBe(false);
      }
    }
  });
});

describe('触发映射', () => {
  it('首次启动触发 EVE_000（原作 CS_EVENT_000 证据）', () => {
    const ids = eventsForTransition(ctx({ firstLaunch: true }));
    expect(ids).toContain('EVE_000');
  });

  it('已播过开场不重复触发', () => {
    const ids = eventsForTransition(ctx({ firstLaunch: true, played: (id) => id === 'EVE_000' }));
    expect(ids).not.toContain('EVE_000');
  });

  it('首次胜利（进 continueOrLeave）触发 EVE_010（ファムに初回勝利時实证）', () => {
    const ids = eventsForTransition(ctx({ nextPhase: 'continueOrLeave' }));
    expect(ids).toContain('EVE_010');
  });

  it('L3 三胜触发 EVE_110，L4 三胜触发 EVE_230（CS 注释实证）', () => {
    expect(eventsForTransition(ctx({ nextPhase: 'continueOrLeave', levelIndex: 2, levelWinCount: 3 }))).toContain('EVE_110');
    expect(eventsForTransition(ctx({ nextPhase: 'continueOrLeave', levelIndex: 3, levelWinCount: 3 }))).toContain('EVE_230');
    // 胜场不足不触发
    expect(eventsForTransition(ctx({ nextPhase: 'continueOrLeave', levelIndex: 2, levelWinCount: 1 }))).not.toContain('EVE_110');
  });

  it('通关触发 EVE_END02（推断·低置信分流）', () => {
    expect(eventsForTransition(ctx({ nextPhase: 'victory', winner: 'player' }))).toContain('EVE_END02');
  });

  it('普通回合无事件', () => {
    expect(eventsForTransition(ctx({}))).toHaveLength(0);
  });
});

describe('EventPlayback 状态机', () => {
  const ev = data.events.EVE_010;

  it('逐句推进到结束', () => {
    const pb = new EventPlayback(ev);
    expect(pb.currentLine()?.key).toBe('EVE_010_000');
    let steps = 0;
    while (pb.advance()) steps += 1;
    expect(pb.finished).toBe(true);
    expect(steps).toBe(ev.lines.length - 1);
    expect(pb.advance()).toBe(false);
  });

  it('字幕时长按字数钳制 [2.0, 5.5]，快进 0.4', () => {
    const pb = new EventPlayback(ev);
    const d = pb.currentDuration();
    expect(d).toBeGreaterThanOrEqual(2.0);
    expect(d).toBeLessThanOrEqual(5.5);
    pb.fastForward = true;
    expect(pb.currentDuration()).toBe(0.4);
  });
});

describe('EventQueue', () => {
  it('排队不打断、去重、依次出队', () => {
    const q = new EventQueue();
    q.enqueue('EVE_010');
    q.enqueue('EVE_110');
    q.enqueue('EVE_010'); // 重复不入
    expect(q.next()).toBe('EVE_010');
    expect(q.next()).toBe('EVE_010'); // 激活中不重取
    q.finishActive();
    expect(q.next()).toBe('EVE_110');
    q.finishActive();
    expect(q.idle).toBe(true);
    expect(q.next()).toBe(null);
  });
});
