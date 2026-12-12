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
  | 'famroomDocuments' // 梵房间资料：「読む / やめる」→ END07_00 回想（CS_Search_FamRoomDocuments 实证）
  | 'famroomExit'      // 梵房间内扉：「バーに戻る / まだここにいる」（CS_Search_FamRoomExit 实证）
  | 'famroomDoor'      // 梵房间门（吧台侧）：闭门时三择「出来た / まだ / 部屋に入る」（CS_Search_FamRoomDoor 实证）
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
  // 梵房间门（吧台侧 —— CS_Search_FamRoomDoor 实证：探索点 ID BackRoomDoor）。
  // 仅 famInRoom（闭门）期间可见可用；开门即三择「出来た / まだ / 部屋に入る」。
  // 不耗探索次数（与房门系导航点同口径 —— 推断·低置信）。
  { id: 'FamRoomDoor', scene: 'bar', kind: 'famroomDoor', label: '梵房间的门', cost: 0 },
  // --- 厕所走廊 ---
  { id: 'PaintingToilet', scene: 'toilet', kind: 'painting', label: '厕所的挂画', cost: 0, paintingId: 'ToiletPainting' },
  { id: 'ToiletMirror', scene: 'toilet', kind: 'soulMirror', label: '厕所的镜子', cost: 1 },
  { id: 'ToiletDoor', scene: 'toilet', kind: 'flavor', label: '厕所隔间门', cost: 1 },
  { id: 'Rabbit', scene: 'toilet', kind: 'rabbit', label: '角落的兔子', cost: 0 },
  { id: 'DoorToBar', scene: 'toilet', kind: 'door', label: '回吧台', cost: 0 },
  // --- 梵房间 ---
  { id: 'FamRoomDocuments', scene: 'famRoom', kind: 'famroomDocuments', label: '梵的资料', cost: 1 },
  { id: 'PaintingFamRoom', scene: 'famRoom', kind: 'painting', label: '梵房间的挂画', cost: 0, paintingId: 'FamRoomPainting' },
  { id: 'FamRoomExit', scene: 'famRoom', kind: 'famroomExit', label: '离开梵房间', cost: 0 },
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
  // CS_EVENT_080_00 实证：梵闭门期间「次の探索ではスツールで話せない」——吧台凳隐藏
  if (point.kind === 'stool' && state.famInRoom) return false;
  // CS_Search_FamRoomDoor 实证：「扉が開くのはファムが部屋にこもっている間だけ」——仅闭门期间出现
  if (point.kind === 'famroomDoor') return state.famInRoom;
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
    famRoomDocumentsRead: false,
    morningAfterOneNight: false,
    famRoomMemoShown: false,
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

/** 场景切换（去厕所/回吧台区漫游/进梵房间）。回吧台「发起战斗」走 useDoorToBar，与此不同。
 *
 * 梵房间门禁（2026-12-12 一夜情线接通裁决 —— CS_EVENT_090_00 实证：
 * 「部屋の中を歩けるのはこの翌朝だけ（2026-11-06 ユーザー決定）」+ CS_EVENT_END07_00 系脚本
 * 均以一夜情翌晨为身处房间的前提）：
 *  - 只有一夜情翌晨（morningAfterOneNight）才身处梵房间 —— 自由导航不可进入；
 *    入房流程由 famRoomDoorChoice('enterRoom') 专属通道完成。
 *  - 翌晨态下不能自由导航出房间 —— 唯一的离开途径是内扉 FamRoomExit
 *    （CS_Search_FamRoomExit「バーに戻る / まだここにいる」实证）。
 *  ⚠️ 行为变更如实标注：END07 回想链（房间资料/房间挂画）此前在移植中可自由进出梵房间触发，
 *  本裁决后回到原作正统路径 —— 须经超醉胜利 → 闭门 → 入房一夜情 → 翌晨方可触达，
 *  与原作「読むと回想…部屋を出たとき」的企画链一致（非功能回退：结局可达性由一夜情线补足）。 */
