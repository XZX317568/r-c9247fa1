import fs from 'node:fs';
import path from 'node:path';

// build_dialogue_data.mjs —— 剧情对话数据管道
//
// 解析六张本地化表（BarTalk / Battle / Event / Past / EndingCall / Bar_Femme）
// 为 app/src/generated/dialogueData.json（进 git 的纯文本数据，版权边界：
// 只含原文文本，不含任何音频二进制），并同步到 native/Resources/。
//
// 结构（见报告）：
//  - entries: 全部条目 { key, zh, group, phase, sentence, table, hasAudio }
//    · group: BarTalk 为 BAR_TALK_PHASE000_000 式组 id（去掉句子尾号）；其他表为 key 前缀家族
//    · phase: 醉意阶段后缀（000/010/020/030/040/999），无则 null
//    · sentence: 句子/变体尾号（000/010/…），无则 null
//    · hasAudio: extracted/media/audio/<table>/<key>.m4a 是否存在（侦察时值，运行时仍以 Documents/media 为准）
//  - bartalkGroups: group id → 按序句子 key 列表（同组 _000/_010 按序播放的结构依据）
//
// Key 结构侦察结论（实测，非推断）：
//  - BarTalk：BAR_TALK_PHASE{000|010|020|030}_{组}_{句000/010} 与 BAR_TALK_CHALLENGE_{组}_{句}
//    200 条文本与 200 个 bartalk/*.m4a 一一同名对应（零缺失零多余）
//  - Battle：BATTLE_{家族}_PHASE{xxx}_{变体} / BATTLE_TRICK_{卡}_{变体} 等，
//    235 条文本 vs 236 个音频，唯一多余音频为 BATTLE_TRICK_PUKEYKISS_000_.m4a（疑似误命名）

// 可在 ios_port 下直接运行，也可在仓库根（酒鬼）下运行。
// 锚定输入目录（parsed_data 一定存在），输出路径用同一基准推导。
function resolveInput(rel) {
  const direct = path.resolve(rel);
  if (fs.existsSync(direct)) return { base: '', full: direct };
  const nested = path.resolve('ios_port', rel);
  return { base: 'ios_port', full: nested };
}
const textProbe = resolveInput('extracted/parsed_data/PUKEY_GODDESS_SHOT_TRICK/Content/Bacchus/Text');
const basePrefix = textProbe.base;
function outPath(rel) {
  return basePrefix ? path.resolve(basePrefix, rel) : path.resolve(rel);
}
const parsedTextRoot = textProbe.full;
const audioRoot = outPath('extracted/media/audio');
const outFile = outPath('app/src/generated/dialogueData.json');
const outNative = outPath('app/native/Resources/dialogueData.json');

const TABLES = [
  { file: 'DA_LocalizeTextData_BarTalk.json', table: 'bartalk', audioDir: 'bartalk' },
  { file: 'DA_LocalizeTextData_Battle.json', table: 'battle', audioDir: 'battle' },
  { file: 'DA_LocalizeTextData_Event.json', table: 'event', audioDir: null },
  { file: 'DA_LocalizeTextData_Past.json', table: 'past', audioDir: null },
  { file: 'DA_LocalizeTextData_EndingCall.json', table: 'endingcall', audioDir: null },
  { file: 'DA_LocalizeTextData_Bar_Femme.json', table: 'bar_femme', audioDir: 'bar_femme' },
  // System 表只收 EPILOGUE 键（END10 职员表后的尾声文本，CS_EVENT_END10_00 实证引用；
  // 其余 SYS_* 为 UI 文案不进剧情库）。原作 zh-hans 未填（实测为空），en 有正式文本 ——
  // 本移植用人工中译（标注：非原作本地化，移植补充翻译），文本缺失时回退英文原文。
  { file: 'DA_LocalizeTextData_System.json', table: 'system', audioDir: null, keyFilter: /^EPILOGUE/ },
];

// EPILOGUE 人工中译（移植补充翻译 —— 原作 zh-hans 列实测为空，此为移植组按英文原文所译）
const EPILOGUE_ZH = {
  EPILOGUE_000_000: '人有两次诞生。\n第一次是为了存在，第二次是为了活着。',
  EPILOGUE_000_010: '现实太苦了吗？活着太累了吗？\n嘻嘻。那么，第二次就再等等吧。',
  EPILOGUE_000_020: '干杯，达令！',
  EPILOGUE_010_000: '能和你干杯，我真的很开心，达令。',
  EPILOGUE_010_010: '谢谢你存在于这个世界。',
};

