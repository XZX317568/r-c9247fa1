// 剧情事件播放层参考实现（纯函数，引擎无关）—— 与 Swift E2EventPlayer 1:1 镜像。
//
// 数据来源：eventsData.json（tools/build_events_data.mjs 从原作 ChobiScript
// SourceText 线性提取）。播放语义：
//  - 事件 = 按序台词序列，每句绑定一个 flipbook（缺素材为 null → UI 降级 emoji）
//  - 用户点屏推进当前句；自动模式按字幕时长推进（事件无语音 —— 实测 EVE 无同名音频）
//  - 长按/快进 = 极短字幕时长（0.4s/句）；跳过按钮 = 直接结束整个事件
//  - 多事件触发排队，不打断正播事件
//
// 触发映射置信度见 docs/剧情事件侦察.md：凡推断均在 trigger 表里注明。

export type EventLine = {
  key: string;
  text: string;
  anim: string | null;
  flipbook: string | null;
  loop: boolean;
};

export type StoryEvent = {
  id: string;
  lines: EventLine[];
};

export type EventsData = {
  schema: number;
  events: Record<string, StoryEvent>;
};

// ---------- 触发点（引擎状态变化 → 事件 id；置信度分级见注释） ----------

export type EventTriggerContext = {
  /** 是否首次启动（无存档且未播过 intro） */
  firstLaunch: boolean;
  /** 当前关卡 index（0-based） */
  levelIndex: number;
  /** 本关累计胜场 */
  levelWinCount: number;
  /** 上一状态 → 新状态的引擎阶段转移 */
  prevPhase: string;
  nextPhase: string;
  /** 新状态的 winner（结算时） */
  winner: string | null;
  /** 是否已播过该事件（一次性事件去重） */
  played: (id: string) => boolean;
  /** 通关结局 id（victory 时解锁的最后一个） */
  endingId: string | null;
};

/** 一次性剧情事件触发判定。返回应入队的事件 id 列表（可能空）。
 *
 * 证据链（docs/剧情事件侦察.md 详录）：
 *  - CS_EVENT_000_00/01 注释「探索モードから開始」+ SeenFirstPlayHelp 跳过逻辑
 *    → EVE_000 = 首次启动开场（实测·高置信）
 *  - CS_EVENT_010_00 首行注释「ファムに初回勝利時」（= 首次战胜梵）
 *    且由 CS_Battle_Win 调用 → 第一次 continueOrLeave（高置信）
 *  - CS_EVENT_110_00「LEVEL3 の最終勝利（3 勝目）」→ level3(L2,index 2) 胜场达标
 *    首次进灵魂酒吧（高置信，但本作无钥匙系统完全还原——L3 最终胜 = levelIndex 2 且
 *    roundIndex 为该关最后一轮的胜利后）
 *  - CS_EVENT_230_00「LEVEL4 の最終勝利（3 勝目）」→ 同上 levelIndex 3（高置信）
 *  - 通关 victory：END 系列在原作由具体剧情条件分流（END02 开门/END09 关门/
 *    END10 续地狱等），本移植无探索模式与分流条件，统一映射 EVE_END02（推断·低置信）
 */
export function eventsForTransition(ctx: EventTriggerContext): string[] {
  const ids: string[] = [];

  // 首次启动开场（原作：new game → 探索入店 → 开场白 → 第一战）
  if (ctx.firstLaunch && !ctx.played('EVE_000')) {
    ids.push('EVE_000');
  }

  // 首次胜利（任意关）：continueOrLeave 是战斗胜利结算后的分支点
  if (ctx.prevPhase !== 'continueOrLeave' && ctx.nextPhase === 'continueOrLeave' && !ctx.played('EVE_010')) {
    ids.push('EVE_010');
  }

  // L3/L4 最终胜场事件：胜利结算瞬间（continueOrLeave 出现）且 levelWinCount 达 3
  if (ctx.nextPhase === 'continueOrLeave' && ctx.prevPhase !== 'continueOrLeave') {
    if (ctx.levelIndex === 2 && ctx.levelWinCount >= 3 && !ctx.played('EVE_110')) {
      ids.push('EVE_110');
    }
    if (ctx.levelIndex === 3 && ctx.levelWinCount >= 3 && !ctx.played('EVE_230')) {
      ids.push('EVE_230');
    }
  }

  // 通关：结局演出（推断·低置信分流，统一 END02 脱出结局）
  if (ctx.nextPhase === 'victory' && ctx.prevPhase !== 'victory' && !ctx.played('EVE_END02')) {
    ids.push('EVE_END02');
  }

  return ids;
}

// ---------- 播放状态机（纯数据；驱动方计时） ----------

export class EventPlayback {
  readonly event: StoryEvent;
  index = 0;
  /** 快进中（长按）：字幕时长缩短 */
  fastForward = false;

  constructor(event: StoryEvent) {
    this.event = event;
  }

  currentLine(): EventLine | null {
    return this.event.lines[this.index] ?? null;
  }

  /** 推进一句；返回 false 表示事件播完 */
  advance(): boolean {
    if (this.index >= this.event.lines.length) return false;
    this.index += 1;
    return this.index < this.event.lines.length;
  }

  /** 当前句显示秒数（无语音按字数；快进时极短） */
  currentDuration(charsPerSec = 3.6): number {
    const line = this.currentLine();
    if (!line) return 0;
    if (this.fastForward) return 0.4;
    const chars = line.text.replace(/\s/g, '').length;
    return Math.min(5.5, Math.max(2.0, chars / charsPerSec));
  }

  get finished(): boolean {
    return this.index >= this.event.lines.length;
  }
}

/** 事件队列：多触发排队，一次播一个 */
export class EventQueue {
  private pending: string[] = [];
  activeId: string | null = null;

  enqueue(id: string): void {
    if (this.activeId === id || this.pending.includes(id)) return;
    this.pending.push(id);
  }

  /** 取下一个应播事件 id（无则 null）；不重复出队已激活的 */
  next(): string | null {
    if (this.activeId) return this.activeId;
    this.activeId = this.pending.shift() ?? null;
    return this.activeId;
  }

  /** 当前事件播完/跳过，出队 */
  finishActive(): void {
    this.activeId = null;
  }

  get idle(): boolean {
    return !this.activeId && this.pending.length === 0;
  }

  clear(): void {
    this.pending = [];
    this.activeId = null;
  }
}