export function moveToScene(state: EngineState, scene: SearchScene): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  const morning = state.search.morningAfterOneNight;
  if (scene === 'famRoom' && !morning) {
    return { ...state, log: [...state.log, '梵房间的门锁着——现在进不去（原作实证：只有一夜情的翌晨能在房间里走动）'] };
  }
  if (state.search.scene === 'famRoom' && morning && scene !== 'famRoom') {
    return { ...state, log: [...state.log, '要离开梵房间，得从内侧的门走（FamRoomExit —— CS_Search_FamRoomExit 实证）'] };
  }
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
    | { type: 'painting'; paintingId: string; memoryEventId: string; tipId: string; confirmEventId: string | null; triggersPandora: boolean }
    | { type: 'rabbit'; coins: number; memoKey: string }
    | { type: 'flavor'; text: string }
    | { type: 'soulOffer'; soulAsset: string }
    | { type: 'documentsChoice' }   // CS_Search_FamRoomDocuments WaitChoice「読む / やめる」
    | { type: 'famRoomExitChoice' } // CS_Search_FamRoomExit WaitChoice（EVE_090_033/036）
    /** 梵房间门三择（CS_Search_FamRoomDoor 实证：BAR_F_NEXTBATTLE_PHASE000_110 扉越しの声
     *  + 選択肢 115/125/135「出来た / まだ / 部屋に入る」）。famInRoom=false 则为 locked 文案。 */
    | { type: 'famRoomDoorChoice' }
    /** 翌晨书き置き（CS_EVENT_090_00 实证：目覚めたら自動で SYS_MEMO_130 を出す ——
     *  CS_Search_FamRoomMemo「読めるのは目覚めたときの 1 回だけ」）。titleKey/textKey 为官方中文表键。 */
    | { type: 'famRoomMemo'; titleKey: string; textKey: string }
    /** 色欲之魂解放提示（CS_EVENT_090_00 实证：SYS_MEMO_150 ダイアログ + @MarkTipAcquired LustSoul） */
    | { type: 'lustSoulMemo'; titleKey: string; textKey: string }
    | { type: 'stoolChoice' }
    /** 「一杯つきあってよ」演出载荷（CS_Search_BarDrink + CheersVoice/DrinkVoice + BarDrinkTalk 实证）。
     *  UI 演出顺序（CS 脚本实证时序）：选杯「1」→ 乾杯（cheersKeys 语音+干杯表情）
     *  → 飲む（drinkKeys 语音+Strong 喝反応）→ ボード両者醉意 0→1 演出 → BarDrinkTalk（talkKeys 两句）
     *  → 暗転回探索（不回選択肢 —— Redmine #704 リテイク实证）。key 缺失降级跳过该段语音。 */
    | { type: 'barDrink'; cheersKeys: string[]; drinkKeys: string[]; talkKeys: string[]; talkGroup: string };
};

/** 钥匙展示点的 item-get 数据（CS_Search_KeyItem_* 明文：Title/Text 为 Text_Item 表 SYS_00KEY 键） */
const keyDisplayInfo: Record<string, { titleKey: string; textKey: string }> = {
  DA_KeyItem_Silver: { titleKey: 'SYS_00KEY_01_00', textKey: 'SYS_00KEY_01_01' },
  DA_KeyItem_Gold: { titleKey: 'SYS_00KEY_02_00', textKey: 'SYS_00KEY_02_01' },
  DA_KeyItem_GoddessFragment: { titleKey: 'SYS_00KEY_03_00', textKey: 'SYS_00KEY_03_01' },
};

/** 三联画回想事件与 TIPS memo 映射（CS_Search_Painting_* 明文）。
 *  confirmEventId：回到探索画面后出示的 SYS_DIALOGUE_FEMMEART_0x 确认对话
 *  （原作 IF !ChallengeMode && !EndingAchieved(7) —— 本移植无挑战模式开关，仅按结局判定，标注·中置信）。
 *  triggersPandora：第 3 枚（吧台）确认 OK → CS_EVENT_END07_01 → END_060（#864/PAF-657 实证 —— 正统触发，
 *  取代移植早期的「三联画集齐即解锁」原创替代）。 */
