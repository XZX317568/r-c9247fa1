export type SourceAsset = {
  sourceAsset: string;
  displayName: string;
  alcohol: number;
  trick: 'safe' | 'strong' | 'reverse';
};

// These identifiers come from the extracted DA_Drink_* assets.
// The numeric effects remain provisional until the cooked properties are decoded.
export const extractedDrinks: SourceAsset[] = [
  { sourceAsset: 'DA_Drink_0010', displayName: '酒杯 0010', alcohol: 0, trick: 'safe' },
  { sourceAsset: 'DA_Drink_0020', displayName: '酒杯 0020', alcohol: 1, trick: 'safe' },
  { sourceAsset: 'DA_Drink_0030', displayName: '酒杯 0030', alcohol: 2, trick: 'strong' },
  { sourceAsset: 'DA_Drink_0040', displayName: '酒杯 0040', alcohol: 1, trick: 'reverse' },
  { sourceAsset: 'DA_Drink_0050', displayName: '酒杯 0050', alcohol: 3, trick: 'strong' },
  { sourceAsset: 'DA_Drink_0060', displayName: '酒杯 0060', alcohol: 2, trick: 'reverse' },
  { sourceAsset: 'DA_Drink_0070', displayName: '酒杯 0070', alcohol: 1, trick: 'safe' },
  { sourceAsset: 'DA_Drink_0080', displayName: '酒杯 0080', alcohol: 2, trick: 'strong' },
  { sourceAsset: 'DA_Drink_0090', displayName: '酒杯 0090', alcohol: 1, trick: 'reverse' },
  { sourceAsset: 'DA_Drink_0100', displayName: '酒杯 0100', alcohol: 3, trick: 'strong' },
  { sourceAsset: 'DA_Drink_0110', displayName: '酒杯 0110', alcohol: 2, trick: 'reverse' },
  { sourceAsset: 'DA_Drink_0120', displayName: '酒杯 0120', alcohol: 0, trick: 'safe' },
];

// These are real extracted asset identifiers; effect descriptions are intentionally not guessed.
export const extractedSkills = [
  'DA_SkillItemV2_0001', 'DA_SkillItemV2_0002', 'DA_SkillItemV2_0003',
  'DA_SkillItemV2_0004', 'DA_SkillItemV2_0005', 'DA_SkillItemV2_0006',
  'DA_SkillItemV2_0007', 'DA_SkillItemV2_0008', 'DA_SkillItemV2_0009',
  'DA_SkillItemV2_0010', 'DA_SkillItemV2_0101', 'DA_SkillItemV2_0102',
  'DA_SkillItemV2_0103', 'DA_SkillItemV2_0104', 'DA_SkillItemV2_0201',
  'DA_SkillItemV2_0202', 'DA_SkillItemV2_0203', 'DA_SkillItemV2_0204',
];
