// spec §6.5 探索模式（Search Mode）2D 适配 —— 纯函数引擎层，与 Swift E2SearchEngine 1:1 镜像。
//
// 证据链（凡推断必标注，置信度见各注释）：
//  - 交互点 14 个（extracted/parsed_data/.../Gameplay/MainGame/InteractPoint/ 实测）
//  - 钥匙获取演出：CS_Search_GetKey_Silver/Gold（祈祷→饮酒→吐血→钥匙揭示→item-get→EVE_030）
//  - 灵魂契约：CS_Search_AcquireSoul（白银/黄金钥匙魂走自己的 GetKey 台本，
//    其余 DefaultSoulAcquireScript —— CS 注释可证实）
//  - 灵魂出现：AppearCondition + FixedSpotCandidates（数据已证实：
//    白银/黄金钥匙魂固定 WallMirror，Ice01 固定 ToiletMirror，Lose 出现）
//  - 楼梯摔死 END05：CS_Search_DoorToBar 注释（超醉败北后回吧台抽选，未到达 50%/到达后 5%，
//    「確率はゲームルール」但数值未在解析数据中检索到 —— 按注释实现并标注为低置信）
//  - 探索次数：DA_MainGameRule MaxSearchAvailableCount=4（数据已证实）；
//    消耗点除明文「使わない」外均为推断（assumptions.searchCost*）
//  - 存档续玩：CanResumeSearch/ResumeSearchMode —— 探索状态在 EngineState 内，随 E2SaveStore 持久

import { ASSUMPTIONS, type Assumptions } from './assumptions';
import { soulByAsset, souls } from './data';
import type { EngineState, RandomFn, SearchScene, SearchState, SoulSpot } from './types';
import {
  applySoulContract,
  advanceToNextBattle,
  clampRoll,
  newBattle,
  pickWeighted,
  soulAvailable,
  soulCapacityForLevel,
} from './engine';

// ---------- 交互点目录（2D 适配：3 场景页；交互点 id 沿用原作枚举名） ----------

export type InteractPointKind =
  | 'door'       // 场景切换/回吧台（触发战斗）
  | 'soulMirror' // 镜子：固定灵魂出现点
  | 'keyDisplay' // 已持有钥匙的展示台（调查显示 item-get 信息，不消耗次数 —— CS 明文）
  | 'bookshelf'  // 书堆：TIPS 教程列表
  | 'painting'   // 挂画收集（三联画顺序解锁 —— CS_Search_Painting_* 明文）
  | 'rabbit'     // 兔子彩蛋（+50 硬币+memo，TROPHY_32 —— CS_Search_Rabbit 明文）
  | 'stool'      // 凳子：坐下面谈（胜负选择 —— CS_Serach_ConfirmFinishSearch/FamTalk_Normal）
  | 'famroom'    // 梵房间系列（memo/documents 纵贯线外，占位调查文本）
  | 'flavor';    // 氛围调查点（后门/画框等，小文本）

export type InteractPointDef = {
  id: string;
  scene: SearchScene;
  kind: InteractPointKind;
  label: string;
  /** 探索次数消耗（0/1；assumptions.searchCostFreePoints 覆盖为 0） */
  cost: number;
  /** 画收集：三联画顺序（数据可证实 RefreshPaintingDisplays 顺序解锁） */
  paintingId?: 'FamRoomPainting' | 'ToiletPainting' | 'BarPainting';
  /** 钥匙展示点对应的钥匙资产（DA_KeyItem_*） */
  keyItemAsset?: string;
};

/** 原作 14 交互点的 2D 适配目录（场景归属按原命名推断·高置信；
 *  BackDoor/WallMirror 等具体道具位置为 2D 构图决策） */