const paintingInfo: Record<string, { memoryEventId: string; tipId: string; confirmEventId: string; triggersPandora: boolean }> = {
  FamRoomPainting: { memoryEventId: 'PAST_000', tipId: 'PaintingMemo01', confirmEventId: 'SYS_DIALOGUE_FEMMEART_01', triggersPandora: false },
  ToiletPainting: { memoryEventId: 'PAST_010', tipId: 'PaintingMemo02', confirmEventId: 'SYS_DIALOGUE_FEMMEART_02', triggersPandora: false },
  BarPainting: { memoryEventId: 'PAST_020', tipId: 'PaintingMemo03', confirmEventId: 'SYS_DIALOGUE_FEMMEART_03', triggersPandora: true },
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
      // 任意次数重复看不消耗（2026-11-11 ユーザー決定 —— CS 明文）。
      // END_060 正统触发（#864/PAF-657 实证）：回到探索画面 → FEMMEART_0x 确认对话出示
      // （END_060 未到達のセーブで毎回）→ 第 3 枚（吧台）OK → CS_EVENT_END07_01。
      // 引擎层只做 seen 记录与载荷，确认/结局由 UI 驱动 confirmPaintingDialog / reachPandoraEnding。
      const info = paintingInfo[point.paintingId ?? ''];
      if (!info) return noop;
      const seen = state.searchMeta.paintingsSeen;
      const alreadySeen = seen.includes(point.paintingId!);
      const meta = alreadySeen
        ? state.searchMeta
        : { ...state.searchMeta, paintingsSeen: [...seen, point.paintingId!] };
      const pandoraAchieved = state.unlockedEndings.includes(asm.endingPandora);
      const showConfirm = !pandoraAchieved; // IF !EndingAchieved(7) 实证（挑战模式条件 99番勝負 本移植无该模式 —— 标注）
      const next = consumeActions({ ...state, searchMeta: meta }, cost);
      return {
        state: { ...next, log: [...next.log, `凝视挂画：回想 ${info.memoryEventId}`] },
        presentation: {
          type: 'painting',
          paintingId: point.paintingId!,
          memoryEventId: info.memoryEventId,
          tipId: info.tipId,
          confirmEventId: showConfirm ? info.confirmEventId : null,
          triggersPandora: showConfirm && info.triggersPandora,
        },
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
    case 'famroomDocuments': {
      // CS_Search_FamRoomDocuments 实证：「読む / やめる」两键（読む → CS_EVENT_END07_00 回想；
      // やめる → 无事返回）。黑带说明不出示（2026-11-09 FB）。选择支由 UI 驱动 famRoomDocumentsChoice。
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, '调查：梵的资料（読む / やめる 选择）'] },
        presentation: { type: 'documentsChoice' },
      };
    }
    case 'famroomExit': {
      // CS_Search_FamRoomExit 实证：「バーに戻る / まだここにいる」（EVE_090_033/036）两键。
      // END_060 的触发已不在此门（#864：移往吧台画确认）。选择支由 UI 驱动 famRoomExitChoice。
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, '调查：梵房间内扉（バーに戻る / まだここにいる 选择）'] },
        presentation: { type: 'famRoomExitChoice' },
      };
    }
    case 'famroomDoor': {
      // CS_Search_FamRoomDoor 实证：闭门期间扉越しに声をかける → 三择
      // 「出来た / まだ / 部屋に入る」（BAR_F_NEXTBATTLE_PHASE000_115/125/135）。
      // pointVisible 已保证仅 famInRoom 可见；非闭门到达此处只可能是数据边界 —— 按 locked 处理。
      const next = consumeActions(state, cost);
      return {
        state: { ...next, log: [...next.log, '对着梵房间的门敲了敲（三择：出来た / まだ / 部屋に入る —— CS_Search_FamRoomDoor 实证）'] },
        presentation: { type: 'famRoomDoorChoice' },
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

// ---------- 梵房间回想链（END07 —— CS_Search_FamRoomDocuments/Exit + CS_EVENT_END07_00/01 实证） ----------
//
// 正统链证据（docs/剧情事件侦察.md §6 详录，全部 CS SourceText/企画注释实证）：
//  1. FamRoomDocuments「読む」→ CS_EVENT_END07_00：PAST_020 文本 + T_SPECIALART_000 动画回想
//     → @SetFamRoomDocumentsRead（「その探索の間だけ」会话旗标）→ 回到房间内（不瞬移）。
//     「やめる」什么都不发生（うっかり周回を終えないよう 的防呆两键 —— 2026-11-04 決定）。
//  2. FamRoomPainting → PAST_000 回想（三联画 1/3）→ FEMMEART_01 确认（END_060 未達なら毎回）。
//  3. ToiletPainting（看过房间画后出现）→ PAST_010 → FEMMEART_02 确认。
//  4. BarPainting（看过厕所画后出现）→ PAST_020 → FEMMEART_03 确认 → OK → CS_EVENT_END07_01：
//     EVE_END07 三句 → 掴みかかり → 吐血 → T_SPECIALART_030 → @AchieveEnding 7（END_060 PANDORA'S BOX）
//     → BAD END 成长画面（RetryFromSearchOnRetry）。
//  FamRoomMemo（ファムの書き置き）：原作 2026-11-26 決定从探索点移除（只在一夜情翌晨自动播一次
//  —— EVE_090 纵贯线外），故本目录不收录该交互点（已按 CS 证据删除，非漏实现）。
//  EVE_200 回想链（hellRecall）与 END07 无交叉：END08/09/10 是地狱之门分流，END_060 是探索收集分流。

/** 回想文本键组（PAST_xxx_000~ 连续编号 —— DA_LocalizeTextData_Past 表实测） */
export function pastRecallKeys(memoryEventId: string, entryKeys: readonly string[]): string[] {
  return entryKeys.filter((k) => k.startsWith(`${memoryEventId}_`)).sort();
}

/**
 * 梵房间资料选择落定（CS_Search_FamRoomDocuments IF ResultIndex == 1）。
 * read=true（読む）→ 置 famRoomDocumentsRead（CS_EVENT_END07_00 @SetFamRoomDocumentsRead 实证）；
 * 回想演出（PAST_020 + 表情/漫画帧）为 UI 层。read=false（やめる）→ 无事返回。
 */
export function famRoomDocumentsChoice(state: EngineState, read: boolean): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  if (!read) {
    return { ...state, log: [...state.log, '把资料放回了原处。（やめる）'] };
  }
  if (state.search.famRoomDocumentsRead) {
    // 重复读：原作回想可重复看（絵画同様いつでも何度でも —— 资料未明文，按同处理·推断低置信），旗标幂等
    return { ...state, log: [...state.log, '重读资料：回想再现（PAST_020）'] };
  }
  return {
    ...state,
    search: { ...state.search, famRoomDocumentsRead: true },
    log: [...state.log, '翻开梵的资料——回想涌现（PAST_020，CS_EVENT_END07_00 实证）'],
  };
}

/**
 * 梵房间内扉选择落定（CS_Search_FamRoomExit IF ResultIndex == 1）。
 * backToBar=true → 开门关门音 + 回到吧台侧（SetPlayerInFamRoom false）；
 * false（まだここにいる）→ 无事留在房间（原作 BGM 保持 bgm110 —— 音频层未接入，标注）。
 * 一夜情翌晨链接通（2026-12-12，CS_Search_FamRoomExit / CS_EVENT_090_01 实证）：
 *  - 翌晨态（morningAfterOneNight）下「バーに戻る」→ IF FamRoomMorningTalk 实证分支：
 *    置 morningTalkPending（EVE_090_040~060 晨谈三句经事件触发器排队），
 *    清 famInRoom（CS_EVENT_090_01 @SetFamInRoom false + @ClearFamRoomMorningTalk 实证）、
 *    解除翌晨态；玩家回到吧台侧，可正常坐凳胜负（原作 CS_EVENT_090_01 末尾
 *    @ShowSubLevel LV_Sandbox_SearchMode_Fam「探索の立ち絵を戻す」同语义）。
 *  - 非翌晨（防御路径，原作此门仅在翌晨可达）→ 直接切吧台场景（原 2D 近似保留）。
 */
export function famRoomExitChoice(state: EngineState, backToBar: boolean): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  if (!backToBar) {
    return { ...state, log: [...state.log, '还是留在这里。（まだここにいる）'] };
  }
  if (state.search.morningAfterOneNight) {
    return {
      ...state,
      famInRoom: false, // CS_EVENT_090_01 @SetFamInRoom false 实证（晨谈台本开头）
      morningTalkPending: true, // IF FamRoomMorningTalk → @RunScript CS_EVENT_090_01 实证
      search: {
        ...state.search,
        scene: 'bar',
        morningAfterOneNight: false,
        famRoomMemoShown: false,
        stool: { ...state.search.stool, seated: false },
      },
      log: [...state.log, '推开内扉回到吧台侧——梵已经站在吧台里了。她有话要说。（EVE_090_040〜060 晨谈，CS_EVENT_090_01 实证）'],
    };
  }
  return {
    ...state,
    search: { ...state.search, scene: 'bar', stool: { ...state.search.stool, seated: false } },
    log: [...state.log, '推开内扉回到吧台侧（バーに戻る）'],
  };
}

