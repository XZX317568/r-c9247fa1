// 剧情对话系统参考实现（纯函数，引擎无关）。
// spec 依据见 ios_port/docs/对话系统侦察.md —— 触发时机凡无字节码证据均为推断。
//
// 职责划分：
//  - DialogueCatalog：dialogueData.json 的运行时索引（按 key / 按组 / 按 phase 过滤）
//  - DialogueQueue：多事件排队、逐句推进、快进（跳过当前句）逻辑
//  - 触发解析：从引擎日志/阶段变化推导该排入哪些语音字幕事件
//
// 字幕与语音同步策略（两边实现一致）：
//   每句 = key（音频文件名即 key）。有音频时显示时长 = 音频时长（下限 1.2s 上限 6s）；
//   无音频（静音或素材缺失）时按字数估算（0.28s/字，钳制 [1.8, 4.5]s）。
//   用户点字幕 = 快进当前句进入下一句；整组播完自动出队。

export type DialogueEntry = {
  key: string;
  zh: string;
  group: string;
  phase: string | null;
  sentence: string | null;
  table: string;
  hasAudio: boolean;
};

export type DialogueData = {
  entries: DialogueEntry[];
  bartalkGroups: Record<string, string[]>;
  trickVoiceBySkillAsset: Record<string, string>;
};

/** 一个待播单元：一组按序播放的句子（BarTalk 组）或单句（战斗事件随机变体） */
export type DialogueCue = {
  /** 触发来源标识（报告/调试用） */
  source: string;
  /** 按序播放的 key 列表 */
  keys: string[];
};

/** 队列中的当前播放位置（纯数据，Swift 侧镜像） */
export type PlaybackState = {
  cue: DialogueCue;
  sentenceIndex: number;
};

export class DialogueCatalog {
  readonly data: DialogueData;
  private byKey = new Map<string, DialogueEntry>();
  /** group → 条目列表（按 key 排序，句序） */
  private byGroup = new Map<string, DialogueEntry[]>();

  constructor(data: DialogueData) {
    this.data = data;
    for (const e of data.entries) {
      this.byKey.set(e.key, e);
      const list = this.byGroup.get(e.group) ?? [];
      list.push(e);
      this.byGroup.set(e.group, list);
    }
    for (const list of this.byGroup.values()) {
      list.sort((a, b) => a.key.localeCompare(b.key));
    }
  }

  entry(key: string): DialogueEntry | undefined {
    return this.byKey.get(key);
  }

  groupEntries(group: string): DialogueEntry[] {
    return this.byGroup.get(group) ?? [];
  }

  /** BarTalk：某醉意阶段的所有闲谈组（phase 后缀精确匹配） */
  bartalkGroupsForPhase(phase: string): string[] {
    return Object.keys(this.data.bartalkGroups)
      .filter((g) => g.startsWith(`BAR_TALK_PHASE${phase}_`))
      .sort();
  }

  /** 某 group 的变体 key 列表（按序） */
  variantKeys(group: string): string[] {
    return this.groupEntries(group).map((e) => e.key);
  }
}

/** 醉意比例 → 阶段后缀（与 E2AudioManager 同口径；Bartalk 文本含 010/030 分档，
 *  battle 以 000/020/040 为主 —— 比例分档取最近可用档由调用方 fallback） */
export function phaseSuffix(alcohol: number, limit: number): string {
  if (limit <= 0) return '000';
  const ratio = alcohol / limit;
  if (ratio >= 0.7) return '040';
  if (ratio >= 0.35) return '020';
  return '000';
}

/** 估算无语音时的字幕时长（秒）：按字符数，钳制 [min, max] */
export function subtitleDuration(text: string, charsPerSec = 3.6, min = 1.8, max = 4.5): number {
  const chars = text.replace(/\s/g, '').length;
  return Math.min(max, Math.max(min, chars / charsPerSec));
}

/** 有语音时字幕时长钳制（秒） */
export function clampVoiceDuration(sec: number): number {
  return Math.min(6, Math.max(1.2, sec));
}

// ---------- 队列（纯状态机，无定时器——驱动方负责计时与到期推进） ----------

export class DialogueQueue {
  private pending: DialogueCue[] = [];
  private active: PlaybackState | null = null;

  /** 入队（组播不打断：已在播时排队等待） */
  enqueue(cue: DialogueCue): void {
    if (cue.keys.length === 0) return;
    this.pending.push(cue);
  }

  /** 当前句 key（无播放返回 null） */
  currentKey(): string | null {
    if (!this.active) {
      this.advanceToNextCue();
    }
    const a = this.active;
    return a ? (a.cue.keys[a.sentenceIndex] ?? null) : null;
  }

  /** 当前 cue 的触发来源（UI 展示/测试用） */
  currentSource(): string | null {
    if (!this.active) this.advanceToNextCue();
    return this.active?.cue.source ?? null;
  }

  /** 队列+正播总句数（测试与 UI 进度用） */
  remainingCount(): number {
    let n = this.pending.reduce((sum, c) => sum + c.keys.length, 0);
    if (this.active) n += this.active.cue.keys.length - this.active.sentenceIndex;
    return n;
  }

