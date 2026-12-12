import fs from 'node:fs';
import path from 'node:path';

// --- paths (same style as build_game_data.mjs, but tolerant of cwd) ---
function resolveRoot(rel) {
  // prefer ./extracted/... when run inside ios_port, fall back to ios_port/... when run at repo root
  const a = path.resolve(rel);
  if (fs.existsSync(a)) return a;
  return path.resolve('ios_port', rel);
}
const parsedRoot = resolveRoot('extracted/parsed_data');
const extractedDir = path.resolve('extracted');
const outCatalog = path.join(extractedDir, 'semantics-catalog.json');
const outReport = path.join(extractedDir, 'semantics-catalog-report.md');
const outGenerated = path.resolve('app/src/generated/semanticsCatalog.json');

function walk(dir, results = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, results);
    else if (entry.isFile() && entry.name.endsWith('.json')) results.push(full);
  }
  return results;
}

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

function assetBaseName(ref) {
  if (!ref) return null;
  const raw = typeof ref === 'string' ? ref : (ref.AssetPathName || ref.ObjectPath || ref.ObjectName || '');
  if (!raw) return null;
  const cleaned = raw.replace(/^.*'([^']+)'.*$/, '$1').split('.')[0];
  const parts = cleaned.split('/');
  return parts[parts.length - 1] || null;
}

function camelize(key) {
  // "Additional Skill Item Data Assets" -> "additionalSkillItemDataAssets"
  const parts = key.split(/[^A-Za-z0-9]+/).filter(Boolean);
  if (parts.length === 0) return key;
  return parts.map((p, i) => {
    const low = p.charAt(0).toLowerCase() + p.slice(1);
    return i === 0 ? low : p.charAt(0).toUpperCase() + p.slice(1);
  }).join('');
}

const allFiles = walk(parsedRoot);
const byName = new Map();
for (const file of allFiles) {
  byName.set(path.basename(file, '.json'), file);
}

// ---------- localization ----------
const locTables = new Map();
for (const [name, file] of byName.entries()) {
  if (!name.startsWith('DA_LocalizeTextData_')) continue;
  const arr = readJson(file);
  const props = arr[0]?.Properties;
  if (!props?.Languages || !props?.LocalizeTexts) continue;
  const zhIdx = props.Languages.indexOf('zh-hans');
  const enIdx = props.Languages.indexOf('en');
  const jaIdx = props.Languages.indexOf('ja');
  const map = new Map();
  for (const item of props.LocalizeTexts) {
    const texts = item.Texts || [];
    const text = (zhIdx >= 0 && texts[zhIdx]) || (enIdx >= 0 && texts[enIdx]) || (jaIdx >= 0 && texts[jaIdx]) || '';
    map.set(item.Key, text);
  }
  locTables.set(name, map);
}

function loc(field, fallback = '') {
  if (!field) return fallback;
  if (typeof field === 'string') return field;
  const table = locTables.get(field.TableId);
  if (table && field.Key && table.has(field.Key)) return table.get(field.Key);
  return field.LocalizedString || field.SourceString || field.Key || fallback;
}

// ---------- helpers ----------
// effect instances inside an asset file: name -> export entry
function effectIndex(exportsArr) {
  const idx = new Map();
  for (const e of exportsArr.slice(1)) {
    if (e?.Name) idx.set(e.Name, e);
  }
  return idx;
}

function refInstanceName(ref) {
  // "BP_Xxx_C'DA_Asset:BP_Xxx_C_1'" -> BP_Xxx_C_1
  if (!ref) return null;
  const raw = typeof ref === 'string' ? ref : (ref.ObjectName || '');
  const m = raw.match(/'([^']+)'/)?.[1] || raw;
  if (m.includes(':')) return m.split(':').pop();
  return null;
}

function refClassName(ref) {
  // ObjectName looks like "BP_Xxx_C'DA_Asset:BP_Xxx_C_1'" — class is the part before the first apostrophe
  if (!ref) return null;
  const raw = typeof ref === 'string' ? ref : (ref.ObjectName || '');
  if (!raw) return null;
  const before = raw.split("'")[0];
  return before || null;
}

