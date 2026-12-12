// 数据加载层：把 generated/semanticsCatalog.json 正则化为引擎定义。
// 唯一事实来源为语义目录（spec 原则：数据已证实的规则原样实现）。
import catalogJson from '../generated/semanticsCatalog.json';
import type {
  DrinkDef,
  FamRuleDef,
  LevelDef,
  PlayerSkillDef,
  PlayerLevelRow,
  SoulDef,
  TransformRule,
  DeckPattern,
} from './types';

/* eslint-disable @typescript-eslint/no-explicit-any */
const catalog = catalogJson as any;

const refAsset = (ref: unknown): string | null => {
  if (ref && typeof ref === 'object' && typeof (ref as any).$ref === 'string') {
    return (ref as any).$ref as string;
  }
  return null;
};

export const playerSkills: PlayerSkillDef[] = (catalog.playerSkills as any[]).map((s) => ({
  asset: s.asset,
  id: s.id,
  name: s.name,
  requiredAlcohol: s.requiredAlcohol ?? 0,
  rankRequiredAlcohol: s.rankRequiredAlcohol ?? [],
  // spec §4: 呕吐之吻使用 OffsetFromAlcoholMax 模式（数据已证实）
  rankOffsetFromAlcoholMax: s.otherProperties?.RankRequiredAlcoholMode === 'EBCS_RankRequiredAlcoholMode::OffsetFromAlcoholMax',
  randomDrawRate: s.randomDrawRate ?? 0,
  handCountDrawDecay: s.handCountDrawDecay ?? null,
  forceMoveToSelectGlass: s.bForceMoveToSelectGlass ?? false,
  requiresUnopenedGlass: s.bRequiresUnopenedGlass ?? false,
  skillType: s.scripts?.skillType ?? 'ActiveSkill',
  isSpecial: s.otherProperties?.bIsSpecial === true,
  passive: s.scripts?.skillType === 'BuffDebuff',
  ranks: (s.ranks ?? []).map((r: any) => ({
    rank: r.rank,
    description: r.descriptionMain ?? '',
    effects: (r.effects ?? []).map((e: any) => ({
      effectClass: e.effectClass ?? e.exportType ?? '',
      params: e.parametersCamel ?? {},
    })),
  })),
}));

export const playerSkillByAsset = new Map(playerSkills.map((s) => [s.asset, s]));

export const drinks: DrinkDef[] = (catalog.drinks as any[]).map((d) => ({
  asset: d.asset,
  id: d.id,
  name: d.name,
  alcohol: d.alcohol,
  tp: d.tp ?? 0,
  drawOnlyByTransform: d.otherProperties?.bDrawOnlyByTransform === true,
  ignorePerGlassAlcoholEffects: d.otherProperties?.bIgnorePerGlassAlcoholEffects === true,
  isSpecial: d.otherProperties?.bIsSpecial === true,
  alcoholFollowsBartender: d.otherProperties?.bAlcoholFollowsBartender === true,
  additionalSpecialSkill: refAsset(d.otherProperties?.AdditionalSpecialSkill),
  additionalSkills: (d.additionalSkills ?? [])
    .map((e: any) => ({ skill: e.skill as string, weight: e.weight as number }))
    .filter((e: any) => e.skill),
}));

export const drinkByAsset = new Map(drinks.map((d) => [d.asset, d]));

export const famRules: FamRuleDef[] = (catalog.famSkills as any[])
  .filter((f) => f.id !== 0) // DA_FamSkillItem_Deck 为容器占位，不是规则
  .map((f) => {
    const rank0 = f.skillDataMap?.[0]?.ranks?.[0];
    const abilityClasses: string[] = [];
    let eventMagnitude: number | null = null;
    for (const e of rank0?.effects ?? []) {
      const ability = e.famAbilityClass as string | undefined;
      if (ability && !abilityClasses.includes(ability)) abilityClasses.push(ability);
      if (typeof e.eventMagnitude === 'number') eventMagnitude = e.eventMagnitude;
    }
    return {
      asset: f.asset,
      id: f.id,
      name: f.name,
      category: (f.cutInCategory as 'Rule' | 'Bottle' | 'Card' | null) ?? null,
      description: rank0?.descriptionMain ?? '',
      abilityClasses,
      eventMagnitude,
    };
  });