export const interactPoints: InteractPointDef[] = [
  // --- 吧台区 ---
  { id: 'Stool', scene: 'bar', kind: 'stool', label: '吧台凳', cost: 0 },
  { id: 'Bookshelf', scene: 'bar', kind: 'bookshelf', label: '桌上的书堆', cost: 1 },
  { id: 'PaintingBar', scene: 'bar', kind: 'painting', label: '铠甲旁的挂画', cost: 0, paintingId: 'BarPainting' },
  { id: 'KeyItemSilver', scene: 'bar', kind: 'keyDisplay', label: '桌上的白银钥匙', cost: 0, keyItemAsset: 'DA_KeyItem_Silver' },
  { id: 'KeyItemGold', scene: 'bar', kind: 'keyDisplay', label: '桌上的黄金钥匙', cost: 0, keyItemAsset: 'DA_KeyItem_Gold' },
  { id: 'KeyItemGoddessFragment', scene: 'bar', kind: 'keyDisplay', label: '台座上的女神碎片', cost: 0, keyItemAsset: 'DA_KeyItem_GoddessFragment' },
  { id: 'WallMirror', scene: 'bar', kind: 'soulMirror', label: '墙上的镜子', cost: 1 },
  { id: 'BackDoor', scene: 'bar', kind: 'flavor', label: '后门', cost: 1 },
  { id: 'BarCounterDoor', scene: 'bar', kind: 'flavor', label: '吧台内侧的门', cost: 1 },
  { id: 'DoorToToilet', scene: 'bar', kind: 'door', label: '去厕所', cost: 0 },
  // --- 厕所走廊 ---
  { id: 'PaintingToilet', scene: 'toilet', kind: 'painting', label: '厕所的挂画', cost: 0, paintingId: 'ToiletPainting' },
  { id: 'ToiletMirror', scene: 'toilet', kind: 'soulMirror', label: '厕所的镜子', cost: 1 },
  { id: 'ToiletDoor', scene: 'toilet', kind: 'flavor', label: '厕所隔间门', cost: 1 },
  { id: 'Rabbit', scene: 'toilet', kind: 'rabbit', label: '角落的兔子', cost: 0 },
  { id: 'DoorToBar', scene: 'toilet', kind: 'door', label: '回吧台', cost: 0 },
  // --- 梵房间 ---
  { id: 'FamRoomDocuments', scene: 'famRoom', kind: 'famroom', label: '梵的资料', cost: 1 },
  { id: 'FamRoomMemo', scene: 'famRoom', kind: 'famroom', label: '梵的备忘', cost: 1 },
  { id: 'PaintingFamRoom', scene: 'famRoom', kind: 'painting', label: '梵房间的挂画', cost: 0, paintingId: 'FamRoomPainting' },
  { id: 'FamRoomExit', scene: 'famRoom', kind: 'door', label: '离开梵房间', cost: 0 },
];

export const interactPointById = new Map(interactPoints.map((p) => [p.id, p]));

/** 钥匙展示点的可见性（CS 明文：「持っていて置き場所に見えているときだけ調べられる」，
 *  BCS_SearchModeSubsystem::RefreshKeyItemDisplays —— 持有后实体化在场景中供查看） */
function keyDisplayVisible(point: InteractPointDef, state: EngineState): boolean {
  return point.keyItemAsset !== undefined && state.keyItems.includes(point.keyItemAsset);
}

/** 三联画顺序解锁（CS_Search_Painting_* 明文：
 *  部屋の絵を見るまではトイレの絵が出ない / トイレの絵画を見るまではバーの絵が出ない） */
export function paintingVisible(point: InteractPointDef, state: EngineState): boolean {
  if (!point.paintingId) return false;
  const seen = state.searchMeta.paintingsSeen;
  if (point.paintingId === 'FamRoomPainting') return true;
  if (point.paintingId === 'ToiletPainting') return seen.includes('FamRoomPainting');
  return seen.includes('ToiletPainting'); // BarPainting
}

/** 交互点当前可见性（探索中才有点；画/钥匙展示按链与持有过滤） */
export function pointVisible(point: InteractPointDef, state: EngineState): boolean {
  if (!state.search) return false;
  if (point.scene !== state.search.scene) return false;
  if (point.kind === 'keyDisplay') return keyDisplayVisible(point, state);
  if (point.kind === 'painting') return paintingVisible(point, state);
  return true;
}