/**
 * 晨谈演出落定（CS_EVENT_090_01 末尾 @ClearFamRoomMorningTalk 实证）。
 * UI 播完 EVE_090_MORNING 后调用，清除待决标志。
 */
export function acknowledgeMorningTalk(state: EngineState): EngineState {
  if (!state.morningTalkPending) return state;
  return {
    ...state,
    morningTalkPending: false,
    log: [...state.log, '晨谈落幕——梵回到了日常的模样。（@ClearFamRoomMorningTalk 实证）'],
  };
}

/** 翌晨书き置键（CS_EVENT_090_00 / CS_Search_FamRoomMemo 实证：
 *  @ShowTutorial Title=SYS_MEMO_130_TITLE Text=SYS_MEMO_130_TEXT。
 *  官方中文表键已进 dialogueData 管道（item 表，见 build_dialogue_data）。 */
export const famRoomMemoKeys = { titleKey: 'SYS_MEMO_130_TITLE', textKey: 'SYS_MEMO_130_TEXT' };
/** 色欲之魂解放提示键（CS_EVENT_090_00 实证：SYS_MEMO_150_TITLE/_TEXT @ShowTutorial） */
export const lustSoulMemoKeys = { titleKey: 'SYS_MEMO_150_TITLE', textKey: 'SYS_MEMO_150_TEXT' };

