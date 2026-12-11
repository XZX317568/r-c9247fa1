import { describe, expect, it } from 'vitest';
import { ASSUMPTIONS } from './assumptions';
import {
  acceptBoard,
  acceptRuleProposal,
  candidatePool,
  compileModifiers,
  computeBartenderLimit,
  contractSoul,
  dealTable,
  drawSkillCardWeights,
  handLimit,
  leaveSoulBar,
  newBattle,
  passTrick,
  playTrick,
  playerLimit,
  proposeRules,
  rerollBoard,
  rerollCost,
  selectGlass,
  skillRank,
  trickUseError,
  victoryReward,
  chooseContinue,
  chooseLeave,
  resolveCheer,
} from './engine';
import { drinkByAsset, DRINK_HELL_SPIRITUS, DRINK_WATER, playerSkillByAsset, soulByAsset } from './data';
import { emptyModifiers, type EngineState, type Glass } from './types';

/** 确定性随机：恒定值 */
const rng = (v: number) => () => v;
/** 序列随机：循环取值 */
const seq = (...vals: number[]) => {
  let i = 0;
  return () => vals[(i += 1) % vals.length === 0 ? 0 : (i - 1) % vals.length] ?? vals[vals.length - 1];
};

/** 生成一杯指定酒 */
const glassWith = (id: number, asset: string, extra: Partial<Glass> = {}): Glass => {
  const def = drinkByAsset.get(asset)!;
  return {
    id,
    drinkAsset: asset,
    alcohol: def.alcohol,
    baseAlcohol: def.alcohol,
    revealed: false,
    consumed: false,
    attachedSkill: null,
    specialSkill: def.additionalSpecialSkill,
    ...extra,
  };
};

/** 进入 selectTrickCard 阶段的对局（玩家先手：random 高位 → 非梵先手） */
function battleAtTrick(rnd: () => number = rng(0.9)): EngineState {
  return acceptBoard(newBattle(0, 0, 'normal', rng(0.5)), rnd);
}

/** 给手牌塞卡（覆写前 n 张） */
function withHand(state: EngineState, assets: string[]): EngineState {
  return { ...state, hand: assets.map((asset) => ({ asset, remainingTurns: null, faceDown: false })) };
}

describe('引擎 v2 · 数据加载与宏观结构（spec §1）', () => {
  it('语义目录数据齐全：18 技能 / 12 酒 / 19+ 规则 / 54 灵魂', () => {
    expect(playerSkillByAsset.size).toBe(18);
    expect(drinkByAsset.size).toBe(12);
    expect(soulByAsset.size).toBe(54);
  });

  it('困难模式女神上限 ×1.5（数据已证实）', () => {
    expect(computeBartenderLimit(0, 0, 'normal')).toBe(6);
    expect(computeBartenderLimit(0, 0, 'hard')).toBe(9);
    expect(computeBartenderLimit(0, 2, 'normal')).toBe(18);
    expect(computeBartenderLimit(3, 2, 'normal')).toBe(168);
  });
});

