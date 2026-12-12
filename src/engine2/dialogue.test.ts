import { describe, expect, it } from 'vitest';
import dialogueJson from '../generated/dialogueData.json';
import {
  DialogueCatalog,
  DialogueQueue,
  bartalkCue,
  battleCue,
  clampVoiceDuration,
  phaseSuffix,
  subtitleDuration,
  trickCue,
  type DialogueData,
} from './dialogue';

const data = dialogueJson as unknown as DialogueData;
const catalog = new DialogueCatalog(data);

const seqRandom = (values: number[]) => {
  let i = 0;
  return () => values[i++ % values.length];
};

describe('dialogueData 生成结构', () => {
  it('六个表+system(EPILOGUE 限定)+item/ui(一夜情 memo 白名单)全部进管道', () => {
    const tables = new Set(data.entries.map((e) => e.table));
    expect(tables).toEqual(new Set(['bartalk', 'battle', 'event', 'past', 'endingcall', 'bar_femme', 'system', 'item', 'ui']));
    expect(data.entries.length).toBeGreaterThan(700);
  });

  it('一夜情线 memo/UI 键入库且有官方中文（CS_EVENT_090_00 / CS_Search_FamRoomMemo/Door 实证引用）', () => {
    const memos = data.entries.filter((e) => e.table === 'item' || e.table === 'ui');
    const byKey = new Map(memos.map((e) => [e.key, e.zh]));
    expect(byKey.get('SYS_MEMO_130_TITLE')).toContain('笔记');
    expect(byKey.get('SYS_MEMO_130_TEXT')).toContain('早上好');
    expect(byKey.get('SYS_MEMO_150_TITLE')).toContain('色欲之魂');
    expect(byKey.get('SYS_MEMO_150_TEXT')).toContain('色欲之魂');
    expect(byKey.get('SYS_BAR_FAMROOM_DOOR')).toContain('锁');
  });

  it('EPILOGUE 五键入库且有中文（移植补充翻译 —— 原作 zh-hans 实测为空）', () => {
    const ep = data.entries.filter((e) => e.table === 'system');
    expect(ep.map((e) => e.key).sort()).toEqual([
      'EPILOGUE_000_000', 'EPILOGUE_000_010', 'EPILOGUE_000_020', 'EPILOGUE_010_000', 'EPILOGUE_010_010',
    ]);
    for (const e of ep) {
      expect(e.zh.length, e.key).toBeGreaterThan(0);
      expect(/[一-鿿]/.test(e.zh), `${e.key} 应为中文补充翻译`).toBe(true);
    }
    // system 表只收 EPILOGUE —— SYS_* UI 文案不进剧情库
    expect(data.entries.filter((e) => e.table === 'system').every((e) => e.key.startsWith('EPILOGUE'))).toBe(true);
  });

  it('BarTalk 文本 key 与语音同名对应（管道侦察结论）', () => {
    const bartalk = data.entries.filter((e) => e.table === 'bartalk');
    expect(bartalk).toHaveLength(200);
    expect(bartalk.every((e) => e.hasAudio)).toBe(true);
  });

  it('BarTalk 组按 phase 分组且组内句序正确', () => {
    const groups = catalog.bartalkGroupsForPhase('000');
    expect(groups.length).toBeGreaterThan(10);
    for (const g of groups) {
      expect(g.startsWith('BAR_TALK_PHASE000_')).toBe(true);
      const keys = data.bartalkGroups[g];
      expect(keys.length).toBeGreaterThanOrEqual(2);
      // 句序：key 字典序与句尾号递增一致
      const sorted = [...keys].sort();
      expect(keys).toEqual(sorted);
    }
  });

  it('battle 表语音家族结构：CHEERS 有 phase 变体', () => {
    const keys = catalog.variantKeys('BATTLE_CHEERS_PHASE000');
    expect(keys.length).toBeGreaterThanOrEqual(5);
    expect(keys[0]).toBe('BATTLE_CHEERS_PHASE000_000');
  });
});

describe('key 解析与索引', () => {
  it('entry/group 索引一致', () => {
    const e = catalog.entry('BAR_TALK_PHASE000_000_010');
    expect(e?.group).toBe('BAR_TALK_PHASE000_000');
    expect(e?.phase).toBe('000');
    expect(e?.sentence).toBe('010');
  });

  it('trick 家族映射覆盖 10 张主动卡', () => {
    expect(Object.keys(data.trickVoiceBySkillAsset)).toHaveLength(10);
    expect(data.trickVoiceBySkillAsset.DA_SkillItemV2_0001).toBe('BATTLE_TRICK_CHECK');
  });
});

describe('phaseSuffix 与字幕时长', () => {
  it('醉意比例分档', () => {
    expect(phaseSuffix(0, 100)).toBe('000');
    expect(phaseSuffix(40, 100)).toBe('020');
    expect(phaseSuffix(80, 100)).toBe('040');
    expect(phaseSuffix(10, 0)).toBe('000');
  });

  it('字幕时长按字数钳制', () => {
    expect(subtitleDuration('短')).toBe(1.8);
    expect(subtitleDuration('这是一句比较长比较长的台词文本内容用于测试时长估算')).toBeGreaterThan(1.8);
    expect(subtitleDuration('x'.repeat(200))).toBe(4.5);
    expect(clampVoiceDuration(0.5)).toBe(1.2);
    expect(clampVoiceDuration(3)).toBe(3);
    expect(clampVoiceDuration(30)).toBe(6);
  });
});