function classRefName(ref) {
  // ObjectName looks like "Class'BCS_FamSkillAbility_MultiplyGlassAlcohol'" — want inner name
  if (!ref) return null;
  const raw = typeof ref === 'string' ? ref : (ref.ObjectName || '');
  const inner = raw.match(/'([^']+)'/)?.[1];
  if (inner) return inner.split('.')[0].split('/').pop();
  return raw ? raw.split('/').pop().split('.')[0] : null;
}

function normalizeProps(props) {
  if (!props) return { raw: {}, aliased: {} };
  const raw = {};
  const aliased = {};
  for (const [k, v] of Object.entries(props)) {
    raw[k] = normalizeValue(v);
    const alias = camelize(k);
    if (!(alias in aliased)) aliased[alias] = raw[k];
  }
  return { raw, aliased };
}

function normalizeValue(v) {
  if (v == null) return v;
  if (Array.isArray(v)) return v.map(normalizeValue);
  if (typeof v === 'object') {
    if (v.AssetPathName || v.ObjectPath || v.ObjectName) {
      // reference — record asset/class base name plus full path
      // prefer inner apostrophe-quoted object/class name (e.g. Class'BCS_Foo' or BP_X'DA_A:BP_X_1')
      let refName = null;
      const on = typeof v === 'object' ? (v.ObjectName || '') : '';
      const inner = on.match(/'([^']+)'/)?.[1];
      if (inner) {
        // for "DA_Asset:Instance" form take class part before apostrophe; otherwise inner simple name
        refName = inner.includes(':') ? on.split("'")[0] : inner.split('/').pop().split('.')[0];
      }
      if (!refName) refName = assetBaseName(v);
      return { $ref: refName, path: v.AssetPathName || v.ObjectPath || v.ObjectName };
    }
    const out = {};
    for (const [k2, v2] of Object.entries(v)) out[k2] = normalizeValue(v2);
    return out;
  }
  return v;
}

// ---------- 1. player skills ----------
const playerSkills = [];
const skillEffectClassStats = new Map();
for (const [name, file] of [...byName.entries()].sort()) {
  if (!/^DA_SkillItemV2_\d+$/.test(name)) continue;
  const exportsArr = readJson(file);
  const props = exportsArr[0]?.Properties;
  if (!props) continue;
  const idx = effectIndex(exportsArr);

  const ranks = [];
  for (const entry of props.SkillDataMap || []) {
    const skillType = String(entry.Key || '').split('::').pop();
    const v = entry.Value || {};
    for (const rankEntry of v.RankDataMap || []) {
      const rank = Number(rankEntry.Key);
      const effects = (rankEntry.Value?.SkillEffects || []).map((ref) => {
        const instName = refInstanceName(ref);
        const className = refClassName(ref);
        const inst = instName ? idx.get(instName) : null;
        const norm = normalizeProps(inst?.Properties);
        skillEffectClassStats.set(className, (skillEffectClassStats.get(className) || 0) + 1);
        return {
          effectClass: className,
          instanceName: instName,
          exportType: inst?.Type || null,
          parameters: norm.raw,
          parametersCamel: norm.aliased,
        };
      });
      ranks.push({
        rank,
        skillType,
        descriptionMain: loc(rankEntry.Value?.SkillDescriptionMain, ''),
        descriptionSub: loc(rankEntry.Value?.SkillDescriptionSub, ''),
        effects,
      });
    }
    // capture script refs once per skill-type entry
    var scriptRefs = {
      skillType,
      skillScript: assetBaseName(v.SkillScript),
      reactionScript: assetBaseName(v.ReactionScript),
      afterCheerScript: assetBaseName(v.AfterCheerScript),
      skillVideo: assetBaseName(v.SkillVideo),
      bForceMoveToSelectGlass: Boolean(v.bForceMoveToSelectGlass),
    };
  }

  playerSkills.push({
    asset: name,
    id: props.SkillItemID ?? 0,
    name: loc(props.ItemName, name),
    requiredAlcohol: props.RequiredAlcohol ?? 0,
    rankRequiredAlcohol: props.RankRequiredAlcohol ?? [],
    randomDrawRate: props.RandomDrawRate ?? 0,
    handCountDrawDecay: props.HandCountDrawDecay ?? null,
    bForceMoveToSelectGlass: scriptRefs?.bForceMoveToSelectGlass ?? false,
    bRequiresUnopenedGlass: Boolean(props.bRequiresUnopenedGlass),
    icon: assetBaseName(props.Icon),
    scripts: scriptRefs || null,
    ranks: ranks.sort((a, b) => a.rank - b.rank),
    otherProperties: Object.fromEntries(
      Object.entries(props)
        .filter(([k]) => !['SkillItemID','ItemName','RequiredAlcohol','RankRequiredAlcohol','RandomDrawRate','HandCountDrawDecay','SkillDataMap','Icon','bRequiresUnopenedGlass'].includes(k))
        .map(([k, v]) => [k, normalizeValue(v)])
    ),
  });
}
playerSkills.sort((a, b) => a.id - b.id);