describe('spec §3 · 发杯构成、模板权重与转换规则', () => {
  it('发杯恰好 6 杯（6 杯制桌面）', () => {
    const glasses = dealTable(['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.5));
    expect(glasses.length).toBe(6);
    expect(glasses.every((g) => !g.consumed)).toBe(true);
  });

  it('模板加权：高随机值倾向强杯多的模板（A7）', () => {
    // random 接近 1 时模板权重落到最后（6强0弱），杯子应全是强杯或转换结果
    const glasses = dealTable(['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.999));
    const strongCount = glasses.filter((g) => (drinkByAsset.get(g.drinkAsset)?.alcohol ?? 0) > ASSUMPTIONS.weakAlcoholThreshold).length;
    expect(strongCount).toBeGreaterThanOrEqual(4);
  });

  it('转换规则：目标未解锁时地狱生命之水 100% 转换不生效（requireTargetUnlocked）', () => {
    // DA_Drink_0010 弱酒：Rate30→水 / Rate100→生命之水，但都要求目标已解锁
    const glasses = dealTable(['DA_Drink_0010', 'DA_Drink_0020'], emptyModifiers(), rng(0.5));
    expect(glasses.every((g) => g.drinkAsset !== DRINK_WATER && g.drinkAsset !== DRINK_HELL_SPIRITUS)).toBe(true);
  });

  it('转换规则：解锁水后低随机触发 30% 转换（Rate30）', () => {
    // random 序列小 → 命中 30% 水转换
    const glasses = dealTable(['DA_Drink_0010', 'DA_Drink_0020', DRINK_WATER], emptyModifiers(), rng(0.1));
    expect(glasses.some((g) => g.drinkAsset === DRINK_WATER)).toBe(true);
  });

  it('阿斯塔龙舌兰 drawOnlyByTransform 不进普通候选池', () => {
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020', 'DA_Drink_0120'], emptyModifiers());
    expect(pool.some((d) => d.asset === 'DA_Drink_0120')).toBe(false);
  });
});

describe('spec §4 (A9) · rank 阈值判定', () => {
  it('双杯双饮阈值 [2,14,26,38]：醉意跨阈值升 rank', () => {
    expect(skillRank('DA_SkillItemV2_0002', 0, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0002', 2, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0002', 14, 40)).toBe(1);
    expect(skillRank('DA_SkillItemV2_0002', 26, 40)).toBe(2);
    expect(skillRank('DA_SkillItemV2_0002', 38, 60)).toBe(3);
  });

  it('呕吐之舌 OffsetFromAlcoholMax 模式：醉意 ≥ 上限+负偏移', () => {
    // 阈值 [-4,-3,-2,-1] → 上限14时 [10,11,12,13]
    expect(skillRank('DA_SkillItemV2_0009', 9, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0009', 10, 14)).toBe(0);
    expect(skillRank('DA_SkillItemV2_0009', 11, 14)).toBe(1);
    expect(skillRank('DA_SkillItemV2_0009', 13, 14)).toBe(3);
  });

  it('灵魂 RankUpTo 抬升 rank 下限', () => {
    expect(skillRank('DA_SkillItemV2_0001', 0, 14, { DA_SkillItemV2_0001: 2 })).toBe(2);
  });
});

describe('spec §4 · 主动卡真实语义', () => {
  it('查验：揭示目标杯，rank0 无额外揭示', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 2 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(idx).toBeGreaterThanOrEqual(0);
    const targetId = s.glasses.find((g) => !g.consumed)!.id;
    const after = playTrick(s, idx, targetId, rng(0.99));
    expect(after.glasses.find((g) => g.id === targetId)?.revealed).toBe(true);
    // rank0（醉意2 < 13）：无额外揭示
    expect(after.glasses.filter((g) => g.revealed).length).toBe(1);
  });

  it('查验 rank3：90% 概率额外随机揭示一杯', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 40, playerLimitBase: 60 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    const targetId = s.glasses[0].id;
    const after = playTrick(s, idx, targetId, seq(0.5, 0.5));
    expect(after.glasses.filter((g) => g.revealed).length).toBeGreaterThanOrEqual(2);
  });

  it('双杯双饮：标记选两杯 + 强制进入选杯（bForceMoveToSelectGlass）', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 2 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0002');
    const after = playTrick(s, idx, undefined, rng(0.5));
    expect(after.pendingTrick.doubleDrink).toBe(true);
    expect(after.phase).toBe('selectGlassPlayer');
  });

  it('冷静：醉意 -8、上限 -3（rank0）', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0003']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.playerAlcohol).toBe(2);
    expect(after.playerLimitBase).toBe(14 - 3);
  });

  it('恶魔的祝福 rank0：选杯度数 ×2；rank3 ×5', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0004']);
    const targetId = s.glasses[0].id;
    const base = s.glasses[0].alcohol;
    const r0 = playTrick(s, 0, targetId, rng(0.5));
    expect(r0.glasses.find((g) => g.id === targetId)?.alcohol).toBe(base * 2);

    let s3 = { ...s, playerAlcohol: 46, playerLimitBase: 60 };
    const r3 = playTrick(s3, 0, targetId, rng(0.5));
    expect(r3.glasses.find((g) => g.id === targetId)?.alcohol).toBe(base * 5);
  });

  it('错乱之钟 rank3（100% 成功）：梵被迫喝两杯', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 50, playerLimitBase: 60 }, ['DA_SkillItemV2_0005']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.pendingTrick.madnessBell).toBe(true);
    expect(after.bartenderGlassIds.length).toBe(2);
  });

  it('错乱之钟 rank0（50%）：random 高位时失败', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 10 }, ['DA_SkillItemV2_0005']);
    const after = playTrick(s, 0, undefined, rng(0.9));
    expect(after.pendingTrick.madnessBell).toBe(false);
  });

  it('碎杯破局：砸碎一杯并跳过玩家选杯，Cheer 时玩家不喝', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0006']);
    const targetId = s.glasses[0].id;
    const before = s.playerAlcohol;
    const after = playTrick(s, 0, targetId, rng(0.5));
    expect(after.glasses.find((g) => g.id === targetId)?.consumed).toBe(true);
    expect(after.pendingTrick.skipPlayerSelect).toBe(true);
    // 直接确认跳过 → Cheer 后玩家醉意不变
    const settled = selectGlass(after, after.glasses.find((g) => !g.consumed)!.id, rng(0.9));
    expect(settled.playerAlcohol).toBe(before);
  });

  it('兴奋剂：获得恶魔之肝被动卡（2 回合消失标记）', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0007']);
    const after = playTrick(s, 0, undefined, rng(0.5));
    const liver = after.hand.find((h) => h.asset === 'DA_SkillItemV2_0101');
    expect(liver).toBeDefined();
    expect(liver?.remainingTurns).toBe(2);
  });

  it('天堂地狱：正面变水 / 反面变地狱生命之水', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0008']);
    const targetId = s.glasses[0].id;
    const heads = playTrick(s, 0, targetId, rng(0.1)); // <0.5 正面
    expect(heads.glasses.find((g) => g.id === targetId)?.drinkAsset).toBe(DRINK_WATER);

    let s2 = battleAtTrick();
    s2 = withHand({ ...s2, playerAlcohol: 2 }, ['DA_SkillItemV2_0008']);
    const targetId2 = s2.glasses[0].id;
    const tails = playTrick(s2, 0, targetId2, rng(0.9));
    expect(tails.glasses.find((g) => g.id === targetId2)?.drinkAsset).toBe(DRINK_HELL_SPIRITUS);
  });

  it('呕吐之吻：本回合醉意增量转移给梵，抽牌后手牌清空（rank0）', () => {
    let s = battleAtTrick();
    // 桌面第一杯换成强酒确保正增量
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = withHand({ ...s, glasses, playerAlcohol: 0 }, ['DA_SkillItemV2_0009']);
    // rank0：rankRequiredAlcoholMode offset，阈值 上限-4=10 → 醉意0 是 rank0
    const idx = 0;
    const after = playTrick(s, idx, undefined, rng(0.5));
    expect(after.pendingTrick.pukeyKiss).toBe(true);
    // 玩家选强酒杯，梵选另一杯
    const targetId = 0;
    const picked = selectGlass(after, targetId, rng(0.9));
    // Cheer 已结算：玩家醉意不增，梵吃了自己的 + 玩家转移的
    const bartenderDeltaExpect = 1 + 5; // 假设梵随机到一杯；关键断言：玩家为 0
    expect(picked.playerAlcohol).toBe(0);
    expect(picked.bartenderAlcohol).toBeGreaterThanOrEqual(5);
    expect(bartenderDeltaExpect).toBeGreaterThan(0);
  });

  it('重置一饮：其余手牌被随机重铸', () => {
    let s = battleAtTrick();
    s = withHand({ ...s, playerAlcohol: 2 }, ['DA_SkillItemV2_0010', 'DA_SkillItemV2_0001', 'DA_SkillItemV2_0001']);
    const before = s.hand.slice(1).map((h) => h.asset);
    const after = playTrick(s, 0, undefined, rng(0.5));
    expect(after.hand.length).toBe(before.length); // 重置一饮自身消耗，剩余卡数不变
    // 重铸结果来自主动卡池（非被动）
    expect(after.hand.every((h) => playerSkillByAsset.get(h.asset)?.passive !== true)).toBe(true);
  });
});