export const famRuleByAsset = new Map(famRules.map((f) => [f.asset, f]));

export const transformRules: TransformRule[] = ((catalog.mainRule as any).drinkTransformRules as any[]).map((r) => ({
  sourceDrink: refAsset(r.SourceDrink) ?? '',
  targetDrink: refAsset(r.TargetDrink) ?? '',
  rate: r.Rate ?? 0,
  requireTargetUnlocked: r.bRequireTargetUnlocked === true,
}));

export const drinkDeckPatterns: DeckPattern[] = ((catalog.mainRule as any).drinkDeckPatterns as any[]).map((p) => ({
  strongCount: p.StrongDrinkCount,
  weakCount: p.WeakDrinkCount,
  weight: p.Weight,
}));

export const initialUnlockedDrinks: string[] = ((catalog.mainRule as any).initialUnlockedDrinks as any[])
  .map(refAsset)
  .filter((a): a is string => a !== null);

/** reverse §20（DT_PlayerLevelStatus 数据已证实）：20 级成长表。表缺失时 native 默认 20 级（reverse §20.3）。 */
export const playerLevels: PlayerLevelRow[] = ((catalog.playerLevels ?? []) as any[]).map((r) => ({
  level: r.level,
  xpToThisLevel: r.xpToThisLevel ?? 0,
  xpToThisLevelHard: r.xpToThisLevelHard ?? -1,
  alcoholMax: r.alcoholMax ?? 0,
  trickCount: r.trickCount ?? 0,
  handLimit: r.handLimit ?? 0,
  lp: r.lp ?? 0,
  soulCapacity: r.soulCapacity ?? 0,
  soulVariety: r.soulVariety ?? 0,
}));
export const playerLevelByLevel = new Map(playerLevels.map((r) => [r.level, r]));
/** reverse §20.3 GetMaxPlayerLevel：表行数（表缺失默认 20） */
export const maxPlayerLevel: number = playerLevels.length > 0 ? playerLevels[playerLevels.length - 1].level : 20;

export const initialAlcoholMax: number = (catalog.mainRule as any).initialAlcoholMax ?? 14;
export const hardFamAlcoholMultiplier: number = (catalog.mainRule as any).hardModifiers?.FamAlcoholMaxMultiplier ?? 1.5;
export const checkSkillAsset: string = refAsset((catalog.mainRule as any).checkSkillItem) ?? 'DA_SkillItemV2_0001';
export const selfDestructTrickAsset: string | null = refAsset((catalog.mainRule as any).selfDestructTrick);
export const selfDestructUseCount: number = (catalog.mainRule as any).selfDestructUseCount ?? 3;

export const levels: LevelDef[] = (catalog.levels as any[]).map((l) => ({
  asset: l.asset,
  rounds: (l.rounds ?? []).map((r: any) => ({
    roundIndex: r.roundIndex,
    famAlcoholMax: r.famAlcoholMax,
    rerollCostBaseOverride: r.rerollCostBaseOverride ?? 0,
  })),
  rerollCostBase: l.rerollCostBase ?? null,
  advanceKeyItems: ((l.advanceCondition?.RequiredKeyItems ?? []) as any[]).map(refAsset).filter((a): a is string => a !== null),
  requireScriptApproval: l.advanceCondition?.bRequireScriptApproval === true,
  requiredLevelWinCount: typeof l.advanceCondition?.RequiredLevelWinCount === 'number' ? l.advanceCondition.RequiredLevelWinCount : null,
  famSkillItems: (l.famSkillItems ?? []).map((e: any) => ({
    skill: e.skill as string,
    weight: e.weight as number,
    changeCost: e.changeCost as number,
    // reverse §13：WeightScaling 枚举（None / FamAlcoholHalfDouble —— 梵醉意过半权重 ×2）
    weightScaling: (e.weightScaling === 'FamAlcoholHalfDouble' ? 'FamAlcoholHalfDouble' : 'None') as 'None' | 'FamAlcoholHalfDouble',
  })),
  famSkillComboBaseChance: l.famSkillComboBaseChance ?? null,
  famSkillCombos: (l.famSkillCombos ?? []).map((c: any) => ({
    skillA: refAsset(c.SkillItem),
    skillB: refAsset(c.PartnerSkillItem),
    weight: c.Weight ?? 1,
    randomPair: c.bRandomPair === true,
    // reverse §15：combo 条目自带 ChangeCost（DA 实测 140-350，部分 0）
    changeCost: c.ChangeCost ?? 0,
  })),
  // 语义目录已扁平化为资产名数组（数据已证实：L3 没收/3胜归还 Silver+Gold）
  keyItemsLostOnLevelStart: (l.keyItemsLostOnLevelStart ?? []) as string[],
  keyItemsReturnedOnWin: ((l.keyItemsReturnedOnWin ?? []) as any[]).map((e: any) => ({
    levelWinCount: e.levelWinCount as number,
    keyItems: (e.keyItems ?? []) as string[],
  })),
}));