// ---------- 2. fam skills ----------
const famSkills = [];
for (const [name, file] of [...byName.entries()].sort()) {
  if (!/^DA_FamSkillItem_/.test(name)) continue;
  const exportsArr = readJson(file);
  const props = exportsArr[0]?.Properties;
  if (!props) continue;
  const idx = effectIndex(exportsArr);
  const entries = [];
  for (const entry of props.SkillDataMap || []) {
    const v = entry.Value || {};
    const rankList = (v.RankDataMap || []).map((rankEntry) => ({
      rank: Number(rankEntry.Key),
      descriptionMain: loc(rankEntry.Value?.SkillDescriptionMain, ''),
      effects: (rankEntry.Value?.SkillEffects || []).map((ref) => {
        const instName = refInstanceName(ref);
        const inst = instName ? idx.get(instName) : null;
        const norm = normalizeProps(inst?.Properties);
        const famAbilityClass = inst?.Properties?.FamAbilityClass
          ? classRefName(inst.Properties.FamAbilityClass)
          : null;
        return {
          effectClass: refClassName(ref) || inst?.Type || null,
          instanceName: instName,
          famAbilityClass,
          eventMagnitude: inst?.Properties?.EventMagnitude ?? null,
          parameters: norm.raw,
          parametersCamel: norm.aliased,
        };
      }),
    }));
    entries.push({
      skillType: String(entry.Key || '').split('::').pop(),
      skillScript: assetBaseName(v.SkillScript),
      reactionScript: assetBaseName(v.ReactionScript),
      bForceMoveToSelectGlass: Boolean(v.bForceMoveToSelectGlass),
      ranks: rankList.sort((a, b) => a.rank - b.rank),
    });
  }
  famSkills.push({
    asset: name,
    id: props.SkillItemID ?? 0,
    name: loc(props.ItemName, name),
    cutInCategory: String(props.CutInCategory || '').split('::').pop() || null,
    icon: assetBaseName(props.Icon),
    skillDataMap: entries,
  });
}
famSkills.sort((a, b) => a.id - b.id);