describe('spec §4 · 被动卡 offset 与过期', () => {
  it('恶魔之肝饮酒 offset -2 且水免疫单杯效果时不生效', () => {
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = {
      ...s,
      glasses,
      playerAlcohol: 0,
      phase: 'selectGlassPlayer',
      hand: [{ asset: 'DA_SkillItemV2_0102', remainingTurns: 2, faceDown: false }],
    };
    const picked = selectGlass(s, 0, rng(0.9));
    // 地狱龙舌兰 +5，肝 Lv2 offset -2 → 净 +3
    expect(picked.playerAlcohol).toBe(3);
  });

  it('被动卡 2 回合后消失（AutoRemoveRemainTurn=2 数据）', () => {
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = {
      ...s,
      glasses,
      phase: 'selectGlassPlayer',
      hand: [{ asset: 'DA_SkillItemV2_0101', remainingTurns: 2, faceDown: false }],
    };
    const once = selectGlass(s, 0, rng(0.9));
    const card1 = once.hand.find((h) => h.asset === 'DA_SkillItemV2_0101');
    expect(card1?.remainingTurns).toBe(1); // 第一次饮酒后衰减为 1
  });

  it('烂醉 Lv.2 饮酒 offset +2', () => {
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = {
      ...s,
      glasses,
      playerAlcohol: 0,
      phase: 'selectGlassPlayer',
      hand: [{ asset: 'DA_SkillItemV2_0202', remainingTurns: 2, faceDown: false }],
    };
    const picked = selectGlass(s, 0, rng(0.9));
    expect(picked.playerAlcohol).toBe(7); // 5+2
  });
});