/**
 * 翌晨书き置き自动播检查（CS_EVENT_090_00 实证：「目覚めたら、ファムの書き置き（SYS_MEMO_130）を
 * 自動で出す（PAF-546）…読めるのは目覚めたときの 1 回だけ」）。
 * 引擎层幂等：翌晨态且未播过 → 置 famRoomMemoShown 并返回 memo 载荷；否则 none。
 * UI 在进入梵房间翌晨画面时调用一次（原作无重读途径 —— 交互点已从目录移除）。
 */
export function checkFamRoomMemo(state: EngineState): InteractResult {
  if (state.phase !== 'exploring' || !state.search) return { state, presentation: { type: 'none' } };
  if (!state.search.morningAfterOneNight || state.search.famRoomMemoShown) {
    return { state, presentation: { type: 'none' } };
  }
  const next: EngineState = {
    ...state,
    search: { ...state.search, famRoomMemoShown: true },
    log: [...state.log, '枕边放着梵留下的字条——「早上好，亲爱的。做了个好梦呢。」（SYS_MEMO_130 实证）'],
  };
  return { state: next, presentation: { type: 'famRoomMemo', ...famRoomMemoKeys } };
}

/**
 * 梵房间门三择落定（CS_Search_FamRoomDoor SWITCH 实证）。
 * - comeOut「出来た」：梵从房间出来回吧台（@SetFamInRoom false + 立ち絵戻す + 台词 120）。
 *   原作 PAF-654：「試合にはせず探索を続ける」——不直接开战，玩家可随后坐凳。
 * - notYet「まだ」：无事继续探索（台词 130）。
 * - enterRoom「部屋に入る」：一夜情（@RunScript CS_EVENT_090_00）——
 *   计数 +1（@RecordOneNight 实证）；第 3 次 → END_010 LUSSURIA（CS_EVENT_100_00 实证：
 *   「ゲームルールの回数（3 回）」判定，@AchieveEnding 2 → 结局画面「続きから」探索续玩）；
 *   1・2 次 → 翌晨在房间内醒来（morningAfterOneNight，CS_EVENT_090_00 末尾实证：
 *   「翌朝: プレイヤーは部屋の中で目覚め、中を歩いて調べられる」），
 *   首次一夜情解放色欲之魂（@MarkTipAcquired LustSoul + SYS_MEMO_150 实证：
 *   「出すのは初めてのワンナイトだけ。ニューゲームでも解放は消えない」——
 *   IF !TipAcquired(LustSoul) 条件即首次判定）。
 * UI 演出载荷：返回 InteractResult.presentation 之外由事件触发器消费
 * oneNightJustNow（EVE_090_NIGHT）/ lustSoulJustLiberated（EVE_090_LUST + memo）/
 * lussuriaJustReached（EVE_100 结局演出）。
 */
