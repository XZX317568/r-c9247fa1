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
  /** —— 以下为 2026-12-12 结局分流/触发器补全新增的状态快照（旧调用方传默认值即为关闭态） —— */
  /** 新状态的钥匙持有（EVE_120 双钥判定 / 碎片判定） */
  keyItems?: string[];
  /** 转移过程中新增的钥匙（EVE_030/050 检测：applySoulContract 前后对比） */
  keysGained?: string[];
  /** 新状态是否为碎片吐出胜利（EVE_GoddessFragment） */
  fragmentJustSpat?: boolean;
  /** LEVEL3+ 超醉胜利累计（EVE_080） */
  overkillWins?: number;
  /** 命运选择待决（EVE_230 已完成播放后 UI 出分支键） */
  fateChoicePending?: boolean;
  /** 地狱之门选择待决（EVE_120） */
  hellgateChoicePending?: boolean;
  /** 回想待决（EVE_200） */
  hellRecallPending?: boolean;
  /** 自灭结局达成瞬间（END06：winner=goddess 且 unlockedEndings 新增 T_ENDING_050） */
  selfDestructJustNow?: boolean;
  /** 结局 id 全集（用于判定END03 分流等；可选） */
  unlockedEndings?: string[];
  /** 阶段转移进入战斗时的关卡是否发生了变化（LevelAdvanced 对应） */
  levelAdvanced?: boolean;
  /** —— 2026-12-12 一夜情线（EVE_090/100 纵贯线）新增快照 —— */
  /** 入房当夜（famRoomDoorChoice('enterRoom') 落定瞬间）—— EVE_090_NIGHT 当夜演出输入 */
  oneNightJustNow?: boolean;
  /** 当夜首次解放色欲之魂 —— EVE_090_LUST（035 句）+ SYS_MEMO_150 提示输入 */
  lustSoulJustLiberated?: boolean;
  /** END_010 LUSSURIA 达成瞬间 —— EVE_100 结局演出输入（优先级高于通用败北映射） */
  lussuriaJustReached?: boolean;
  /** 翌晨晨谈待决（CS_EVENT_090_01 IF FamRoomMorningTalk 实证）—— EVE_090_MORNING 输入 */
  morningTalkPending?: boolean;
};

/** 一次性剧情事件触发判定。返回应入队的事件 id 列表（可能空）。
 *
 * 证据链（docs/剧情事件侦察.md 详录，全部转写自 CS 脚本注释 —— 实证条目标脚本名，推断条目标推断）：
 * 主线链：
 *  - EVE_000 开场 / EVE_010 首胜 / EVE_110 L3 最终胜 / EVE_230 L4 最终胜（CS 注释实证·高置信）
 *  - EVE_030 白银钥匙契约后（CS_EVENT_030_00「白銀の鍵の入手後の会話」实证）
 *  - EVE_050 黄金钥匙契约后（CS_EVENT_050_00 实证）
 *  - EVE_040 升 L2 首战冒头（CS_EVENT_040_01「CS_Battle_Start IF LevelAdvanced && GameLevel == 2」实证）
 *  - EVE_060+EVE_070 升 L3 首战冒头（CS_EVENT_070_01 实证；060 吞钥演出文本已并入 EVE_060/070 管道）
 *  - EVE_120 地狱之门对话（CS_EVENT_120_00 实证：L3 双钥坐凳 —— 由 hellgateChoicePending 驱动）
 *  - EVE_200 回想 / EVE_220 LEVEL4 对话（CS_EVENT_200/220 实证，hellRecall 链驱动）
 *  - EVE_080 LEVEL3+ 超醉胜利（CS_EVENT_080_00 实证）
 *  - EVE_GoddessFragment 呕吐之吻胜利碎片吐出（CS_EVENT_GoddessFragment_00 实证）
 *  - EVE_CHALLENGE_000 L5 首战干杯 / EVE_CHALLENGE_100 第 99 胜（CS 注释实证）
 * 结局链（结局事件即终点演出，按分流播放）：
 *  - END02/END03 开门脱出（CS_EVENT_END02/03 实证）/ END05 摔死 / END06 自灭 / END07 三联画
 *  - END08 回想崩溃 / END09 封闭地狱 / END10 继续地狱（CS_EVENT_END08/09/10 实证）
 */
