import fs from 'node:fs';
import path from 'node:path';

// build_events_data.mjs —— 剧情事件播放层数据管道
//
// 输入：
//  - extracted/parsed_events/**/CS_EVENT_*.json（UeAssetInspector 解析的 ChobiScript，
//    内含 CBS_ScriptAsset.SourceText 原始脚本源码 —— 事件序列的金钥匙，实测可读）
//  - extracted/parsed_data/**/DA_FamAnim_*.json（动画资产 → flipbook 映射；事件专用
//    为 FlipbookFront/Back，常规待机演出实为 MediaSource 视频——已转换的 flipbook
//    只有 extracted/media/flipbooks/ 里 25 组，其余静默降级）
//  - app/src/generated/dialogueData.json（文本库，EVE/PAST/END key → 中文文本）
//
// 输出：app/src/generated/eventsData.json + app/native/Resources/eventsData.json
//  每事件：{ id, title, lines: [{ key, text, anim, flipbook, loop }] }
//  lines 按脚本中 @Dialogue 出现顺序；anim 为该句之前最近的 @PlayFamAnim 资产。
//  非 EVE/PAST/END 表的 UI 提示类 key（SYS_*）不进剧情 lines（它们原是选择支/按钮文案）。
//
// 触发逻辑（引擎/VM 层的消费约定，见 docs/剧情事件侦察.md）：
//  - eventId 形如 "EVE_000" / "EVE_010" / "END02" 等；多段脚本（_00/_01）合并为一个事件。

function resolveInput(rel) {
  const direct = path.resolve(rel);
  if (fs.existsSync(direct)) return { base: '', full: direct };
  const nested = path.resolve('ios_port', rel);
  return { base: 'ios_port', full: nested };
}
const probe = resolveInput('extracted/parsed_events');
const basePrefix = probe.base;
function outPath(rel) {
  return basePrefix ? path.resolve(basePrefix, rel) : path.resolve(rel);
}
const eventsRoot = path.join(probe.full, 'PUKEY_GODDESS_SHOT_TRICK/Content/Bacchus/EventScript/Event');
const parsedDataRoot = outPath('extracted/parsed_data/PUKEY_GODDESS_SHOT_TRICK/Content/Bacchus');
const flipbookMediaRoot = outPath('extracted/media/flipbooks');
const dialogueDataFile = outPath('app/src/generated/dialogueData.json');
const outFile = outPath('app/src/generated/eventsData.json');
const outNative = outPath('app/native/Resources/eventsData.json');

// ---- 文本库 ----
const dialogueData = JSON.parse(fs.readFileSync(dialogueDataFile, 'utf8'));
const textByKey = new Map(dialogueData.entries.map((e) => [e.key, e.zh]));

// ---- flipbook 素材清单（运行侧载目录名 = 文件夹名）----
const flipbookFolders = new Set(
  fs.existsSync(flipbookMediaRoot)
    ? fs.readdirSync(flipbookMediaRoot).filter((f) => fs.statSync(path.join(flipbookMediaRoot, f)).isDirectory())
    : []
);

// ---- DA_FamAnim 资产 → flipbook 名（front；back 本作演出为背面剪影，播放层只用 front 层）----
function walk(dir, acc = []) {
  if (!fs.existsSync(dir)) return acc;
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, ent.name);
    if (ent.isDirectory()) walk(p, acc);
    else if (ent.name.endsWith('.json')) acc.push(p);
  }
  return acc;
}
const animToFlipbook = new Map(); // DA_FamAnim_X → { flipbook, loop, kind }
for (const file of walk(parsedDataRoot)) {
  if (!path.basename(file).startsWith('DA_FamAnim_')) continue;
  const name = path.basename(file, '.json');
  try {
    const arr = JSON.parse(fs.readFileSync(file, 'utf8'));
    const asset = arr.find((e) => e.Type === 'BCS_FamAnimationDataAsset');
    const fam = asset?.Properties?.FamAnimationData;
    if (!fam) continue;
    if (fam.FlipbookFront?.AssetPathName) {
      const fb = fam.FlipbookFront.AssetPathName.split('/').pop().split('.')[0];
      animToFlipbook.set(name, { flipbook: fb, loop: !!fam.bLooping, kind: 'flipbook' });
    } else if (fam.MediaSource) {
      // 常规演出实为视频（FileMediaSource），本次未转换——标注 kind 供降级
      animToFlipbook.set(name, { flipbook: null, loop: !!fam.bLooping, kind: 'video' });
    }
  } catch { /* 损坏文件跳过 */ }
}