export function famRoomDoorChoice(state: EngineState, choice: 'comeOut' | 'notYet' | 'enterRoom'): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  if (!state.famInRoom) return state; // 门只在闭门期间可交互（pointVisible 实证门控）

  if (choice === 'notYet') {
    // CASE 2 实证：BAR_F_NEXTBATTLE_PHASE000_130「まだ」→ 探索続ける
    return { ...state, log: [...state.log, '「还没……」门后传来含糊的声音。继续探索。（まだ —— CS_Search_FamRoomDoor CASE 2 实证）'] };
  }
  if (choice === 'comeOut') {
    // CASE 1 实证（Redmine #858 / PAF-654）：梵出房间回吧台，不开战，探索继续
    return {
      ...state,
      famInRoom: false, // @SetFamInRoom false 实证
      log: [...state.log, '梵揉着眼睛从房间里出来了，回到了吧台内侧。（出来た —— CS_Search_FamRoomDoor CASE 1 实证）'],
    };
  }

  // CASE 3 实证：部屋に入る → CS_EVENT_090_00 一夜情
  const count = state.searchMeta.oneNightCount + 1; // @RecordOneNight 实证
  const isLussuria = count >= 3; // CS_EVENT_100_00 实证：「初回到達はゲームルールの…回数（3 回）」
  if (isLussuria) {
    // END_010 LUSSURIA（CS_EVENT_100_00 实证链）：
    // 鎖でつながれた結末 → @AchieveEnding 2（END_010）→ @ShowEnding T_ENDING_010
    // → @ShowGrowthScreen（BAD END「続きから」—— @RetryFromSearchOnRetry 实证：
    // 从探索状态续玩，本移植统一 gameOver 重开流程，与 END05/END06/END07 同口径，标注）。
    const endings = state.unlockedEndings.includes('T_ENDING_010')
      ? state.unlockedEndings
      : [...state.unlockedEndings, 'T_ENDING_010'];
    return {
      ...state,
      phase: 'gameOver',
      winner: 'goddess',
      search: null,
      lussuriaJustReached: true,
      oneNightJustNow: true, // 当夜演出先播（EVE_090_NIGHT 鎖絵前段），随后 EVE_100
      searchMeta: { ...state.searchMeta, oneNightCount: count },
      unlockedEndings: endings,
      log: [...state.log, `醒来时，你已被锁链缚在梵的身边——第 ${count} 次入梦，再也醒不过来了。END_010 LUSSURIA（CS_EVENT_100_00 实证）`],
    };
  }

  // 1・2 次：翌晨在房间醒来（CS_EVENT_090_00 末尾实证）
  const firstTime = !state.searchMeta.lustSoulLiberated; // IF !TipAcquired(LustSoul) 实证 = 首次
  return {
    ...state,
    oneNightJustNow: true,
    lustSoulJustLiberated: firstTime,
    search: {
      ...state.search,
      scene: 'famRoom',
      morningAfterOneNight: true,
      famRoomMemoShown: false,
      stool: { ...state.search.stool, seated: false },
    },
    searchMeta: firstTime
      ? { ...state.searchMeta, oneNightCount: count, lustSoulLiberated: true }
      : { ...state.searchMeta, oneNightCount: count },
    log: [...state.log, `门在身后关上。灯暗了下去——（第 ${count} 次一夜情，CS_EVENT_090_00 实证）`,
      '翌晨，你在梵的房间里醒来。房间里只剩你一个人。',
      ...(firstTime ? ['有什么东西被解放了——色欲之魂从此会在探索中出现（@MarkTipAcquired LustSoul 实证）'] : [])],
  };
}

/**
 * END_060 PANDORA'S BOX 正统落定（CS_EVENT_END07_01 @AchieveEnding 7 实证）。
 * 吧台画 FEMMEART_03 确认 OK 后由 UI 调用。原作演出顺序：EVE_END07 三句 → 掴みかかり →
 * 吐血 → T_SPECIALART_030 → 结局显示 → BAD END 成长画面（最後の @ShowGrowthScreen は戻らない）。
 * 移植 2D 适配：EVE_END07 事件由结局触发器排队播放（winner 置 goddess —— BAD END 语义，
 * 掴みかかり/吐血/CameraShake 依赖 3D 演出管线，用表情视频+结局画面近似，标注）。
 */