export function eventsForTransition(ctx: EventTriggerContext): string[] {
  const ids: string[] = [];
  const enter = (phase: string) => ctx.prevPhase !== phase && ctx.nextPhase === phase;
  const keys = ctx.keyItems ?? [];
  const gained = ctx.keysGained ?? [];

  // 首次启动开场（原作：new game → 探索入店 → 开场白 → 第一战）
  if (ctx.firstLaunch && !ctx.played('EVE_000')) {
    ids.push('EVE_000');
  }

  // ---- 钥匙契约事件（原作 CS_EVENT_030/050：GetKey 台本後の会話 —— 实证·高置信） ----
  if (gained.includes('DA_KeyItem_Silver') && !ctx.played('EVE_030')) ids.push('EVE_030');
  if (gained.includes('DA_KeyItem_Gold') && !ctx.played('EVE_050')) ids.push('EVE_050');

  // ---- 战斗开场演出（LevelAdvanced 首战冒头 —— CS_EVENT_040_01/070_01/220_01 实证·高置信） ----
  if (ctx.levelAdvanced && enter('playDrinkToBoard')) {
    if (ctx.levelIndex === 1 && !ctx.played('EVE_040')) ids.push('EVE_040');
    if (ctx.levelIndex === 2) {
      if (!ctx.played('EVE_060')) ids.push('EVE_060');
      if (!ctx.played('EVE_070')) ids.push('EVE_070');
    }
    if (ctx.levelIndex === 3 && !ctx.played('EVE_220')) ids.push('EVE_220');
    if (ctx.levelIndex === 4 && !ctx.played('EVE_CHALLENGE_000')) ids.push('EVE_CHALLENGE_000');
  }

  // ---- 胜利结算系（continueOrLeave 出现瞬间） ----
  if (enter('continueOrLeave')) {
    // 碎片吐出最先播（CS_EVENT_GoddessFragment_00 实证：「ほかの勝利イベントより前」）
    if (ctx.fragmentJustSpat && !ctx.played('EVE_GoddessFragment')) ids.push('EVE_GoddessFragment');
    if (!ctx.played('EVE_010')) ids.push('EVE_010');
    if (ctx.levelIndex === 2 && ctx.levelWinCount >= 3 && !ctx.played('EVE_110')) ids.push('EVE_110');
    if (ctx.levelIndex === 3 && ctx.levelWinCount >= 3 && !ctx.played('EVE_230')) ids.push('EVE_230');
    // EVE_080 超醉胜利（原作在胜利台本内替换普通台词 —— 本移植作为追加事件，推断·中置信）
    if ((ctx.overkillWins ?? 0) > 0 && ctx.levelIndex >= 2 && !ctx.played('EVE_080')) ids.push('EVE_080');
  }
  // L5 第 99 胜不进 continueOrLeave 而直达 victory，CHALLENGE_100 在 victory 段处理（见下）

  // ---- 地狱之门 / 回想链（选择支驱动，实证） ----
  if (ctx.hellgateChoicePending) ids.push('EVE_120'); // 门分支是选择链本体，可重复触发（原作实证「話しかけるたびにここへ来る」）
  if (ctx.hellRecallPending) {
    ids.push('EVE_200'); // 回想链可重复（同地狱之门 —— 选择支驱动，非一次性演出）
  }

  // ---- 一夜情线（CS_EVENT_090_00/01 + CS_EVENT_100_00 + CS_Search_FamRoomMemo/Exit/Door 实证链） ----
  // 非一次性：每次入房/每个翌晨都播（原作 @RunScript 无 once 语义 —— 与 EVE_120 同口径，实证）。
  // 顺序（CS_EVENT_090_00 实证脚本顺序）：当夜 000~020 三句 →（首次）035 色欲解放 → 翌晨自动 memo（UI 层）
  // → 内扉出房 → 晨谈 040~060。第 3 次入房由 lussuriaJustReached 接 EVE_100 结局演出（鎖絵四连）。
  if (ctx.oneNightJustNow) {
    ids.push('EVE_090_NIGHT');
    if (ctx.lustSoulJustLiberated) ids.push('EVE_090_LUST');
  }
  if (ctx.morningTalkPending) {
    ids.push('EVE_090_MORNING'); // CS_EVENT_090_01 实证（EVE_090_040~060）
  }
  // LUSSURIA 结局演出：T_ENDING_010 映射在下方 endingId 分支被特判（见下）——
  // 此处只负责把 EVE_100 排在结局 id 映射之前（原作实证：漫画未闭即入 CS_EVENT_100_00）。
  if (ctx.lussuriaJustReached && !ids.includes('EVE_100')) ids.push('EVE_100');

  // ---- 结局事件（按结局 id 精确分流 —— 取代旧版统一 EVE_END02 低置信映射） ----
  if (ctx.endingId) {
    const endingEvent: Record<string, string> = {
      T_ENDING_000: 'EVE_020',   // END_000 永劫沉沦（平手 —— CS_EVENT_020_00 用 EVE_END01 台词，最接近的死亡演出）
      T_ENDING_010: 'EVE_020',   // END_010/败北（原作残机尽败北为 CS_EVENT_020_00 —— 实证。EVE_020 事件即该台本）
      T_ENDING_040: 'EVE_END05',   // END_040 DARLING DIED（实证）
      T_ENDING_050: 'EVE_END06',     // END_050 SELF-POLLUTION（实证）
      T_ENDING_060: 'EVE_END07',  // END_060 PANDORA（实证 —— END07 正统链已接通：吧台画 FEMMEART_03 确认 OK → reachPandoraEnding）
      T_ENDING_020: 'EVE_END02',     // END_020 RIVEDER LE STELLE（实证）
      T_ENDING_030: 'EVE_END03',     // END_030 COCYTUS（实证）
      T_ENDING_070: 'EVE_END08',     // END_070 BEHOLD, HELL IS WITHIN YOU（实证）
      T_ENDING_080: 'EVE_END09',     // END_080 GODDESS REGAINED（实证）
      T_ENDING_090: 'EVE_END10',     // END_090 PARADISE LOST（实证；StaffRoll+EPILOGUE 链由 UI 接续）
      T_ENDING_100: 'EVE_CHALLENGE_100', // END_100 A TOAST TO HELL（实证）
    };
    const ev = endingEvent[ctx.endingId];
    // END_010 LUSSURIA 特判（2026-12-12 一夜情线接通）：lussuriaJustReached 时
    // EVE_100 已在一夜情分支排队（原作实证演出链），跳过此处通用 T_ENDING_010 → EVE_020 败北映射。
    // 占位冲突如实标注：移植原型 a18_endingLose 同为 T_ENDING_010（普通败北），
    // 而原作 T_ENDING_010 即 LUSSURIA（CS_EVENT_100_00 @ShowEnding ASSET(T_ENDING_010) 实证）——
    // 普通败北解锁该 id 为 a18 占位口径的既有行为，本特判只修正演出分流，不改结局 id 归属。
    const isLussuriaPresentation = ctx.endingId === 'T_ENDING_010' && ctx.lussuriaJustReached;
    if (ev && !ctx.played(ev) && !isLussuriaPresentation) ids.push(ev);
    // END10 实证顺序（CS_EVENT_END10_00）：EVE_END10 → StaffRoll → EPILOGUE。
    // EPILOGUE 为独立事件（管道拆分 —— 线性合并会破坏实证顺序），职员表为合成事件。
    if (ctx.endingId === 'T_ENDING_090') {
      if (!ctx.played('EVE_STAFFROLL')) ids.push('EVE_STAFFROLL');
      if (!ctx.played('EVE_EPILOGUE')) ids.push('EVE_EPILOGUE'); // EPILOGUE_000 系实证（CS_EVENT_END10_00）
    }
    if (ctx.endingId === 'T_ENDING_100' && !ctx.played('EVE_EPILOGUE_CHALLENGE')) {
      ids.push('EVE_EPILOGUE_CHALLENGE'); // EPILOGUE_010 系实证（CS_EVENT_CHALLENGE_100_00 無音 BGM C088）
    }
    // END03 分流：开门脱出且集齐诅咒之魂时 END03 替代 END02（实证 IF HasEscapeSpecialSoul）
    // —— 引擎层 reachEnding 已直接写 T_ENDING_030，此处无需特判。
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