// ---------- 3. souls ----------
const souls = [];
const soulFieldSet = new Set();
const soulNestedFieldSets = {};
const nextRoundEffectStats = new Map();
for (const [name, file] of [...byName.entries()].sort()) {
  if (!name.startsWith('DA_Soul_')) continue;
  const arr = readJson(file);
  const props = arr[0]?.Properties;
  if (!props) continue;
  for (const k of Object.keys(props)) soulFieldSet.add(k);

  const nested = {};
  for (const group of ['NextRoundEffect', 'PassiveEffect', 'AcquireEffect', 'AppearCondition']) {
    if (props[group] && typeof props[group] === 'object') {
      if (!soulNestedFieldSets[group]) soulNestedFieldSets[group] = new Set();
      for (const k of Object.keys(props[group])) soulNestedFieldSets[group].add(k);
      nested[group] = normalizeValue(props[group]);
    }
  }
  const nre = props.NextRoundEffect || {};
  for (const k of Object.keys(nre)) {
    nextRoundEffectStats.set(k, (nextRoundEffectStats.get(k) || 0) + 1);
  }

  souls.push({
    asset: name,
    id: props.SoulID || name,
    category: String(props.Category || '').split('::').pop() || 'Common',
    name: loc(props.SoulName, ''),
    descriptionMain: loc(props.DescriptionMain, ''),
    descriptionSub: loc(props.DescriptionSub, ''),
    acceptDescription: loc(props.AcceptDescription, ''),
    choiceAcceptText: loc(props.ChoiceAcceptText, ''),
    choiceRejectText: loc(props.ChoiceRejectText, ''),
    locTableIds: {
      name: props.SoulName?.TableId || null,
      descriptionMain: props.DescriptionMain?.TableId || null,
      descriptionSub: props.DescriptionSub?.TableId || null,
    },
    requiredCoin: props.RequiredCoin ?? 0,
    drawWeight: props.DrawWeight ?? null,
    drawSeriesID: props.DrawSeriesID || null,
    appearOn: typeof props.AppearOn === 'string' ? props.AppearOn.split('::').pop() : null,
    bGuaranteedWhenAvailable: props.bGuaranteedWhenAvailable ?? null,
    fixedSpotCandidates: (props.FixedSpotCandidates || []).map((c) => normalizeValue(c)),
    acquireScript: assetBaseName(props.AcquireScript),
    iconFlipbook: assetBaseName(props.IconFlipbook),
    menuIconFlipbook: assetBaseName(props.MenuIconFlipbook),
    ...nested,
  });
}

// ---------- 4. drinks ----------
const drinks = [];
const drinkFieldSet = new Set();
for (const [name, file] of [...byName.entries()].sort()) {
  if (!name.startsWith('DA_Drink_')) continue;
  const arr = readJson(file);
  const props = arr[0]?.Properties;
  if (!props) continue;
  for (const k of Object.keys(props)) drinkFieldSet.add(k);
  drinks.push({
    asset: name,
    id: props.DrinkID ?? 0,
    name: loc(props.DrinkName, name),
    alcohol: props.Alcohol ?? 0,
    tp: props.TP ?? 0,
    icon: assetBaseName(props.Icon),
    additionalSkills: (props.AdditionalSkills || []).map((s) => ({
      skill: assetBaseName(s.Skill),
      weight: s.Weight ?? 1,
    })),
    // every other field, discovered not assumed
    otherProperties: Object.fromEntries(
      Object.entries(props)
        .filter(([k]) => !['DrinkID','DrinkName','Alcohol','TP','Icon','AdditionalSkills'].includes(k))
        .map(([k, v]) => [k, normalizeValue(v)])
    ),
  });
}
drinks.sort((a, b) => a.id - b.id);

// ---------- 5. main game rule ----------
const mainRuleFile = byName.get('DA_MainGameRule');
const mainRuleRaw = mainRuleFile ? readJson(mainRuleFile)[0]?.Properties || {} : {};
const mainRuleFieldSet = Object.keys(mainRuleRaw);
const mainRule = {};
for (const [k, v] of Object.entries(mainRuleRaw)) {
  mainRule[camelize(k)] = normalizeValue(v);
  mainRule[k] = normalizeValue(v); // keep original spelling too
}