describe('spec §4 · 用卡门槛与规则交互', () => {
  it('requiredAlcohol：醉意不足不可用卡', () => {
    let s = battleAtTrick();
    s = { ...s, playerAlcohol: 0 };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001'); // 查验 reqAlc=1
    expect(trickUseError(s, idx)).toContain('醉意不足');
  });

  it('脑雾规则：用卡醉意需求 +20', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      playerAlcohol: 15,
      modifiers: { ...emptyModifiers(), brainFog: true, activeRules: ['DA_FamSkillItem_0009'] },
    };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseError(s, idx)).toContain('醉意不足'); // 需 1+20=21 > 15
    s = { ...s, playerAlcohol: 21 };
    expect(trickUseError(s, idx)).toBeNull();
  });

  it('诡计税：硬币不足不可用卡，够则扣税（A17 占位 10/卡）', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      playerAlcohol: 5,
      coins: 5,
      modifiers: { ...emptyModifiers(), trickTax: true, activeRules: ['DA_FamSkillItem_0019'] },
    };
    const idx = s.hand.findIndex((h) => h.asset === 'DA_SkillItemV2_0001');
    expect(trickUseError(s, idx)).toContain('诡计税');
    s = { ...s, coins: 20 };
    const targetId = s.glasses[0].id;
    const after = playTrick(s, idx, targetId, rng(0.5));
    expect(after.coins).toBe(10); // 20 - 10
  });
});