/** 探索次数是否足够消费该点（cost 0 永远可用；次数尽时收费点变灰 —— 任务约束） */
export function pointEnabled(point: InteractPointDef, state: EngineState, asm: Assumptions = ASSUMPTIONS): boolean {
  if (!state.search) return false;
  const cost = effectiveCost(point, asm);
  return cost === 0 || state.search.actionsLeft >= cost;
}

function effectiveCost(point: InteractPointDef, asm: Assumptions): number {
  if (asm.searchCostFreePoints.includes(point.id)) return 0;
  return point.cost > 0 ? asm.searchCostInspect : 0;
}

// ---------- 灵魂出现（spec §6 AppearCondition + FixedSpotCandidates） ----------

/** 氛围随机点（2D 适配决策：非固定灵魂的落点候选；FixedSpotCandidates 为空的灵魂在此随机分布） */
const ambientSpots: { spotId: string; scene: SearchScene }[] = [
  { spotId: 'BarCounter', scene: 'bar' },
  { spotId: 'BarShelf', scene: 'bar' },
  { spotId: 'BarCorner', scene: 'bar' },
  { spotId: 'ToiletSink', scene: 'toilet' },
  { spotId: 'ToiletStall', scene: 'toilet' },
  { spotId: 'FamRoomDesk', scene: 'famRoom' },
];

/** 固定点场景归属（WallMirror 在吧台 —— 原作吧台墙上的镜；ToiletMirror 在厕所。枚举名直推·高置信） */
const fixedSpotScene: Record<string, SearchScene> = {
  WallMirror: 'bar',
  ToiletMirror: 'toilet',
};

/**
 * 生成本次探索的灵魂落点。
 * 规则（推断·中置信 —— 出现机制本体在 native SearchModeSubsystem，无字节码证据）：
 *  - 资格过滤沿用 soulAvailable（等级/胜场/前置/特殊酒，数据已证实的条件字段）
 *  - appearOn：null=两侧都出现（推断），Win/Lose 匹配本次探索来源（Ice01 Lose+ToiletMirror 数据互证）
 *  - 固定点灵魂：FixedSpotCandidates 非空 → 必落在第一个候选点（bGuaranteedWhenAvailable 数据语义对齐）
 *  - 其余灵魂：随机填满 asm.searchRandomSoulCount 个氛围点（去重），drawWeight 加权
 */
export function rollSoulSpots(state: EngineState, outcome: 'Win' | 'Lose', random: RandomFn, asm: Assumptions = ASSUMPTIONS): SoulSpot[] {
  const eligible = souls.filter((s) => soulAvailable(s.asset, state)
    && (s.appearOn === null || s.appearOn === outcome));
  const spots: SoulSpot[] = [];

  // 固定点优先（白银/黄金钥匙魂 WallMirror，Ice01 ToiletMirror —— 数据已证实）
  for (const soul of eligible.filter((s) => s.fixedSpotCandidates.length > 0)) {
    const spotId = soul.fixedSpotCandidates[0];
    spots.push({
      soulAsset: soul.asset,
      spotId,
      scene: fixedSpotScene[spotId] ?? (outcome === 'Win' ? 'bar' : 'toilet'),
      fixed: true,
    });
  }

  // 随机氛围点（去重落点，数量上限 asm.searchRandomSoulCount —— 推断·低置信）
  const pool = eligible.filter((s) => s.fixedSpotCandidates.length === 0)
    .map((s) => ({ asset: s.asset, weight: Math.max(1, s.drawWeight ?? asm.a15_soulDefaultWeight) }));
  const freeAmbient = [...ambientSpots];
  let rest = [...pool];
  while (spots.filter((s) => !s.fixed).length < asm.searchRandomSoulCount && rest.length > 0 && freeAmbient.length > 0) {
    const picked = pickWeighted(rest, random);
    rest = rest.filter((p) => p.asset !== picked.asset);
    const spotIndex = Math.floor(clampRoll(random) * freeAmbient.length);
    const spot = freeAmbient.splice(Math.min(spotIndex, freeAmbient.length - 1), 1)[0];
    spots.push({ soulAsset: picked.asset, spotId: spot.spotId, scene: spot.scene, fixed: false });
  }
  return spots;
}