// ---------- 6. levels ----------
const levels = [];
const levelFieldSet = new Set();
for (const [name, file] of [...byName.entries()].sort()) {
  if (!/^DA_GameLevel_\d+$/.test(name)) continue;
  const props = readJson(file)[0]?.Properties;
  if (!props) continue;
  for (const k of Object.keys(props)) levelFieldSet.add(k);
  levels.push({
    asset: name,
    levelIndex: props.LevelIndex ?? null,
    rounds: (props.Rounds || []).map((r, idx) => ({
      roundIndex: idx + 1,
      internalLevel: r.InternalLevel ?? null,
      famAlcoholMax: r.FamAlcoholMax ?? null,
      famTableLevel: r.FamTableLevel ?? null,
      rerollCostBaseOverride: r.RerollCostBaseOverride ?? null,
    })),
    rerollCostBase: props.RerollCostBase ?? null,
    advanceCondition: normalizeValue(props.AdvanceCondition),
    battleBgmByAlcohol: (props.BattleBGMByAlcohol || []).map((b) => ({
      minAlcohol: b.MinAlcohol ?? 0,
      sound: assetBaseName(b.Sound),
    })),
    searchBgm: assetBaseName(props.SearchBGM),
    famSkillItems: (props.FamSkillItems || []).map((f) => ({
      skill: assetBaseName(f.SkillItem),
      weight: f.Weight ?? 1,
      weightScaling: String(f.WeightScaling || '').split('::').pop() || null,
      changeCost: f.ChangeCost ?? 0,
    })),
    famSkillComboBaseChance: props.FamSkillComboBaseChance ?? null,
    famSkillCombos: normalizeValue(props.FamSkillCombos),
    keyItemsLostOnLevelStart: (props.KeyItemsLostOnLevelStart || []).map(assetBaseName).filter(Boolean),
    // 原始结构为 struct 数组：[{ LevelWinCount, KeyItems: [资产引用…] }]——胜场数达标后归还钥匙
    keyItemsReturnedOnWin: (props.KeyItemsReturnedOnWin || []).map((e) => ({
      levelWinCount: e?.LevelWinCount ?? null,
      keyItems: (e?.KeyItems || []).map(assetBaseName).filter(Boolean),
    })).filter((e) => e.levelWinCount !== null && e.keyItems.length > 0),
    levelLook: assetBaseName(props.LevelLook),
    searchFamTexture: assetBaseName(props.SearchFamTexture),
  });
}

// ---------- 6b. player level table（DT_PlayerLevelStatus） ----------
// 该表是 DataTable 而非 DataAsset，parse 产物在 extracted/bytecode/bcs（非 parsed_data）。
// 20 行：XPToThisLevel（普通列 row[+8]）/ XPToThisLevelHard（困难列 row[+0xc]，负数回退普通列）
// + 六项参数 AlcoholMax/TrickCount/HandLimit/LP/SoulCapacity/SoulVariety（reverse §20-25 实证）。
const playerLevels = [];
{
  const candidates = [];
  // parsed_data 优先（若未来进主管道），bytecode/bcs 兜底
  const walkAll = walk(path.join(parsedRoot, 'PUKEY_GODDESS_SHOT_TRICK'), []);
  for (const f of walkAll) {
    if (path.basename(f) === 'DT_PlayerLevelStatus.json') candidates.push(f);
  }
  const bcsRoot = path.join(extractedDir, 'bytecode', 'bcs');
  if (fs.existsSync(bcsRoot)) {
    for (const f of walk(bcsRoot, [])) {
      if (path.basename(f) === 'DT_PlayerLevelStatus.json') candidates.push(f);
    }
  }
  const file = candidates[0];
  if (file) {
    const arr = readJson(file);
    const rows = arr[0]?.Rows || {};
    for (const [rowName, row] of Object.entries(rows)) {
      const lv = Number(rowName);
      if (!Number.isFinite(lv)) continue;
      playerLevels.push({
        level: lv,
        xpToThisLevel: row.XPToThisLevel ?? 0,
        xpToThisLevelHard: row.XPToThisLevelHard ?? -1,
        alcoholMax: row.AlcoholMax ?? 0,
        trickCount: row.TrickCount ?? 0,
        handLimit: row.HandLimit ?? 0,
        lp: row.LP ?? 0,
        soulCapacity: row.SoulCapacity ?? 0,
        soulVariety: row.SoulVariety ?? 0,
      });
    }
    playerLevels.sort((a, b) => a.level - b.level);
  }
}