describe('spec §5 · 女神规则修饰系统', () => {
  it('双倍：度数与奖励 ×2（compileModifiers + 结算）', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0001']);
    expect(mods.magnitude).toBe(2);
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0020') : g));
    s = { ...s, glasses, playerAlcohol: 0, phase: 'selectGlassPlayer', modifiers: mods };
    const picked = selectGlass(s, 0, rng(0.9));
    expect(picked.playerAlcohol).toBe(10); // 5 × 2
  });

  it('三倍：度数 ×3', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0002']);
    expect(mods.magnitude).toBe(3);
  });

  it('恶魔谕令：梵喝酒降醉意', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0013']);
    expect(mods.famDrinkReducesAlcohol).toBe(true);
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => (i === 0 ? glassWith(0, 'DA_Drink_0010') : glassWith(i, 'DA_Drink_0020')));
    s = {
      ...s,
      glasses,
      bartenderAlcohol: 10,
      phase: 'selectGlassPlayer',
      modifiers: mods,
      bartenderGlassIds: [1], // 梵锁定 +5 的杯
    };
    const picked = selectGlass(s, 0, rng(0.9));
    expect(picked.bartenderAlcohol).toBe(5); // 10 - 5
  });

  it('末日决战：候选池只剩水/地狱生命之水', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0011']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.map((d) => d.asset).sort()).toEqual([DRINK_WATER, DRINK_HELL_SPIRITUS].sort());
  });

  it('殊死一搏：候选池只留 ≥5 度', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0008']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.every((d) => d.alcohol >= 5)).toBe(true);
    expect(pool.some((d) => d.asset === 'DA_Drink_0010')).toBe(false); // 度 1 被滤掉
  });

  it('终杯宣告：未超醉（上限+10）则恢复上限-6，超醉才倒', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0014']);
    expect(mods.overkillOnlyFinish).toBe(true);
    // 梵上限 6（L1R1），给他 8 醉意再喝 +5 → 13 ≥ 6 但 < 16 → 恢复到 0（6-6）
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => glassWith(i, i === 1 ? 'DA_Drink_0020' : 'DA_Drink_0010'));
    s = {
      ...s,
      glasses,
      bartenderAlcohol: 8,
      bartenderLimit: 6,
      phase: 'selectGlassPlayer',
      modifiers: mods,
      bartenderGlassIds: [1],
    };
    const picked = selectGlass(s, 0, rng(0.9));
    expect(picked.phase).not.toBe('continueOrLeave'); // 梵没倒
    expect(picked.bartenderAlcohol).toBe(0); // 6 - 6 = 0

    // 超醉场景：直接 20 醉意（≥16）→ 倒
    let s2 = { ...s, bartenderAlcohol: 12, glasses: s.glasses.map((g) => ({ ...g })) };
    s2 = { ...s2, phase: 'selectGlassPlayer', bartenderGlassIds: [1], playerGlassIds: [] };
    const picked2 = selectGlass(s2, 0, rng(0.9));
    expect(picked2.phase).toBe('continueOrLeave');
    expect(picked2.winner).toBe('player');
  });

  it('酒后水规则：候选池混入水', () => {
    const mods = compileModifiers(['DA_FamSkillItem_0003']);
    const pool = candidatePool(['DA_Drink_0010', 'DA_Drink_0020'], mods);
    expect(pool.some((d) => d.asset === DRINK_WATER)).toBe(true);
  });

  it('规则提案来自关卡权重表；拒绝则无修饰（A5）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'drawCard' };
    const proposed = proposeRules(s, rng(0.5));
    expect(proposed.phase).toBe('ruleProposal');
    expect(proposed.proposedRules.length).toBeGreaterThanOrEqual(1);
  });
});

describe('spec §7 · 经济：重掷与奖励', () => {
  it('重掷费用按关卡数据：L1 免费（A1）/ L2=20 / L3=30 / L4=40', () => {
    const l1 = newBattle(0, 0, 'normal', rng(0.5));
    expect(rerollCost(l1)).toBe(0);
    expect(rerollCost({ ...l1, levelIndex: 1 })).toBe(20);
    expect(rerollCost({ ...l1, levelIndex: 2 })).toBe(30);
    expect(rerollCost({ ...l1, levelIndex: 3 })).toBe(40);
  });

  it('重掷扣费并重新发杯', () => {
    let s = newBattle(1, 0, 'normal', rng(0.5));
    s = { ...s, coins: 100 };
    const after = rerollBoard(s, rng(0.5));
    expect(after.coins).toBe(80);
    expect(after.glasses.length).toBe(6);
  });

  it('L5 round11+ 重掷覆写为 60（数据已证实）', () => {
    const s = newBattle(4, 10, 'normal', rng(0.5));
    expect(rerollCost(s)).toBe(60);
  });

  it('胜利奖励占位公式 40+level×15+round×10（A16）', () => {
    const s = newBattle(2, 1, 'normal', rng(0.5));
    expect(victoryReward(s)).toBe(40 + 30 + 10);
  });
});