export function reachPandoraEnding(state: EngineState, asm: Assumptions = ASSUMPTIONS): EngineState {
  if (state.phase !== 'exploring' || !state.search) return state;
  const endings = state.unlockedEndings.includes(asm.endingPandora)
    ? state.unlockedEndings
    : [...state.unlockedEndings, asm.endingPandora];
  return {
    ...state,
    phase: 'gameOver',
    winner: 'goddess',
    search: null,
    unlockedEndings: endings,
    log: [...state.log, '梵隔着吧台扑了过来——END_060 PANDORA\'S BOX（CS_EVENT_END07_01 实证）'],
  };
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

// ---------- 「一杯つきあってよ」（CS_Search_BarDrink 实证链，PAF-447 / Redmine #704） ----------
//
// 证据链（全部 CS_SourceText 一手实证）：
//  - 触发：CS_Search_FamTalk_Normal 選択肢最后（BarDrinkUsed 时不再出现 —— 「探索 1 回に 1 度」）
//  - 流程：グラス「1」(ヘルモット度数1)落下→選ぶ→乾杯（CS_Search_BarDrink_CheersVoice）
//    →飲む（CS_Search_BarDrink_DrinkVoice，梵按度数 5=Strong 反应）→ボード両者醉意 0→1+提案ゲージ+1（仅演出）
//    → CS_Search_BarDrinkTalk（LEVEL 分段随机 1 本=2 句）→ 暗転回探索（不回選択肢，Redmine #704 リテイク）
//  - 探索次数不消耗（「探索回数は使わない」注释实证）
//  - 预约下场战斗：双方醉意 1・提案ゲージ 1 开局（@UseBarDrink → @ApplyBattleStartBonus 实证）
//  - 语音选段：乾杯/喝后 = LEVEL4(PHASE040) 专用 2 变体 / 其他 PHASE000 3+2 变体（CheersVoice/DrinkVoice 实证）；
//    99番勝負差分不在本移植模式内（无 challenge mode —— 缺失降级标注）

import dialogueJson from '../generated/dialogueData.json';

/** BarDrinkTalk 分组抽取（CS_Search_BarDrinkTalk 实证：
 *  LEVEL1〜4 → BAR_TALK_PHASE000〜030 按 FamTableLevel/GameLevel 分段，同级内随机 1 本（2 句）。
 *  出现条件付き组：PHASE020_130 TipAcquired(Memo010) —— memo 系统未建模，排除（降级标注）；
 *  PHASE020_140 EverAcquiredKey(KEY_SILVER) —— 按当前 keyItems 含银钥匙判定（近似·中置信，
 *  EverAcquired 跨周目语义在本移植无周目概念下等价于现持有）；
 *  PHASE030_090 TipAcquired(LustSoul) —— 同上排除。
 *  99番勝負 BAR_TALK_CHALLENGE 组：无 challenge mode，不可达（缺失降级标注）。 */
export function barDrinkTalkGroupKeys(state: EngineState, random: RandomFn = Math.random): { group: string; keys: string[] } | null {
  const data = dialogueJson as unknown as { bartalkGroups: Record<string, string[]> };
  const phase = ['000', '010', '020', '030'][Math.min(3, Math.max(0, state.levelIndex))];
  const excluded = new Set(['BAR_TALK_PHASE020_130', 'BAR_TALK_PHASE030_090']);
  const silverGroup = 'BAR_TALK_PHASE020_140';
  const groups = Object.keys(data.bartalkGroups)
    .filter((g) => g.startsWith(`BAR_TALK_PHASE${phase}_`) && !excluded.has(g))
    .filter((g) => g !== silverGroup || state.keyItems.includes('DA_KeyItem_Silver'))
    .sort();
  if (groups.length === 0) return null;
  const group = groups[Math.min(groups.length - 1, Math.floor(random() * groups.length))];
  return { group, keys: data.bartalkGroups[group] ?? [] };
}

/** 干杯/喝后语音 key 抽取（CS_Search_BarDrink_CheersVoice/DrinkVoice 实证变体表）。
 *  变体集（原作 RANDOM WEIGHT 各 2~3 个）：乾杯 PHASE000=000/010/020 系・PHASE040=020/030 系；
 *  喝后 D-HIGH 同口径。本函数返回该档位全部候选 key，随机挑选在 UI/队列层或此处一次完成 —
 *  此处直接抽定一个（与原作 RANDOM 语义一致）。 */
function pickVoiceKey(candidates: string[], random: RandomFn): string[] {
  if (candidates.length === 0) return [];
  return [candidates[Math.min(candidates.length - 1, Math.floor(random() * candidates.length))]];
}

function battleVoiceKeysByPattern(prefix: string, suffixes: string[]): string[] {
  const data = dialogueJson as unknown as { entries: { key: string; table: string }[] };
  const keys = new Set(data.entries.filter((e) => e.table === 'battle').map((e) => e.key));
  return suffixes.map((s) => `${prefix}${s}`).filter((k) => keys.has(k));
}

/**
 * 「一杯つきあってよ」（凳子选择支第三键，CS_Search_FamTalk_Normal 实证：仅在 !BarDrinkUsed 时出现）。
 * 引擎层：标记已用 + 预约下场战斗开局（双方醉意 1・提案ゲージ 1 —— CS 注释实证数值）+ 起身回探索。
 * 演出载荷：乾杯/喝后/闲谈三组语音 key（原作 RANDOM 抽定），UI 按 CS 时序播放。
 * 探索次数不消耗（CS 实证「探索回数は使わない」）。
 */
export function useBarDrink(state: EngineState, random: RandomFn = Math.random, asm: Assumptions = ASSUMPTIONS): InteractResult {
  if (state.phase !== 'exploring' || !state.search) return { state, presentation: { type: 'none' } };
  if (!state.search.stool.seated || state.search.stool.barDrinkUsed) return { state, presentation: { type: 'none' } };

  const isLevel4 = state.levelIndex >= 3; // GameLevel==4（levelIndex 0-based=3 —— LEVEL 命名 1 起）
  const cheersCandidates = isLevel4
    ? battleVoiceKeysByPattern('BATTLE_CHEERS_PHASE040_', ['020', '030'])
    : battleVoiceKeysByPattern('BATTLE_CHEERS_PHASE000_', ['000', '010', '020']);
  const drinkCandidates = isLevel4
    ? battleVoiceKeysByPattern('BATTLE_D-HIGH_PHASE040_', ['020', '030'])
    : battleVoiceKeysByPattern('BATTLE_D-HIGH_PHASE000_', ['020', '030']);
  const talk = barDrinkTalkGroupKeys(state, random);

  const next: EngineState = {
    ...state,
    barDrinkReserved: {
      playerAlcohol: asm.barDrinkBonusAlcohol,
      bartenderAlcohol: asm.barDrinkBonusAlcohol,
      ruleProposalGauge: asm.barDrinkBonusGauge,
    },
    search: { ...state.search, stool: { seated: false, barDrinkUsed: true } },
    log: [...state.log, `一杯つきあってよ：陪梵喝一杯（预约下场双方醉意 ${asm.barDrinkBonusAlcohol}・提案ゲージ ${asm.barDrinkBonusGauge} 开局 —— CS_Search_BarDrink 实证）`],
  };
  return {
    state: next,
    presentation: {
      type: 'barDrink',
      cheersKeys: pickVoiceKey(cheersCandidates, random),
      drinkKeys: pickVoiceKey(drinkCandidates, random),
      talkKeys: talk?.keys ?? [],
      talkGroup: talk?.group ?? '',
    },
  };
}

/** 坐上凳子：进入胜负选择（「勝負する / 探索を続ける」两键 + !barDrinkUsed 时「一杯つきあってよ」第三键 —— CS_Search_FamTalk_Normal 实证） */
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
    playerLimitBase: prev.playerLimitBase,
    hellRecallPending: prev.hellRecallPending,
    fateChoicePending: prev.fateChoicePending,
    // 「一杯つきあってよ」预约在再战路径直接消费（CS 实证：@ApplyBattleStartBonus 在战斗开局应用，
    // 不限胜利推进路径）。与败北保留叠加的口径：取 max（推断·低置信 —— 原作注释只写「醉意 1 开局」，
    // 与 trunc×0.1 保留的叠乘/覆盖关系无证据，保守取不利低值侧不放大醉意）。
    barDrinkReserved: null,
    playerAlcohol: prev.barDrinkReserved ? prev.barDrinkReserved.playerAlcohol : fresh.playerAlcohol,
    bartenderAlcohol: prev.barDrinkReserved ? Math.max(carried, prev.barDrinkReserved.bartenderAlcohol) : carried,
    log: [...fresh.log, `败北再战：梵保留 ${carried} 醉意（trunc ×0.1）`,
      ...(prev.barDrinkReserved ? [`一杯つきあってよ 生效：双方开局醉意 ${prev.barDrinkReserved.playerAlcohol}（CS_Search_BarDrink 实证）`] : [])],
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