// 待机/干杯等视频演出 → 已转换 flipbook 的近似映射（推断·标注于报告）。
// 这些视频未转换，但语义上有对应 flipbook 组，播放层借此降级演出而非纯占位。
const videoFallback = (daName) => {
  if (/Cheer/.test(daName)) return 'PF_FAM_CHEERS_A_TYPEA';
  if (/Puke/.test(daName)) return 'PF_FAM_PUKE_A_02_FRONT';
  if (/Win/.test(daName)) return 'PF_FAM_WIN_A_TYPEA_FRONT';
  return 'PF_FAM_STANDBY_A_TYPEC_02_FRONT'; // 待机家族统一降级到循环待机
};

// ---- CS 脚本解析 ----
// 从 SourceText 提取线性演出流：@PlayFamAnim / @Dialogue ST("...","KEY")，忽略其余指令。
// 推断·中置信：原作事件是漫画/3D 混合演出，本层只还原「台词+梵动画」两要素的相对顺序。
function parseScriptLines(sourceText) {
  const steps = [];
  let currentAnim = null;
  const re = /^[ \t]*@(PlayFamAnim|Dialogue)\b([^\n]*)/gm;
  let m;
  while ((m = re.exec(sourceText)) !== null) {
    const [, cmd, rest] = m;
    if (cmd === 'PlayFamAnim') {
      // 形态：ASSET(DA_FamAnim_X) 或 Bacchus.Anim.Fam.* 或直接文本
      const am = rest.match(/ASSET\((\w+)\)/) || rest.match(/\b(DA_FamAnim_\w+)/);
      if (am) {
        currentAnim = am[1];
      } else {
        // Bacchus.Anim.Fam.MainGame.Cheers 这类 gameplay tag —— 映射命名推断
        const tag = rest.match(/Bacchus\.Anim\.Fam\.[\w.]+/);
        if (tag) {
          const t = tag[0];
          if (/Cheers/.test(t)) currentAnim = 'TAG:Cheers';
          else if (/Win/.test(t)) currentAnim = 'TAG:Win';
          else currentAnim = 'TAG:Standby';
        }
      }
    } else if (cmd === 'Dialogue') {
      const km = rest.match(/ST\("DA_LocalizeTextData_(\w+)",\s*"([^"]+)"\)/);
      if (km) {
        steps.push({ key: km[2], table: km[1], anim: currentAnim });
      }
    }
  }
  return steps;
}

function resolveFlipbook(anim) {
  if (!anim) return { flipbook: null, loop: true };
  if (anim === 'TAG:Cheers') return { flipbook: 'PF_FAM_CHEERS_A_TYPEA', loop: true };
  if (anim === 'TAG:Win') return { flipbook: 'PF_FAM_WIN_A_TYPEA_FRONT', loop: true };
  if (anim === 'TAG:Standby') return { flipbook: 'PF_FAM_STANDBY_A_TYPEC_02_FRONT', loop: true };
  const info = animToFlipbook.get(anim);
  if (!info) return { flipbook: null, loop: true };
  if (info.kind === 'flipbook') return { flipbook: info.flipbook, loop: info.loop };
  return { flipbook: videoFallback(anim), loop: true };
}