describe('DialogueQueue 队列逻辑', () => {
  it('按序播放一组多句，播完自动出队进下一组', () => {
    const q = new DialogueQueue();
    q.enqueue({ source: 'bartalk:G1', keys: ['A_000', 'A_010'] });
    q.enqueue({ source: 'battle:WIN', keys: ['W_000'] });
    expect(q.currentKey()).toBe('A_000');
    expect(q.advance()).toBe('A_010');
    expect(q.advance()).toBe('W_000'); // 组播完自动进下一组
    expect(q.advance()).toBeNull();
    expect(q.currentKey()).toBeNull();
  });

  it('排队不打断：后入队的事件等待前面的播完', () => {
    const q = new DialogueQueue();
    q.enqueue({ source: 's1', keys: ['K1'] });
    q.enqueue({ source: 's2', keys: ['K2'] });
    expect(q.currentSource()).toBe('s1');
    q.advance();
    expect(q.currentSource()).toBe('s2');
  });

  it('快进（用户点字幕）跳到下一 key', () => {
    const q = new DialogueQueue();
    q.enqueue({ source: 's', keys: ['K1', 'K2'] });
    expect(q.currentKey()).toBe('K1');
    expect(q.skip()).toBe('K2');
  });

  it('remainingCount 统计正播+排队', () => {
    const q = new DialogueQueue();
    q.enqueue({ source: 'a', keys: ['1', '2'] });
    q.enqueue({ source: 'b', keys: ['3'] });
    expect(q.remainingCount()).toBe(3);
    q.currentKey();
    q.advance();
    expect(q.remainingCount()).toBe(2);
  });

  it('空 keys 不入队；clear 清空', () => {
    const q = new DialogueQueue();
    q.enqueue({ source: 'x', keys: [] });
    expect(q.currentKey()).toBeNull();
    q.enqueue({ source: 'y', keys: ['K'] });
    q.clear();
    expect(q.currentKey()).toBeNull();
  });
});

describe('触发推断（无字节码证据，推断级见报告）', () => {
  const ctx = {
    catalog,
    bartenderAlcohol: 0,
    bartenderLimit: 100,
  };

  it('bartalkCue：清醒期抽到 PHASE000 组，返回整组按键序', () => {
    const cue = bartalkCue({ ...ctx, random: seqRandom([0]) });
    expect(cue).not.toBeNull();
    expect(cue!.source.startsWith('bartalk:BAR_TALK_PHASE000_')).toBe(true);
    expect(cue!.keys.length).toBeGreaterThanOrEqual(2);
    // 整组句序 key 升序
    expect([...cue!.keys].sort()).toEqual(cue!.keys);
  });

  it('bartalkCue：大醉 040 映射 bartalk 030 档', () => {
    const cue = bartalkCue({ ...ctx, bartenderAlcohol: 80, random: seqRandom([0]) });
    expect(cue!.source.startsWith('bartalk:BAR_TALK_PHASE030_')).toBe(true);
  });

  it('battleCue：CHEERS 单变体随机，phase fallback 到 000', () => {
    const cue = battleCue({ ...ctx, bartenderAlcohol: 40, random: seqRandom([0]) }, 'BATTLE_CHEERS');
    expect(cue!.keys).toHaveLength(1);
    expect(cue!.keys[0].startsWith('BATTLE_CHEERS_PHASE020_')).toBe(true);
  });

  it('battleCue：无对应文本/音频家族返回 null（静默降级）', () => {
    expect(battleCue(ctx, 'BATTLE_NONEXISTENT')).toBeNull();
  });

  it('trickCue：查验 → BATTLE_TRICK_CHECK 变体', () => {
    const cue = trickCue({ ...ctx, random: seqRandom([0]) }, 'DA_SkillItemV2_0001');
    expect(cue!.keys[0].startsWith('BATTLE_TRICK_CHECK')).toBe(true);
    expect(trickCue(ctx, 'DA_SkillItemV2_9999')).toBeNull();
  });
});

// ---- Bar_Femme（第二批接入；对照 Swift barFemmeCue） ----
import { barFemmeCue } from './dialogue';

describe('barFemmeCue 低语', () => {
  it('BAR_F_START000_PHASE000 组随机一句且 key 属于该组', () => {
    const cue = barFemmeCue(
      { catalog, bartenderAlcohol: 0, bartenderLimit: 14, random: seqRandom([0]) },
      'BAR_F_START000_PHASE000'
    );
    expect(cue).not.toBeNull();
    expect(cue!.keys).toHaveLength(1);
    expect(cue!.keys[0].startsWith('BAR_F_START000_PHASE000_')).toBe(true);
    expect(cue!.source).toBe('barfemme:BAR_F_START000_PHASE000');
  });

  it('NEXTBATTLE 组有 10+ 变体（原作探索闲谈池实测）', () => {
    const keys = catalog.variantKeys('BAR_F_NEXTBATTLE_PHASE000');
    expect(keys.length).toBeGreaterThanOrEqual(10);
  });

  it('不存在的组返回 null（静默降级）', () => {
    expect(barFemmeCue({ catalog, bartenderAlcohol: 0, bartenderLimit: 14 }, 'BAR_F_NOPE')).toBeNull();
  });
});