function loadLocEntries(file, keyFilter = null) {
  const arr = JSON.parse(fs.readFileSync(path.join(parsedTextRoot, file), 'utf8'));
  const props = arr[0]?.Properties;
  const zhIdx = props?.Languages?.indexOf('zh-hans') ?? -1;
  const enIdx = props?.Languages?.indexOf('en') ?? -1;
  const list = [];
  for (const item of props?.LocalizeTexts || []) {
    if (keyFilter && !keyFilter.test(item.Key)) continue;
    let zh = (zhIdx >= 0 && item.Texts?.[zhIdx]) || '';
    const en = (enIdx >= 0 && item.Texts?.[enIdx]) || '';
    // EPILOGUE：zh 列实测为空 → 人工中译优先，其次英文原文兜底
    if (!zh && EPILOGUE_ZH[item.Key]) zh = EPILOGUE_ZH[item.Key];
    const text = (zh || en || '').trim();
    if (text) list.push({ key: item.Key, zh: text });
  }
  return list;
}

function audioSet(audioDir) {
  if (!audioDir) return new Set();
  const dir = path.join(audioRoot, audioDir);
  if (!fs.existsSync(dir)) return new Set();
  return new Set(fs.readdirSync(dir).filter((f) => f.endsWith('.m4a')).map((f) => f.replace(/\.m4a$/, '')));
}

// 解析 key 结构：尾号句/变体 + phase + 组 id。
// 规则（按 key 形态推断，结构本身实测一致）：
//  BAR_TALK_PHASE000_010_000 → phase 000, group BAR_TALK_PHASE000_010, sentence 000
//  BAR_TALK_CHALLENGE_000_010 → group BAR_TALK_CHALLENGE_000, sentence 010, phase null
//  BATTLE_CHEERS_PHASE020_030 → phase 020, group BATTLE_CHEERS_PHASE020, sentence 030
//  BATTLE_TRICK_PUKEYKISS_001 → group BATTLE_TRICK_PUKEYKISS, sentence 001
//  BATTLE_DRAW_020 → group BATTLE_DRAW, sentence 020
//  EVE_000_030 → group EVE_000, sentence 030
function parseKey(key) {
  const m = key.match(/^(.*?)_(\d{3})$/);
  if (!m) return { group: key, sentence: null, phase: null };
  const [, stem, tail] = m;
  const pm = stem.match(/^(.*?PHASE)(\d{3})$/);
  if (pm) {
    return { group: `${pm[1]}${pm[2]}`, sentence: tail, phase: pm[2] };
  }
  // BarTalk PHASE 形式（group 里嵌 phase）：BAR_TALK_PHASE000_010_000
  const bm = stem.match(/^(BAR_TALK_PHASE)(\d{3})_(\d{3})$/);
  if (bm) {
    return { group: `${bm[1]}${bm[2]}_${bm[3]}`, sentence: tail, phase: bm[2] };
  }
  return { group: stem, sentence: tail, phase: null };
}

const entries = [];
const bartalkGroups = new Map();

for (const spec of TABLES) {
  const audio = audioSet(spec.audioDir);
  for (const item of loadLocEntries(spec.file, spec.keyFilter ?? null)) {
    const parsed = parseKey(item.key);
    const entry = {
      key: item.key,
      zh: item.zh,
      group: parsed.group,
      phase: parsed.phase,
      sentence: parsed.sentence,
      table: spec.table,
      hasAudio: audio.has(item.key),
    };
    entries.push(entry);
    if (spec.table === 'bartalk') {
      if (!bartalkGroups.has(parsed.group)) bartalkGroups.set(parsed.group, []);
      bartalkGroups.get(parsed.group).push(item.key);
    }
  }
}