// 事件聚合：按事件目录把 CS_EVENT_<id>_NN 的 steps 顺序合并
const events = new Map(); // eventKey(目录名) → lines[]
const scriptsMeta = [];
if (fs.existsSync(eventsRoot)) {
  for (const file of walk(eventsRoot)) {
    const rel = path.relative(eventsRoot, file).replace(/\\/g, '/');
    const dirName = rel.split('/')[0]; // EVENT_010
    const arr = JSON.parse(fs.readFileSync(file, 'utf8'));
    const sa = arr.find((e) => e.Type === 'CBS_ScriptAsset');
    const st = sa?.Properties?.SourceText || '';
    const steps = parseScriptLines(st);
    if (!steps.length) continue;
    const evKey = dirName.replace(/^EVENT_/, 'EVE_');
    if (!events.has(evKey)) events.set(evKey, []);
    const bucket = events.get(evKey);
    for (const s of steps) {
      // 只收剧情文本表（Event/Past/EndingCall）且库里有的 key；SYS_* 等为 UI 文案（实测混杂，过滤）。
      // 例外：EPILOGUE_*（System 表）是 END10 职员表后的尾声台词 —— CS_EVENT_END10_00 实证引用，放行。
      if (!/^(EVE|PAST|END|EPILOGUE)/.test(s.key)) continue;
      const text = textByKey.get(s.key);
      if (!text) continue;
      // 去重：同事件内相邻重复 key（CHOICE 分支重汇合）只留首个（推断·低置信）
      if (bucket.length && bucket[bucket.length - 1].key === s.key) continue;
      const { flipbook, loop } = resolveFlipbook(s.anim);
      bucket.push({ key: s.key, text, anim: s.anim ?? null, flipbook, loop });
    }
    scriptsMeta.push({ script: rel, lines: steps.length });
  }
}

// ---- 职员表合成事件（END10 专属 —— CS_EVENT_END10_00 实证顺序：
//  EVE_END10_010 → @PlayStaffRoll DA_StaffRoll_Ending → EPILOGUE_000_000/010/020）。
//  原作演出为 video_068 滚动字幕视频（2分19秒，bgm210），本事件提供文本行作为
//  字幕数据载荷；UI 层在 video_068 可用时优先播视频，本事件仅作台词/降级字幕。 ----
const staffRollJson = path.join(parsedDataRoot, 'EventScript', 'StaffRoll', 'DA_StaffRoll_Ending.json');
if (fs.existsSync(staffRollJson)) {
  try {
    const arr = JSON.parse(fs.readFileSync(staffRollJson, 'utf8'));
    const entries = arr.find((e) => e.Type === 'BCS_StaffRollDataAsset')?.Properties?.Entries ?? [];
    const lines = [];
    for (const ent of entries) {
      const type = ent.Type?.split('::')[1] ?? '';
      const text = (ent.Text?.LocalizedString ?? '').trim();
      if (!text) continue; // Space 行跳过
      const prefix = type === 'Title' ? 'STAFFROLL_TITLE'
        : type === 'Role' ? 'STAFFROLL_ROLE'
        : 'STAFFROLL_NAME';
      lines.push({ key: `${prefix}_${String(lines.length).padStart(3, '0')}`, text, anim: null, flipbook: null, loop: true });
    }
    if (lines.length > 0) {
      events.set('EVE_STAFFROLL', lines);
    }
  } catch { /* 资产缺失静默跳过 */ }
}

// ---- EPILOGUE 行拆出为独立事件（实证依据）：
//  - END10（CS_EVENT_END10_00）：EVE_END10_010 → @PlayStaffRoll → EPILOGUE_000_* ——
//    职员表在台词与尾声之间，线性合并破坏顺序 → 拆出 EVE_EPILOGUE（000 系）
//  - END100（CS_EVENT_CHALLENGE_100_00）：@ShowEnding 之后 → EPILOGUE_010_*（無音，BGM 指示書 C088 实证）→
//    拆出 EVE_EPILOGUE_CHALLENGE（010 系）
//  触发链接续：END10 → STAFFROLL → EPILOGUE / CHALLENGE_100 → EPILOGUE_CHALLENGE ----
for (const [id, lines] of events) {
  const epilogueLines = lines.filter((l) => l.key.startsWith('EPILOGUE_'));
  if (epilogueLines.length === 0) continue;
  events.set(id, lines.filter((l) => !l.key.startsWith('EPILOGUE_')));
  const target = epilogueLines[0].key.startsWith('EPILOGUE_000') ? 'EVE_EPILOGUE' : 'EVE_EPILOGUE_CHALLENGE';
  const existing = events.get(target) ?? [];
  events.set(target, [...existing, ...epilogueLines]);
}