// ---------- write catalog ----------
const catalog = {
  generatedAt: new Date().toISOString(),
  source: 'UE5.8 cooked DataAssets parsed via CUE4Parse + Mappings.usmap (extraction only, semantics not interpreted)',
  playerSkills,
  famSkills,
  souls,
  playerLevels,
  drinks,
  mainRule,
  levels,
  discoveredFieldSets: {
    souls: [...soulFieldSet].sort(),
    soulNested: Object.fromEntries(Object.entries(soulNestedFieldSets).map(([g, s]) => [g, [...s].sort()])),
    drinks: [...drinkFieldSet].sort(),
    mainRule: [...mainRuleFieldSet].sort(),
    levels: [...levelFieldSet].sort(),
    playerSkillEffectClasses: [...skillEffectClassStats.keys()].sort(),
  },
};
fs.mkdirSync(extractedDir, { recursive: true });
fs.writeFileSync(outCatalog, JSON.stringify(catalog, null, 2), 'utf8');
fs.mkdirSync(path.dirname(outGenerated), { recursive: true });
fs.writeFileSync(outGenerated, JSON.stringify(catalog, null, 2), 'utf8');

// ---------- report ----------
const lines = [];
lines.push('# 语义提取目录报告（semantics catalog）');
lines.push('');
lines.push(`生成时间：${catalog.generatedAt}`);
lines.push('');
lines.push('## 资产统计');
lines.push(`- 玩家技能（DA_SkillItemV2_*）：${playerSkills.length}`);
lines.push(`- 女神规则技能（DA_FamSkillItem_*）：${famSkills.length}`);
lines.push(`- 灵魂（DA_Soul_*）：${souls.length}`);
lines.push(`- 酒（DA_Drink_*）：${drinks.length}`);
lines.push(`- 关卡（DA_GameLevel_*）：${levels.length}`);
lines.push(`- 玩家等级表（DT_PlayerLevelStatus）：${playerLevels.length} 行`);
if (playerLevels.length > 0) {
  lines.push('');
  lines.push('## 玩家等级表摘要（lv: 普通XP/困难XP → 醉意上限/手牌/诡卡/LP/灵魂容量/灵魂种类）');
  for (const pl of playerLevels) {
    lines.push(`- L${pl.level}: ${pl.xpToThisLevel}/${pl.xpToThisLevelHard} → ${pl.alcoholMax}/${pl.handLimit}/${pl.trickCount}/${pl.lp}/${pl.soulCapacity}/${pl.soulVariety}`);
  }
}
lines.push(`- 本地化表：${locTables.size} 张`);
lines.push('');
lines.push('## 发现的字段全集');
lines.push(`- 灵魂字段：${[...soulFieldSet].sort().join('、')}`);
for (const [g, s] of Object.entries(soulNestedFieldSets)) {
  lines.push(`  - ${g} 子字段：${[...s].sort().join('、')}`);
}
lines.push(`- 酒字段：${[...drinkFieldSet].sort().join('、')}`);
lines.push(`- 主规则字段：${[...mainRuleFieldSet].sort().join('、')}`);
lines.push(`- 关卡字段：${[...levelFieldSet].sort().join('、')}`);
lines.push('');
lines.push('## 玩家技能效果链摘要');
for (const sk of playerSkills) {
  lines.push(`### ${sk.id}. ${sk.name}（${sk.asset}）`);
  lines.push(`- RequiredAlcohol=${sk.requiredAlcohol}，RankRequiredAlcohol=[${sk.rankRequiredAlcohol.join(', ')}]，RandomDrawRate=${sk.randomDrawRate}，HandCountDrawDecay=${sk.handCountDrawDecay}，bForceMoveToSelectGlass=${sk.bForceMoveToSelectGlass}`);
  if (sk.scripts?.skillScript) lines.push(`- 脚本：${sk.scripts.skillScript} / 反应：${sk.scripts.reactionScript || '无'}`);
  for (const r of sk.ranks) {
    const effDesc = r.effects.map((e) => {
      const params = Object.entries(e.parameters)
        .map(([k, v]) => `${k}=${typeof v === 'object' ? JSON.stringify(v) : v}`)
        .join(' ');
      return `${e.effectClass}${params ? `(${params})` : ''}`;
    }).join(' + ') || '（无效果引用）';
    lines.push(`- Rank ${r.rank}：${effDesc}`);
    if (r.descriptionMain) lines.push(`  - 描述：${r.descriptionMain.replace(/\n/g, ' / ')}`);
  }
  lines.push('');
}
lines.push('## 女神规则技能摘要');
for (const fs2 of famSkills) {
  const effs = fs2.skillDataMap.flatMap((e) => e.ranks.flatMap((r) => r.effects.map((fx) =>
    `${fx.famAbilityClass || fx.effectClass}${fx.eventMagnitude != null ? `×${fx.eventMagnitude}` : ''}`)));
  lines.push(`- ${fs2.id}. ${fs2.name}（${fs2.cutInCategory}）：${effs.join(' + ') || '无效果'}`);
  const desc = fs2.skillDataMap[0]?.ranks[0]?.descriptionMain;
  if (desc) lines.push(`  - ${desc.replace(/\n/g, ' / ')}`);
}
lines.push('');
lines.push('## 灵魂效果分布统计');
lines.push('NextRoundEffect 各字段出现次数（共 ' + souls.length + ' 个灵魂）：');
for (const [k, c] of [...nextRoundEffectStats.entries()].sort((a, b) => b[1] - a[1])) {
  lines.push(`- ${k}：${c}`);
}
const passiveCount = souls.filter((s) => s.PassiveEffect).length;
const acquireCount = souls.filter((s) => s.AcquireEffect).length;
const appearCondCount = souls.filter((s) => s.AppearCondition).length;
lines.push(`- 含 PassiveEffect 的灵魂：${passiveCount}`);
lines.push(`- 含 AcquireEffect 的灵魂：${acquireCount}`);
lines.push(`- 含 AppearCondition 的灵魂：${appearCondCount}`);
lines.push('');
lines.push('## 对照线索与未知语义');
lines.push('以下内容仅做结构化提取，语义仍未知，留待人工对照或反编译确认：');
lines.push('- SkillEffect 蓝图类的触发时机与结算顺序在字节码中（BP_SkillEffect_*），数据资产只携带参数，不含逻辑。');
lines.push('- BCS_FamSkillAbility_* 能力类（如 MultiplyGlassAlcohol）的具体作用在 C++ 代码中，仅有类名与 EventMagnitude 数值。');
lines.push('- EventMagnitude 的乘法/加法语义未知（如 ×2 是倍率还是增量）。');
lines.push('- 灵魂 PassiveEffect / NextRoundEffect 的叠加规则（加法？乘法？取最大？）未知。');
lines.push('- DA_MainGameRule 的 GameLevelDatas、PlayerLevelDataTable、FamSkillItemDataAssets 等为引用类字段，仅记录资产名。');
lines.push('- TrickTax 未出现在主规则中，仅在 DA_FamSkillItem_0019 中作为引用（可能为女神技能内部的扣税机制）；RerollCost 以关卡级 RerollCostBase / RerollCostBaseOverride 存在。');
lines.push('- SkillScript/ReactionScript 为 CBS_ScriptAsset 剧情脚本，触发台词逻辑需另解。');
lines.push('- 部分本地化 key 缺失或被遮蔽（占位符形式），此类文本以 key 原文回填。');
lines.push('- HandCountDrawDecay / WeightScaling / bAlcoholFollowsBartender 等字段的确切数学含义未知。');
fs.writeFileSync(outReport, lines.join('\n'), 'utf8');

console.log(JSON.stringify({
  outCatalog,
  outGenerated,
  outReport,
  playerSkills: playerSkills.length,
  famSkills: famSkills.length,
  souls: souls.length,
  drinks: drinks.length,
  levels: levels.length,
  soulFields: soulFieldSet.size,
  drinkFields: drinkFieldSet.size,
  mainRuleFields: mainRuleFieldSet.length,
  effectClasses: skillEffectClassStats.size,
}, null, 2));