// ---- 一夜情线 memo/UI 键补录（2026-12-12 EVE_090/100 纵贯线接通） ----
// CS_EVENT_090_00 / CS_Search_FamRoomMemo / CS_Search_FamRoomDoor 实证引用键：
//  - SYS_MEMO_130_TITLE/_TEXT：梵的书き置き（翌晨自动播 —— PAF-546 实证）
//  - SYS_MEMO_150_TITLE/_TEXT：色欲之魂解放提示（初夜 IF !TipAcquired(LustSoul) 实证）
//  - SYS_BAR_FAMROOM_DOOR：「门锁上了。」（非闭门期调查房门的黑带 —— 原作注释记为仮キー，
//    但实测已登记在 UI 表中且含官方中文，直接采用）
// 来源表：SYS_MEMO_* 在 DA_LocalizeTextData_Item、SYS_BAR_* 在 DA_LocalizeTextData_UI。
// 只收本链用到的白名单键（Item/UI 表庞大，不整表导入 —— 与 system(EPILOGUE 限定) 表同口径）。
const ONE_NIGHT_KEYS = [
  { key: 'SYS_MEMO_130_TITLE', file: 'DA_LocalizeTextData_Item.json', table: 'item' },
  { key: 'SYS_MEMO_130_TEXT', file: 'DA_LocalizeTextData_Item.json', table: 'item' },
  { key: 'SYS_MEMO_150_TITLE', file: 'DA_LocalizeTextData_Item.json', table: 'item' },
  { key: 'SYS_MEMO_150_TEXT', file: 'DA_LocalizeTextData_Item.json', table: 'item' },
  { key: 'SYS_BAR_FAMROOM_DOOR', file: 'DA_LocalizeTextData_UI.json', table: 'ui' },
];
const oneNightLocCache = new Map();
for (const spec of ONE_NIGHT_KEYS) {
  if (entries.some((e) => e.key === spec.key)) continue;
  if (!oneNightLocCache.has(spec.file)) oneNightLocCache.set(spec.file, loadLocEntries(spec.file));
  const hit = oneNightLocCache.get(spec.file).find((x) => x.key === spec.key);
  if (!hit) { console.warn(`one-night key missing in source table: ${spec.key}`); continue; }
  entries.push({
    key: hit.key, zh: hit.zh, group: hit.key, phase: null, sentence: null,
    table: spec.table, hasAudio: false,
  });
}

// 组内句子按 key 排序（_000 在 _010 前，逐字字典序即正确顺序）
for (const list of bartalkGroups.values()) list.sort();

const dialogueData = {
  schema: 'dialogueData/v1',
  entries,
  bartalkGroups: Object.fromEntries([...bartalkGroups.entries()].sort((a, b) => a[0].localeCompare(b[0]))),
  // 醉意阶段后缀映射（E2AudioManager 同款口径，040 及以上视为大醉；battle 表无 030，bartalk 有）
  phaseSuffixes: ['000', '010', '020', '030', '040'],
  // 玩家技能卡 → BATTLE_TRICK 语音家族（按中文卡名与英文家族语义对照，高置信推断）
  trickVoiceBySkillAsset: {
    DA_SkillItemV2_0001: 'BATTLE_TRICK_CHECK',
    DA_SkillItemV2_0002: 'BATTLE_TRICK_TWOHAND',
    DA_SkillItemV2_0003: 'BATTLE_TRICK_COOLDOWN',
    DA_SkillItemV2_0004: 'BATTLE_TRICK_DEMONBLESSING',
    DA_SkillItemV2_0005: 'BATTLE_TRICK_MADNESSBELL',
    DA_SkillItemV2_0006: 'BATTLE_TRICK_BREAKTHROUGH',
    DA_SkillItemV2_0007: 'BATTLE_TRICK_DOPING',
    DA_SkillItemV2_0008: 'BATTLE_TRICK_HEAVENHELL',
    DA_SkillItemV2_0009: 'BATTLE_TRICK_PUKEYKISS',
    DA_SkillItemV2_0010: 'BATTLE_TRICK_RESETSHOT',
  },
};

fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, JSON.stringify(dialogueData, null, 2), 'utf8');
fs.mkdirSync(path.dirname(outNative), { recursive: true });
fs.writeFileSync(outNative, JSON.stringify(dialogueData, null, 2), 'utf8');

const withAudio = entries.filter((e) => e.hasAudio).length;
console.log(JSON.stringify({
  entries: entries.length,
  withAudio,
  bartalkGroupCount: bartalkGroups.size,
  outFile,
  outNative,
}, null, 2));