// 排序稳定化：lines 按 EVE key 的句尾号再排序会破坏跨段交错，
// 保持脚本顺序（实测 EVE_120_00 内 000→060 按序出现，交错是分支合流，取首次出现）。
const outEvents = {};
let totalLines = 0;
for (const [id, lines] of [...events.entries()].sort()) {
  const seen = new Set();
  const uniq = lines.filter((l) => (seen.has(l.key) ? false : (seen.add(l.key), true)));
  outEvents[id] = { id, lines: uniq };
  totalLines += uniq.length;
}

// ---- 一夜情线事件拆分（2026-12-12 EVE_090/100 纵贯线接通） ----
// CS_EVENT_090_00/01 实证脚本结构：EVE_090 是跨「当夜 → 翌晨」两段台本的合并产物
// （_00 当夜 + _01 翌晨谈）。线性播放层按 CS 实证边界拆为三个独立事件：
//  - EVE_090_NIGHT：000/010/020（当夜漫画 —— CS_EVENT_090_00 前半；
//    030 在原作是注释掉的占位 //@Dialogue，管道本就不含）
//  - EVE_090_LUST：035（色欲之魂解放 —— CS_EVENT_090_00 实证 IF !TipAcquired(LustSoul)，
//    仅首次一夜情播；字幕在色欲之魂 flipbook 上出示，演出层 2D 近似）
//  - EVE_090_MORNING：040/050/060（翌晨回吧台后的晨谈 —— CS_EVENT_090_01，另一个台本资产）
// 033/036 是内扉两键文案不进剧情线（原作即非 @Dialogue）。合并体 EVE_090 保留不删（向后兼容）。
// EVE_100 不拆（CS_EVENT_100_00 单台本，000~030 鎖絵四连，线性即正统）。
if (outEvents.EVE_090) {
  const lines = outEvents.EVE_090.lines;
  const pick = (keys) => lines.filter((l) => keys.includes(l.key));
  const night = pick(['EVE_090_000', 'EVE_090_010', 'EVE_090_020']);
  const lust = pick(['EVE_090_035']);
  const morning = pick(['EVE_090_040', 'EVE_090_050', 'EVE_090_060']);
  if (night.length) { outEvents.EVE_090_NIGHT = { id: 'EVE_090_NIGHT', lines: night }; totalLines += night.length; }
  if (lust.length) { outEvents.EVE_090_LUST = { id: 'EVE_090_LUST', lines: lust }; totalLines += lust.length; }
  if (morning.length) { outEvents.EVE_090_MORNING = { id: 'EVE_090_MORNING', lines: morning }; totalLines += morning.length; }
}

const payload = {
  schema: 1,
  generated: new Date().toISOString(),
  notes: '由 tools/build_events_data.mjs 生成。lines 按原作 ChobiScript SourceText 线性提取；anim/flipbook 为最近的 @PlayFamAnim 映射，缺失或视频演出降级到待机/语义近似 flipbook；无任何素材时 UI 降级 emoji。',
  events: outEvents,
};

fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, JSON.stringify(payload, null, 1));
fs.mkdirSync(path.dirname(outNative), { recursive: true });
fs.writeFileSync(outNative, JSON.stringify(payload));

console.log(`events: ${Object.keys(outEvents).length}, lines: ${totalLines}`);
console.log('anim assets resolved:', animToFlipbook.size, 'flipbook folders:', flipbookFolders.size);
console.log('out:', outFile);
for (const [id, ev] of Object.entries(outEvents)) {
  console.log(` ${id}: ${ev.lines.length} lines, first=${ev.lines[0]?.key}`);
}