// ---------- 进入探索 ----------

/**
 * 进入探索模式（CS_Search_StartFromWin/Lose 对应）。
 *  - 胜利：出生在吧台区（WarpPlayer AfterInteractGlass/默认位置证据）
 *  - 败北：出生在厕所侧（WarpPlayer Point=Lose 数据可证实）
 *  - 次数重置为 MaxSearchAvailableCount=4（恢复语义推断·中置信，见 assumptions.searchMaxActions）
 */
export function enterSearch(state: EngineState, outcome: 'Win' | 'Lose', random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  const search: SearchState = {
    scene: outcome === 'Win' ? 'bar' : 'toilet',
    outcome,
    actionsLeft: asm.searchMaxActions,
    soulSpots: rollSoulSpots(state, outcome, random, asm),
    sessionViewedPoints: [],
    rabbitFound: false,
    stool: { seated: false, barDrinkUsed: false },
  };
  return {
    ...state,
    phase: 'exploring',
    search,
    searchMeta: { ...state.searchMeta, searchSessions: state.searchMeta.searchSessions + 1 },
    log: [...state.log, outcome === 'Win' ? '胜利后探索开始（吧台区）' : '败北后探索开始（厕所侧）'],
  };
}

// ---------- 场景导航（自由移动，门不消耗次数 —— 推断，见 assumptions） ----------

/** 场景切换（去厕所/回吧台区漫游/进梵房间）。回吧台「发起战斗」走 useDoorToBar，与此不同 */
export function moveToScene(state: EngineState, scene: SearchScene): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  return {
    ...state,
    search: { ...state.search, scene, stool: { ...state.search.stool, seated: false } },
    log: [...state.log, `移动：${scene === 'bar' ? '吧台区' : scene === 'toilet' ? '厕所走廊' : '梵房间'}`],
  };
}

// ---------- 消费探索次数 ----------

function consumeActions(state: EngineState, count: number): EngineState {
  if (!state.search || count <= 0) return state;
  return { ...state, search: { ...state.search, actionsLeft: Math.max(0, state.search.actionsLeft - count) } };
}

// ---------- 交互结果类型（UI 演出驱动依据；引擎状态之外的演出载荷） ----------

export type InteractResult = {
  state: EngineState;
  /** 演出/界面提示（UI 层消费）： item-get 钥匙信息 / tips / painting 回想 / rabbit memo / flavor 文本 */
  presentation:
    | { type: 'none' }
    | { type: 'itemGet'; keyItemAsset: string; titleKey: string; textKey: string }
    | { type: 'tips' }
    | { type: 'painting'; paintingId: string; memoryEventId: string; tipId: string }
    | { type: 'rabbit'; coins: number; memoKey: string }
    | { type: 'flavor'; text: string }
    | { type: 'soulOffer'; soulAsset: string }
    | { type: 'stoolChoice' };
};

/** 钥匙展示点的 item-get 数据（CS_Search_KeyItem_* 明文：Title/Text 为 Text_Item 表 SYS_00KEY 键） */
const keyDisplayInfo: Record<string, { titleKey: string; textKey: string }> = {
  DA_KeyItem_Silver: { titleKey: 'SYS_00KEY_01_00', textKey: 'SYS_00KEY_01_01' },
  DA_KeyItem_Gold: { titleKey: 'SYS_00KEY_02_00', textKey: 'SYS_00KEY_02_01' },
  DA_KeyItem_GoddessFragment: { titleKey: 'SYS_00KEY_03_00', textKey: 'SYS_00KEY_03_01' },
};

/** 三联画回想事件与 TIPS memo 映射（CS_Search_Painting_* 明文） */
const paintingInfo: Record<string, { memoryEventId: string; tipId: string }> = {
  FamRoomPainting: { memoryEventId: 'PAST_000', tipId: 'PaintingMemo01' },
  ToiletPainting: { memoryEventId: 'PAST_010', tipId: 'PaintingMemo02' },
  BarPainting: { memoryEventId: 'PAST_020', tipId: 'PaintingMemo03' },
};