export const souls: SoulDef[] = (catalog.souls as any[]).map((s) => {
  const ac = s.AppearCondition ?? {};
  const ae = s.AcquireEffect ?? {};
  const pe = s.PassiveEffect ?? {};
  const ne = s.NextRoundEffect ?? {};
  return {
    asset: s.asset,
    id: s.id,
    name: s.name,
    requiredCoin: s.requiredCoin ?? 0,
    drawWeight: s.drawWeight ?? null,
    appearOn: s.appearOn ?? null,
    guaranteedWhenAvailable: s.bGuaranteedWhenAvailable === true,
    fixedSpotCandidates: ((s.fixedSpotCandidates ?? []) as string[]).map((x) => String(x).replace(/^EBCS_SearchModeInteractPointID::/, '')),
    acquireScript: (typeof s.acquireScript === 'string' ? s.acquireScript : refAsset(s.AcquireScript)) ?? null,
    appearCondition: {
      requiredSoulIDs: ac.RequiredSoulIDs,
      minGameLevel: ac.MinGameLevel,
      allowedGameLevels: ac.AllowedGameLevels,
      requiredLevelWinCount: ac.RequiredLevelWinCount,
      requiredUnlockedSpecialDrinkCount: ac.RequiredUnlockedSpecialDrinkCount,
    },
    acquireEffect: {
      grantKeyItems: (ae.GrantKeyItems ?? []).map(refAsset).filter((a: string | null): a is string => a !== null),
      rankUpSkillItems: (ae.RankUpSkillItems ?? []).map(refAsset).filter((a: string | null): a is string => a !== null),
      rankUpTo: ae.RankUpTo,
      unlockDrinks: (ae.UnlockDrinks ?? []).map(refAsset).filter((a: string | null): a is string => a !== null),
    },
    passiveEffect: {
      handLimitBonus: pe.HandLimitBonus,
      alcoholMaxBonus: pe.AlcoholMaxBonus,
      freeChangeCountBonus: pe.FreeChangeCountBonus,
    },
    nextRoundEffect: {
      requiredAlcoholOffset: ne.RequiredAlcoholOffset,
      drawSkillItemCount: ne.DrawSkillItemCount,
      drawSkillItemCandidates: (ne.DrawSkillItemCandidates ?? []).map((c: any) => ({
        skill: refAsset(c.SkillItem) ?? '',
        weight: c.Weight ?? 1,
      })).filter((c: any) => c.skill),
      alcoholMaxBonus: ne.AlcoholMaxBonus,
      coinGainedMultiplier: ne.CoinGainedMultiplier,
      freeChangeCountBonus: ne.FreeChangeCountBonus,
      specialDrinkRateBoosts: (ne.SpecialDrinkRateBoosts ?? []).map((b: any) => ({
        drink: refAsset(b.Drink) ?? refAsset(b.DrinkItem) ?? '',
        boost: b.Boost ?? b.RateBoost ?? 0,
      })).filter((b: any) => b.drink),
    },
  };
});

export const soulByAsset = new Map(souls.map((s) => [s.asset, s]));

/** 便利常量：水 / 地狱生命之水 / 阿斯塔龙舌兰 */
export const DRINK_WATER = 'DA_Drink_0030';
export const DRINK_HELL_SPIRITUS = 'DA_Drink_0040';
export const DRINK_ASTAQUILA = 'DA_Drink_0120';
/** 恶魔之肝 / 烂醉 资产 id 段（101-104 / 201-204，数据已证实） */
export const isPassiveAsset = (asset: string): boolean => playerSkillByAsset.get(asset)?.passive === true;