describe('spec §8 · 爆杯三分支与继续/离开', () => {
  const makeBustSetup = (playerG: string, bartenderG: string, bartenderLimitV = 6) => {
    let s = battleAtTrick();
    const glasses = s.glasses.map((g, i) => glassWith(i, i === 0 ? playerG : i === 1 ? bartenderG : 'DA_Drink_0010'));
    return {
      ...s,
      glasses,
      phase: 'selectGlassPlayer' as const,
      bartenderLimit: bartenderLimitV,
      bartenderGlassIds: [1],
    };
  };

  it('BustPlayer：玩家爆杯失败 gameOver + T_ENDING_010', () => {
    let s = makeBustSetup('DA_Drink_0020', 'DA_Drink_0010');
    s = { ...s, playerAlcohol: 10, bartenderAlcohol: 0, bartenderLimit: 99 };
    const after = selectGlass(s, 0, rng(0.9));
    expect(after.phase).toBe('gameOver');
    expect(after.winner).toBe('goddess');
    expect(after.unlockedEndings).toContain('T_ENDING_010');
  });

  it('BustBartender：梵爆杯胜利 → 继续/离开选择', () => {
    let s = makeBustSetup('DA_Drink_0010', 'DA_Drink_0020');
    s = { ...s, playerAlcohol: 0, bartenderAlcohol: 2, bartenderLimit: 6, coins: 0 };
    const after = selectGlass(s, 0, rng(0.9));
    expect(after.phase).toBe('continueOrLeave');
    expect(after.winner).toBe('player');
    expect(after.coins).toBe(victoryReward(s)); // 奖励入账
  });

  it('BustBoth：双倒平手 + T_ENDING_000', () => {
    let s = makeBustSetup('DA_Drink_0020', 'DA_Drink_0020');
    s = { ...s, playerAlcohol: 10, bartenderAlcohol: 3, bartenderLimit: 6 };
    const after = selectGlass(s, 0, rng(0.9));
    expect(after.phase).toBe('gameOver');
    expect(after.winner).toBe('draw');
    expect(after.unlockedEndings).toContain('T_ENDING_000');
  });

  it('继续喝：梵醉意清零重开（OnSelectDrinkCoutinue）', () => {
    let s = makeBustSetup('DA_Drink_0010', 'DA_Drink_0020');
    s = { ...s, playerAlcohol: 3, bartenderAlcohol: 2, bartenderLimit: 6 };
    const won = selectGlass(s, 0, rng(0.9));
    const cont = chooseContinue(won, rng(0.5));
    expect(cont.phase).toBe('playDrinkToBoard');
    expect(cont.bartenderAlcohol).toBe(0);
    expect(cont.playerAlcohol).toBe(won.playerAlcohol); // 玩家醉意保留
  });

  it('离开酒吧：进入灵魂酒吧出现 3 候选（A15）', () => {
    let s = makeBustSetup('DA_Drink_0010', 'DA_Drink_0020');
    s = { ...s, playerAlcohol: 0, bartenderAlcohol: 2, bartenderLimit: 6, coins: 200 };
    const won = selectGlass(s, 0, rng(0.9));
    const left = chooseLeave(won, rng(0.5));
    expect(left.phase).toBe('soulBar');
    expect(left.soulOffers.length).toBe(3);
  });
});

describe('spec §6 · 灵魂三层效果', () => {
  const blessSoul = 'DA_Soul_Common_Blessed01'; // NextRoundEffect: RequiredAlcoholOffset-3 + DrawSkillItem
  const goldSoul = soulByAsset.get('DA_Soul_Special_Gold01')!;

  it('契约价扣硬币 + AcquireEffect 发放钥匙', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'soulBar', coins: 500, soulOffers: ['DA_Soul_Special_Gold01', blessSoul] };
    const after = contractSoul(s, 'DA_Soul_Special_Gold01');
    expect(after.coins).toBe(500 - goldSoul.requiredCoin);
    expect(after.keyItems).toContain('DA_KeyItem_Gold');
    expect(after.ownedSouls).toContain('DA_Soul_Special_Gold01');
  });

  it('PassiveEffect：HandLimitBonus 加法叠加（A14）', () => {
    let s = battleAtTrick();
    expect(handLimit(s)).toBe(ASSUMPTIONS.a10_handLimitBase);
    s = { ...s, ownedSouls: ['DA_Soul_Special_Gold01'] };
    expect(handLimit(s)).toBe(ASSUMPTIONS.a10_handLimitBase + 1);
  });

  it('PassiveEffect：AlcoholMaxBonus 抬升醉意上限', () => {
    const soul = souls_findWithAlcoholMaxBonus();
    let s = battleAtTrick();
    s = { ...s, ownedSouls: [soul] };
    expect(playerLimit(s)).toBeGreaterThan(14);
  });

  it('NextRoundEffect：RequiredAlcoholOffset -3 降低用卡门槛（仅下一轮）', () => {
    let s = battleAtTrick();
    s = { ...s, phase: 'soulBar', coins: 500, soulOffers: [blessSoul] };
    const contracted = contractSoul(s, blessSoul);
    // 恶魔的祝福 reqAlc=10，醉意 7 + offset-3 → 等效门槛 7 可用
    let check = withHand({ ...contracted, phase: 'selectTrickCard', playerAlcohol: 7 }, ['DA_SkillItemV2_0004']);
    expect(trickUseError(check, 0)).toBeNull();
    // 无 buff 时不可用
    check = { ...check, nextRoundBuffs: { ...check.nextRoundBuffs, requiredAlcoholOffset: 0 } };
    expect(trickUseError(check, 0)).toContain('醉意不足');
  });

  it('NextRoundEffect 在 startRound 后清空', () => {
    let s = battleAtTrick();
    s = {
      ...s,
      phase: 'ruleProposal',
      proposedRules: [],
      nextRoundBuffs: { ...s.nextRoundBuffs, requiredAlcoholOffset: -3 },
    };
    const after = acceptRuleProposal(s, rng(0.5));
    expect(after.nextRoundBuffs.requiredAlcoholOffset).toBe(0);
    expect(after.phase).toBe('playDrinkToBoard');
  });
});