/**
 * 调查交互点（通用入口；门/凳子/灵魂走专用函数）。
 * 返回 InteractResult —— 引擎状态 + UI 演出载荷。不可交互（不可见/次数不足）返回原状态+none。
 */
export function inspectPoint(state: EngineState, pointId: string, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): InteractResult {
  const point = interactPointById.get(pointId);
  if (!point || state.phase !== 'exploring' || !state.search) return { state, presentation: { type: 'none' } };
  if (!pointVisible(point, state) || !pointEnabled(point, state, asm)) return { state, presentation: { type: 'none' } };
  const cost = effectiveCost(point, asm);
  const noop: InteractResult = { state, presentation: { type: 'none' } };

  switch (point.kind) {
    case 'keyDisplay': {
      // CS_Search_KeyItem_* 明文：调查显示名称+说明（item-get 画面同款），OK 返回，不消耗次数
      const info = keyDisplayInfo[point.keyItemAsset ?? ''];
      if (!info) return noop;
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, `查看钥匙：${point.label}`] },
        presentation: { type: 'itemGet', keyItemAsset: point.keyItemAsset!, titleKey: info.titleKey, textKey: info.textKey },
      };
    }
    case 'bookshelf': {
      // CS_Search_Tips：打开 TIPS 列表（ShowTipsList）+ 翻书音
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, '打开桌上的书堆（TIPS 列表）'] },
        presentation: { type: 'tips' },
      };
    }
    case 'painting': {
      // CS_Search_Painting_* 明文：回想（PAST_xxx）+ MarkPaintingSeen + MarkTipAcquired；
      // 任意次数重复看不消耗（2026-11-11 ユーザー決定 —— CS 明文）
      const info = paintingInfo[point.paintingId ?? ''];
      if (!info) return noop;
      const seen = state.searchMeta.paintingsSeen;
      const alreadySeen = seen.includes(point.paintingId!);
      let meta = state.searchMeta;
      let endings = state.unlockedEndings;
      let extraLog: string[] = [];
      if (!alreadySeen) {
        const paintingsSeen = [...seen, point.paintingId!];
        meta = { ...meta, paintingsSeen };
        // END_060 PANDORA'S BOX —— ⚠️ 原创替代方案（END07 回想链未实现前的过渡），不假装是还原：
        // 正统链（CS 实证）为 END07_00 CS_Search_FamRoomDocuments「読む」（梵房间资料阅读前置）
        // → END07_01 CS_Search_Painting_Bar 絵画 3 枚目 OK → T_ENDING_060。
        // 本移植无资料阅读回想链，暂以「三枚目看完」直接触发（链简化标注 —— 触发终点正确、前置缺失）。
        // 后续：实现 FamRoomDocuments 回想链后改为正统触发（列入 docs/剧情事件侦察.md §6.2）。
        const allSeen = ['FamRoomPainting', 'ToiletPainting', 'BarPainting'].every((p) => paintingsSeen.includes(p));
        if (allSeen && !endings.includes(asm.endingPandora)) {
          endings = [...endings, asm.endingPandora];
          extraLog = ['三联画集齐：END_060 PANDORA\'S BOX 解锁'];
        }
      }
      const next = consumeActions({ ...state, searchMeta: meta, unlockedEndings: endings }, cost);
      return {
        state: { ...next, log: [...next.log, `凝视挂画：回想 ${info.memoryEventId}`, ...extraLog] },
        presentation: { type: 'painting', paintingId: point.paintingId!, memoryEventId: info.memoryEventId, tipId: info.tipId },
      };
    }
    case 'rabbit': {
      // CS_Search_Rabbit 明文：+50 硬币 + memo（SYS_BAR_DISCOVERYUSAGI）+ TROPHY_32；
      // 探索次数不消耗；发现记录存档（本次探索内防重 —— 一周目一只的完整语义未还原，标注）
      if (state.search.rabbitFound) return noop;
      const next = consumeActions(state, cost);
      const withCoins: EngineState = {
        ...next,
        coins: next.coins + 50,
        search: next.search ? { ...next.search, rabbitFound: true } : next.search,
        searchMeta: { ...next.searchMeta, rabbitTotalFound: next.searchMeta.rabbitTotalFound + 1 },
        log: [...next.log, '发现兔子！+50 硬币'],
      };
      return {
        state: withCoins,
        presentation: { type: 'rabbit', coins: 50, memoKey: 'SYS_BAR_DISCOVERYUSAGI' },
      };
    }
    case 'flavor': {
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, `调查：${point.label}`] },
        presentation: { type: 'flavor', text: flavorText(point.id) },
      };
    }
    case 'famroom': {
      // 梵房间资料/备忘：纵贯线外（END07 回想链未实现）——占位调查文本，标注
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, `调查：${point.label}（梵房间回想链未实现，占位）`] },
        presentation: { type: 'flavor', text: '梵私人的物品。现在还不是翻看的时候。（END07 未实现）' },
      };
    }
    default:
      return noop;
  }
}

