import rulesData from './generated/gameRules.json';

export type DeckPattern = {
  strongCount: number;
  weakCount: number;
  weight: number;
};

export type TransformRule = {
  sourceDrink: string | null;
  targetDrink: string | null;
  rate: number;
  requireTargetUnlocked: boolean;
};

export type DrinkDefinition = {
  asset: string;
  id: number;
  name: string;
  alcohol: number;
  tp: number;
  drawOnlyByTransform: boolean;
  ignorePerGlassAlcoholEffects: boolean;
  icon: string | null;
  additionalSkills: { skill: string | null; weight: number }[];
};

export type LevelRound = {
  roundIndex: number;
  famAlcoholMax: number;
  famTableLevel: number;
};

export type LevelDefinition = {
  asset: string;
  rounds: LevelRound[];
  battleBgmByAlcohol: { minAlcohol: number; sound: string | null }[];
  searchBgm: string | null;
  famSkillItems: { skill: string | null; weight: number; changeCost: number }[];
};

export type PlayerSkillDefinition = {
  asset: string;
  id: number;
  name: string;
  description: string;
  icon: string | null;
  requiredAlcohol: number;
  randomDrawRate: number;
  requiresUnopenedGlass: boolean;
  effects: string[];
};

export type FamSkillDefinition = {
  asset: string;
  id: number;
  name: string;
  description: string;
  icon: string | null;
};

export type SoulDefinition = {
  asset: string;
  id: string;
  category: string;
  name: string;
  descriptionMain: string;
  descriptionSub: string;
  requiredCoin: number;
  drawWeight: number;
  series: string;
  unlockDrinks: string[];
};

export const mainRule = rulesData.mainRule as {
  initialAlcoholMax: number;
  hardFamAlcoholMultiplier: number;
  initialUnlockedDrinks: string[];
  deckPatterns: DeckPattern[];
  transformRules: TransformRule[];
};

export const allDrinks = rulesData.drinks as DrinkDefinition[];
export const allLevels = rulesData.levels as LevelDefinition[];
export const allPlayerSkills = rulesData.playerSkills as PlayerSkillDefinition[];
export const allFamSkills = rulesData.famSkills as FamSkillDefinition[];
export const allSouls = rulesData.souls as SoulDefinition[];

export const drinkByAsset = new Map(allDrinks.map((d) => [d.asset, d]));
export const playerSkillByAsset = new Map(allPlayerSkills.map((s) => [s.asset, s]));
export const famSkillByAsset = new Map(allFamSkills.map((s) => [s.asset, s]));
export const soulByAsset = new Map(allSouls.map((s) => [s.asset, s]));

export const endingThumbnails = [
  { id: 'T_ENDING_000', title: '结局 000 · 永劫沉沦 PERDITION' },
  { id: 'T_ENDING_010', title: '结局 010 · 沉沦卢苏里亚 LUSSURIA' },
  { id: 'T_ENDING_020', title: '结局 020 · 重见繁星 RIVEDER LE STELLE' },
  { id: 'T_ENDING_030', title: '结局 030 · 极寒冰狱 COCYTUS' },
  { id: 'T_ENDING_040', title: '结局 040 · 达令之死 DARLING DIED' },
  { id: 'T_ENDING_050', title: '结局 050 · 自我污染 SELF-POLLUTION' },
  { id: 'T_ENDING_060', title: '结局 060 · 潘多拉之盒 PANDORA’S BOX' },
  { id: 'T_ENDING_070', title: '结局 070 · 心生地狱 BEHOLD, HELL IS WITHIN YOU' },
  { id: 'T_ENDING_080', title: '结局 080 · 女神重临 GODDESS REGAINED' },
  { id: 'T_ENDING_090', title: '结局 090 · 失乐园 PARADISE LOST' },
  { id: 'T_ENDING_100', title: '结局 100 · 为地狱干杯 A TOAST TO HELL' },
];