  /** 当前句播完（语音结束或字幕计时到期）→ 推进到下一句/下一组。
   *  返回新的当前句 key，播空返回 null。 */
  advance(): string | null {
    if (!this.active) this.advanceToNextCue();
    if (!this.active) return null;
    this.active.sentenceIndex += 1;
    if (this.active.sentenceIndex >= this.active.cue.keys.length) {
      this.active = null;
      this.advanceToNextCue();
    }
    const a = this.active;
    return a ? (a.cue.keys[a.sentenceIndex] ?? null) : null;
  }

  /** 用户点字幕快进：与 advance 同义（快进当前句） */
  skip(): string | null {
    return this.advance();
  }

  /** 清空（如新战斗开始） */
  clear(): void {
    this.pending = [];
    this.active = null;
  }

  private advanceToNextCue(): void {
    if (this.active) return;
    const next = this.pending.shift();
    if (next) this.active = { cue: next, sentenceIndex: 0 };
  }
}

// ---------- 触发解析（推断级别见每条注释；证据细节在报告） ----------

export type DialogueTriggerContext = {
  catalog: DialogueCatalog;
  bartenderAlcohol: number;
  bartenderLimit: number;
  random?: () => number;
};

/** BarTalk 闲谈（推断·中置信：原作战斗中梵在回合间隙随机闲聊；
 *  触发点选「回合开始（进入出牌阶段且为新回合）」——字节码无直接证据，
 *  仅 BarTalk 命名与按 PHASE 分组的结构支撑「按醉意阶段播放」）
 *  返回该阶段随机一组的 cue；该阶段无组返回 null */
export function bartalkCue(ctx: DialogueTriggerContext): DialogueCue | null {
  const rnd = ctx.random ?? Math.random;
  const phase = phaseSuffix(ctx.bartenderAlcohol, ctx.bartenderLimit);
  // Bartalk 阶段后缀为 000/010/020/030（实测四档），battle 口径 040 大醉映射到 030（推断·低置信）
  const bartalkPhase = phase === '040' ? '030' : phase;
  let groups = ctx.catalog.bartalkGroupsForPhase(bartalkPhase);
  if (groups.length === 0) {
    // fallback 到 000（与音频管理器同策略）
    groups = ctx.catalog.bartalkGroupsForPhase('000');
  }
  if (groups.length === 0) return null;
  const pick = groups[Math.floor(rnd() * groups.length)];
  const keys = ctx.catalog.data.bartalkGroups[pick] ?? [];
  if (keys.length === 0) return null;
  return { source: `bartalk:${pick}`, keys };
}

/** 战斗事件语音：家族 + phase 随机一个变体（推断·高置信：
 *  变体尾号 _000/_010… 结构同 BarTalk 句序，但战斗事件语境为即时反应，
 *  原作为单句反应（胜利欢呼等），采用随机变体单播；置信见报告） */
export function battleCue(ctx: DialogueTriggerContext, family: string): DialogueCue | null {
  const rnd = ctx.random ?? Math.random;
  const phase = phaseSuffix(ctx.bartenderAlcohol, ctx.bartenderLimit);
  const candidates: string[] = [];
  for (const p of [phase, '000']) {
    const group = `${family}_PHASE${p}`;
    const keys = ctx.catalog.variantKeys(group);
    if (keys.length > 0) {
      candidates.push(...keys);
      break;
    }
  }
  // 无 phase 后缀家族（BATTLE_DRAW / BATTLE_TRICK_* 直接传完整 family 名）
  if (candidates.length === 0) {
    candidates.push(...ctx.catalog.variantKeys(family));
  }
  const usable = candidates.filter((k) => ctx.catalog.entry(k));
  if (usable.length === 0) return null;
  const key = usable[Math.floor(rnd() * usable.length)];
  return { source: `battle:${family}`, keys: [key] };
}

/** Bar_Femme 低语：组内随机一句（原作 CS_Search_FamTalk_Normal 的 RANDOM+WEIGHT 实测证据；
 *  本移植触发点映射为推断 —— 见 docs/剧情事件侦察.md） */
export function barFemmeCue(ctx: DialogueTriggerContext, group: string): DialogueCue | null {
  const keys = ctx.catalog.variantKeys(group).filter((k) => ctx.catalog.entry(k));
  if (keys.length === 0) return null;
  const rnd = ctx.random ?? Math.random;
  return { source: `barfemme:${group}`, keys: [keys[Math.floor(rnd() * keys.length)]] };
}

/** 玩家出牌语音：技能资产 → BATTLE_TRICK 家族（命名对照，推断·高置信） */
export function trickCue(ctx: DialogueTriggerContext, skillAsset: string): DialogueCue | null {
  const family = ctx.catalog.data.trickVoiceBySkillAsset[skillAsset];
  if (!family) return null;
  const keys = ctx.catalog.variantKeys(family).filter((k) => ctx.catalog.entry(k)?.hasAudio || ctx.catalog.entry(k));
  if (keys.length === 0) return null;
  const rnd = ctx.random ?? Math.random;
  return { source: `trick:${family}`, keys: [keys[Math.floor(rnd() * keys.length)]] };
}