function flavorText(pointId: string): string {
  const table: Record<string, string> = {
    BackDoor: '通往后巷的门。锁得很牢，门缝里渗进一丝冷风。',
    BarCounterDoor: '吧台内侧的小门。梵不在的时候紧紧关着。',
    ToiletDoor: '厕所的隔间门。里面很安静。',
  };
  return table[pointId] ?? '……没什么特别的。';
}

// ---------- 灵魂交互与契约（CS_Search_InteractSoul/AcquireSoul/GetKey_*） ----------

/** 当前场景中的灵魂落点列表（UI 渲染依据） */
export function soulsInScene(state: EngineState, scene: SearchScene): SoulSpot[] {
  return state.search?.soulSpots.filter((s) => s.scene === scene) ?? [];
}

/**
 * 调查灵魂（InteractSoul 对应：魂のセリフ → 選択肢「契約する / やめる」）。
 * 返回 soulOffer 演出载荷 —— UI 显示灵魂描述与 Accept/Reject 两键。
 * 不消耗次数（推断·低置信：灵魂交互是核心经济行为，CS 无消耗记载）。
 */
export function interactSoul(state: EngineState, soulAsset: string): InteractResult {
  if (state.phase !== 'exploring' || !state.search) return { state, presentation: { type: 'none' } };
  if (!state.search.soulSpots.some((s) => s.soulAsset === soulAsset)) return { state, presentation: { type: 'none' } };
  return { state, presentation: { type: 'soulOffer', soulAsset } };
}

/**
 * 契约灵魂（AcquireSoul 对应；祈祷→饮酒演出为 UI 层，钥匙魂走 GetKey 台本）。
 * 引擎层：校验硬币 → applySoulContract 共用效果 → 落点移除。
 * 钥匙魂（白银/黄金）AcquireEffect.GrantKeyItems 即得钥匙（数据已证实），
 * 随后钥匙实体化在桌上展示点（RefreshKeyItemDisplays 语义 —— keyDisplay 可见性自动满足）。
 */
export function contractSoulInSearch(state: EngineState, soulAsset: string): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  const spot = state.search.soulSpots.find((s) => s.soulAsset === soulAsset);
  const soul = soulByAsset.get(soulAsset);
  if (!spot || !soul || state.coins < soul.requiredCoin) return state;
  // reverse §25 灵魂容量（等级表 SoulCapacity 数据已证实）：持有数达容量不可再契约（推断·中置信消费点）
  if (state.ownedSouls.length >= soulCapacityForLevel(state.playerLevel)) {
    return { ...state, log: [...state.log, `灵魂容量已满（${soulCapacityForLevel(state.playerLevel)}），无法契约`] };
  }
  const contracted = applySoulContract(state, soulAsset);
  return {
    ...contracted,
    search: contracted.search
      ? { ...contracted.search, soulSpots: contracted.search.soulSpots.filter((s) => s.soulAsset !== soulAsset) }
      : contracted.search,
    log: [...contracted.log, soul.acquireScript?.includes('GetKey')
      ? `钥匙魂契约完成：${soul.name}（GetKey 演出 —— 祈祷/饮酒/吐血/钥匙揭示）`
      : `灵魂契约完成：${soul.name}`],
  };
}