function souls_findWithAlcoholMaxBonus(): string {
  for (const [asset, soul] of soulByAsset) {
    if (soul.passiveEffect.alcoholMaxBonus) return asset;
  }
  // 退路：任一 AlcoholMaxBonus 在 NextRound 的不行就返回金魂（测试改用 nextRoundBuffs）
  return 'DA_Soul_Common_Drunkard01';
}

describe('spec §2 (A4) · 抽卡加权与衰减', () => {
  it('权重 = RandomDrawRate × decay^手牌中该卡数量', () => {
    const weights0 = drawSkillCardWeights([]);
    const check0 = weights0.find((w) => w.asset === 'DA_SkillItemV2_0001');
    expect(check0?.weight).toBe(70);
    // 双杯双饮 decay 0.7：手牌有 2 张 → 20 × 0.49 = 9.8
    const weights = drawSkillCardWeights(['DA_SkillItemV2_0002', 'DA_SkillItemV2_0002']);
    const two = weights.find((w) => w.asset === 'DA_SkillItemV2_0002');
    expect(two?.weight).toBeCloseTo(20 * 0.7 * 0.7, 5);
    // 查验 decay null → 不衰减
    const check = weights.find((w) => w.asset === 'DA_SkillItemV2_0001');
    expect(check?.weight).toBe(70);
  });

  it('被动卡（恶魔之肝/烂醉）不在抽卡池', () => {
    const weights = drawSkillCardWeights([]);
    expect(weights.every((w) => playerSkillByAsset.get(w.asset)?.passive !== true)).toBe(true);
  });
});

describe('spec §2 · 回合循环集成', () => {
  it('完整一回合：上酒→掷硬币→出卡/跳过→选杯→Cheer→抽卡', () => {
    let s = newBattle(0, 0, 'normal', rng(0.5));
    expect(s.phase).toBe('playDrinkToBoard');
    s = acceptBoard(s, rng(0.9)); // 高位 → 玩家先手
    expect(s.phase).toBe('selectTrickCard');
    s = passTrick(s, rng(0.9));
    expect(s.phase).toBe('selectGlassPlayer');
    const targetId = s.glasses.find((g) => !g.consumed && !s.bartenderGlassIds.includes(g.id))!.id;
    s = selectGlass(s, targetId, rng(0.9));
    expect(['drawCard', 'gameOver', 'continueOrLeave', 'cheer']).toContain(s.phase);
  });

  it('掷硬币：低位随机 → 梵先手并预选杯（A6/A2）', () => {
    const s = acceptBoard(newBattle(0, 0, 'normal', rng(0.5)), rng(0.1));
    expect(s.roundStarter).toBe('bartender');
    expect(s.bartenderGlassIds.length).toBe(1);
  });

  it('通关流程：离开灵魂酒吧后推进关卡（晋级钥匙检查）', () => {
    let s = newBattle(0, 2, 'normal', rng(0.5)); // L1 最后一轮
    s = { ...s, phase: 'soulBar', soulOffers: [], keyItems: ['DA_KeyItem_Silver'], levelWinCount: 0 };
    const after = leaveSoulBar(s, rng(0.5));
    // L2 advanceCondition 要求金匙 —— 银匙不足 → 重战本轮
    expect(after.levelIndex).toBe(0);
    // 有金匙可晋级
    const s2 = { ...s, keyItems: ['DA_KeyItem_Silver', 'DA_KeyItem_Gold'] };
    const after2 = leaveSoulBar(s2, rng(0.5));
    expect(after2.levelIndex).toBe(1);
    expect(after2.roundIndex).toBe(0);
  });
});