// ---------- 凳子（CS_Serach_ConfirmFinishSearch → FamTalk_Normal 适配） ----------

/** 坐上凳子：进入胜负选择（「勝負する / 探索を続ける」两键；一杯つきあってよ 纵贯线外不实现） */
export function sitOnStool(state: EngineState): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  return {
    ...state,
    search: { ...state.search, stool: { ...state.search.stool, seated: true } },
    log: [...state.log, '在吧台凳上坐下。梵看了过来。'],
  };
}

/** 凳子选择：继续探索（离开凳子） */
export function stoolContinueSearch(state: EngineState): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  return {
    ...state,
    search: { ...state.search, stool: { ...state.search.stool, seated: false } },
    log: [...state.log, '起身继续探索'],
  };
}

/**
 * 凳子选择：勝負する（StartMainGame）—— 发起下一场战斗。
 *  - 胜利探索：advanceToNextBattle 关卡推进（与原灵魂酒吧 leaveSoulBar 同一晋级逻辑，数据已证实）
 *  - 败北探索：同关同轮再战（梵保留 trunc×0.1 —— spec §2.9 DecreseFamAlcohol）
 * 战斗开始即退出探索（search=null）。
 */
export function stoolStartBattle(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  const outcome = state.search.outcome;
  // EVE_120 地狱之门拦截（CS_EVENT_120_00 实证：GameLevel == 3 && 鍵 2 つ → スツール会話分岐）。
  // 条件：LEVEL3(levelIndex 2) 且双钥在手（胜场达标后归还 —— KeyItemsReturnedOnWin 数据链）。
  // 每次坐凳发起胜负都拦截（原作 CS 实证：「鍵を持っている間は話しかけるたびにここへ来る」）。
  // 结局达成后的可见性微调（原作 EndingReachedThisRun）依赖周目边界，本移植无周目概念 ——
  // 不做抑制，保证 END_020→END_030 等顺序收集可达（标注：重复触发略多于原作·中置信）。
  if (outcome === 'Win' && state.levelIndex === 2
    && state.keyItems.includes(asm.keyItemSilver) && state.keyItems.includes(asm.keyItemGold)) {
    return {
      ...state,
      hellgateChoicePending: true,
      search: state.search ? { ...state.search, stool: { ...state.search.stool, seated: false } } : state.search,
      log: [...state.log, '梵欲言又止地看着你——地狱之门的选择摆在面前（EVE_120 实证链）'],
    };
  }
  const base: EngineState = { ...state, search: null };
  if (outcome === 'Win') {
    const next = advanceToNextBattle(base, random, asm);
    return { ...next, log: [...next.log, '（探索结束：从凳子发起胜负）'] };
  }
  // 败北再战：spec §2.9 梵保留 trunc×0.1
  const carried = Math.trunc(state.bartenderAlcohol * 0.1);
  const next = retryBattle(base, carried, random, asm);
  return { ...next, lastBattleLost: false, log: [...next.log, '（探索结束：败北再战）'] };
}

/** 内部：再战开局（与 engine.retryAfterDefeat 同语义，但从探索路径调用）。
 *  实现注：engine.openBattle 是私有函数，且其钥匙没收逻辑依赖 levelChanged ——
 *  同关重战不该触发没收。因此用 newBattle 重建桌面/骰子，再继承跨场进度字段（标注·实现补充）。 */
function retryBattle(state: EngineState, carriedAlcohol: number, random: RandomFn, asm: Assumptions): EngineState {
  return newBattleShim(state.levelIndex, state.roundIndex, state, random, asm, carriedAlcohol);
}

function newBattleShim(levelIndex: number, roundIndex: number, prev: EngineState, random: RandomFn, asm: Assumptions, carried: number): EngineState {
  const fresh = newBattle(levelIndex, roundIndex, prev.difficulty, random, asm);
  return {
    ...fresh,
    // 继承跨场进度（与 openBattle 一致）
    coins: prev.coins,
    unlockedDrinks: prev.unlockedDrinks,
    skillRankUps: prev.skillRankUps,
    ownedSouls: prev.ownedSouls,
    keyItems: prev.keyItems,
    confiscatedKeys: prev.confiscatedKeys,
    levelWinCount: prev.levelWinCount,
    hand: prev.hand,
    unlockedEndings: prev.unlockedEndings,
    searchMeta: prev.searchMeta,
    bartenderAlcohol: carried,
    playerLimitBase: prev.playerLimitBase,
    hellRecallPending: prev.hellRecallPending,
    fateChoicePending: prev.fateChoicePending,
    log: [...fresh.log, `败北再战：梵保留 ${carried} 醉意（trunc ×0.1）`],
  };
}

// ---------- 吧台门（CS_Search_DoorToBar；END05 楼梯摔死） ----------

/**
 * 回吧台（厕所走廊的「回吧台」门 —— CS_Search_DoorToBar 适配）。
 *  - 通常：消 1 次数（推断）→ 直接入座进入胜负选择（StartMainGame 前的 ConfirmFinishSearch 语义合并）
 *  - 败北超醉探索（END05 抽选资格）：上楼梯抽摔死 —— 未到達 50% / 到達後 5%（注释实现·低置信）
 *    抽中 → END05 解锁 + gameOver（不再返回战斗 —— CS 明文「戻らない」）
 */
export function useDoorToBar(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  if (state.search.scene !== 'toilet') return state;

  // END05 楼梯摔死抽选（CS_Search_DoorToBar 注释：
  // 「プレイヤーがオーバーキル負けしたとき、階段で転倒死する（END_040。未到達は 50%、到達後は 5%。確率はゲームルール）」
  // —— 游戏规则数据资产中未检索到数值字段，按注释数值实现并标注低置信）
  if (state.search.outcome === 'Lose' && state.lastDefeatWasOverkill) {
    const reachedBefore = state.unlockedEndings.includes(asm.endingTripDeath);
    const rate = reachedBefore ? asm.tripDeathRateAfter : asm.tripDeathRateFirst;
    if (clampRoll(random) < rate) {
      // reverse §21 LP 消费场景（推断·低置信，asm.lpSavesFromTripDeath）：摔死免死 ——
      // 残机 >0 时扣 1 LP 免除摔死结局，正常回吧台（native 消费点未证实；DecreaseLP 无脑减 1 实证）。
      if (asm.lpSavesFromTripDeath && state.lp > 0) {
        return {
          ...state,
          lp: state.lp - 1,
          search: { ...state.search, actionsLeft: Math.max(0, state.search.actionsLeft - 1) },
          log: [...state.log, `楼梯上一脚踏空——残机发动！（-1 LP，剩 ${state.lp - 1}）勉强稳住了身体`],
        };
      }
      const endings = reachedBefore ? state.unlockedEndings : [...state.unlockedEndings, asm.endingTripDeath];
      return {
        ...state,
        phase: 'gameOver',
        winner: 'goddess',
        search: null,
        lastBattleLost: true,
        unlockedEndings: endings,
        log: [...state.log, `楼梯上脚下一滑——END05 転倒死（抽选 ${Math.round(rate * 100)}% 命中）`],
      };
    }
  }

  // 通常路径：回吧台入座待胜负（不直接开战 —— 玩家仍可反悔继续探索）。
  // 次数消耗：推断·低置信定为 1（DoorToBar 不在 freePoints 表内，按探索消费点处理）。
  const next = consumeActions(state, asm.searchCostFreePoints.includes('DoorToBar') ? 0 : 1);
  return {
    ...next,
    search: next.search ? { ...next.search, scene: 'bar', stool: { ...next.search.stool, seated: true } } : next.search,
    log: [...next.log, '推开吧台的门回到座位'],
  };
}
