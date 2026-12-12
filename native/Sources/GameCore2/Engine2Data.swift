//
//  Engine2Data.swift
//  GameCore2 — 1:1 port of src/engine2/data.ts.
//
//  Decodes src/generated/semanticsCatalog.json (copied to
//  native/Resources/semanticsCatalog.json) and normalizes it into the
//  engine definition types. Heterogeneous UE-export fields are decoded
//  through AnyCodable (defined in GameCore — same target) exactly like the
//  TS `any` casts in data.ts.
//

import Foundation

// MARK: - AnyCodable convenience accessors (mirror TS `??` fallbacks)

extension AnyCodable {
    var e2Number: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    var e2String: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var e2Bool: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var e2Object: [String: AnyCodable]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var e2Array: [AnyCodable]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// TS `refAsset()`：取 `{ $ref: "DA_xxx" }` 引用对象的资产名
    var e2Ref: String? {
        self.e2Object?["$ref"]?.e2String
    }
}

private func refAsset(_ value: AnyCodable?) -> String? {
    value?.e2Ref
}

private func refArray(_ value: AnyCodable?) -> [String] {
    (value?.e2Array ?? []).compactMap { $0.e2Ref }
}

// MARK: - Raw catalog decode shapes

private struct RawCatalog: Decodable {
    let playerSkills: [RawPlayerSkill]
    let famSkills: [RawFamSkill]
    let souls: [RawSoul]
    let drinks: [RawDrink]
    let mainRule: [String: AnyCodable]
    let levels: [RawLevel]
    // reverse §20：DT_PlayerLevelStatus 20 级成长表（后加字段，缺失按空解码）
    let playerLevels: [RawPlayerLevel]?
}

private struct RawPlayerLevel: Decodable {
    let level: Int
    let xpToThisLevel: Int?
    let xpToThisLevelHard: Int?
    let alcoholMax: Int?
    let trickCount: Int?
    let handLimit: Int?
    let lp: Int?
    let soulCapacity: Int?
    let soulVariety: Int?
}

private struct RawPlayerSkill: Decodable {
    let asset: String
    let id: Int
    let name: String
    let requiredAlcohol: Double?
    let rankRequiredAlcohol: [Double]?
    let randomDrawRate: Double?
    let handCountDrawDecay: Double?
    let bForceMoveToSelectGlass: Bool?
    let bRequiresUnopenedGlass: Bool?
    let scripts: RawScripts?
    let ranks: [RawSkillRank]?
    let otherProperties: [String: AnyCodable]?

    struct RawScripts: Decodable {
        let skillType: String?
    }

    struct RawSkillRank: Decodable {
        let rank: Int
        let descriptionMain: String?
        let effects: [RawEffect]?

        struct RawEffect: Decodable {
            let effectClass: String?
            let exportType: String?
            let parametersCamel: [String: AnyCodable]?
        }
    }
}

private struct RawDrink: Decodable {
    let asset: String
    let id: Int
    let name: String
    let alcohol: Double
    let tp: Double?
    let additionalSkills: [RawDrinkSkillEntry]?
    let otherProperties: [String: AnyCodable]?

    struct RawDrinkSkillEntry: Decodable {
        let skill: String?
        let weight: Double?
    }
}

private struct RawFamSkill: Decodable {
    let asset: String
    let id: Int
    let name: String
    let cutInCategory: String?
    let skillDataMap: [RawSkillData]?

    struct RawSkillData: Decodable {
        let ranks: [RawRank]?

        struct RawRank: Decodable {
            let descriptionMain: String?
            let effects: [RawEffect]?

            struct RawEffect: Decodable {
                let famAbilityClass: String?
                // 目录中该字段可为 null/number —— 用 AnyCodable 避免整表解码失败
                let eventMagnitude: AnyCodable?
            }
        }
    }
}

private struct RawLevel: Decodable {
    let asset: String
    let rounds: [RawRound]?
    let rerollCostBase: Double?
    let advanceCondition: [String: AnyCodable]?
    let famSkillItems: [RawFamSkillEntry]?
    let famSkillComboBaseChance: Double?
    let famSkillCombos: [RawCombo]?
    let battleBgmByAlcohol: [RawBgmRule]?
    let searchBgm: String?
    // 语义目录已扁平化为资产名数组 / struct 数组（数据已证实：L3 没收/3胜归还 Silver+Gold）
    let keyItemsLostOnLevelStart: [String]?
    let keyItemsReturnedOnWin: [RawKeyItemsReturned]?

    struct RawKeyItemsReturned: Decodable {
        let levelWinCount: Int?
        let keyItems: [String]?
    }

    struct RawBgmRule: Decodable {
        let minAlcohol: Double?
        let sound: String?
    }

    struct RawRound: Decodable {
        let roundIndex: Int
        let famAlcoholMax: Double
        let rerollCostBaseOverride: Double?
    }

    struct RawFamSkillEntry: Decodable {
        let skill: String?
        let weight: Double?
        let changeCost: Double?
        let weightScaling: String?
    }

    struct RawCombo: Decodable {
        let bRandomPair: Bool?
        let SkillItem: AnyCodable?
        let PartnerSkillItem: AnyCodable?
        let Weight: Double?
        let ChangeCost: Double?
    }
}

private struct RawSoul: Decodable {
    let asset: String
    let id: String
    let name: String
    let requiredCoin: Int?
    let drawWeight: Double?
    let appearOn: String?
    let bGuaranteedWhenAvailable: Bool?
    let AppearCondition: [String: AnyCodable]?
    let AcquireEffect: [String: AnyCodable]?
    let PassiveEffect: [String: AnyCodable]?
    let NextRoundEffect: [String: AnyCodable]?
    let iconFlipbook: String?
    let menuIconFlipbook: String?
    let fixedSpotCandidates: [String]?
    let acquireScript: String?
}

// MARK: - Normalized dataset (mirror of data.ts exports)

public final class E2GameData {
    public let playerSkills: [E2PlayerSkillDef]
    public let playerSkillByAsset: [String: E2PlayerSkillDef]
    public let drinks: [E2DrinkDef]
    public let drinkByAsset: [String: E2DrinkDef]
    public let famRules: [E2FamRuleDef]
    public let famRuleByAsset: [String: E2FamRuleDef]
    public let transformRules: [E2TransformRule]
    public let drinkDeckPatterns: [E2DeckPattern]
    public let initialUnlockedDrinks: [String]
    public let initialAlcoholMax: Double
    public let hardFamAlcoholMultiplier: Double
    public let checkSkillAsset: String
    public let selfDestructTrickAsset: String?
    public let selfDestructUseCount: Int
    public let levels: [E2LevelDef]
    public let souls: [E2SoulDef]
    public let soulByAsset: [String: E2SoulDef]
    /// reverse §20（DT_PlayerLevelStatus 数据已证实）：20 级成长表
    public let playerLevels: [E2PlayerLevelRow]
    public let playerLevelByLevel: [Int: E2PlayerLevelRow]
    /// reverse §20.3 GetMaxPlayerLevel：表行数（表缺失默认 20）
    public let maxPlayerLevel: Int

    /// 便利常量：水 / 地狱生命之水 / 阿斯塔龙舌兰
    public static let drinkWater = "DA_Drink_0030"
    public static let drinkHellSpiritus = "DA_Drink_0040"
    public static let drinkAstaquila = "DA_Drink_0120"

    public init(catalog data: Data) throws {
        let raw = try JSONDecoder().decode(RawCatalog.self, from: data)

        // --- playerSkills（与 data.ts 逐行对齐） ---
        self.playerSkills = raw.playerSkills.map { s in
            let props = s.otherProperties ?? [:]
            return E2PlayerSkillDef(
                asset: s.asset,
                id: s.id,
                name: s.name,
                requiredAlcohol: s.requiredAlcohol ?? 0,
                rankRequiredAlcohol: s.rankRequiredAlcohol ?? [],
                // spec §4: 呕吐之吻使用 OffsetFromAlcoholMax 模式（数据已证实）
                rankOffsetFromAlcoholMax: props["RankRequiredAlcoholMode"]?.e2String == "EBCS_RankRequiredAlcoholMode::OffsetFromAlcoholMax",
                randomDrawRate: s.randomDrawRate ?? 0,
                handCountDrawDecay: s.handCountDrawDecay,
                forceMoveToSelectGlass: s.bForceMoveToSelectGlass ?? false,
                requiresUnopenedGlass: s.bRequiresUnopenedGlass ?? false,
                skillType: s.scripts?.skillType ?? "ActiveSkill",
                isSpecial: props["bIsSpecial"]?.e2Bool == true,
                passive: s.scripts?.skillType == "BuffDebuff",
                ranks: (s.ranks ?? []).map { r in
                    E2SkillRank(
                        rank: r.rank,
                        description: r.descriptionMain ?? "",
                        effects: (r.effects ?? []).map { e in
                            E2SkillEffect(
                                effectClass: e.effectClass ?? e.exportType ?? "",
                                params: e.parametersCamel ?? [:]
                            )
                        }
                    )
                }
            )
        }
        self.playerSkillByAsset = Dictionary(uniqueKeysWithValues: playerSkills.map { ($0.asset, $0) })

        // --- drinks ---
        self.drinks = raw.drinks.map { d in
            let props = d.otherProperties ?? [:]
            return E2DrinkDef(
                asset: d.asset,
                id: d.id,
                name: d.name,
                alcohol: d.alcohol,
                tp: d.tp ?? 0,
                drawOnlyByTransform: props["bDrawOnlyByTransform"]?.e2Bool == true,
                ignorePerGlassAlcoholEffects: props["bIgnorePerGlassAlcoholEffects"]?.e2Bool == true,
                isSpecial: props["bIsSpecial"]?.e2Bool == true,
                alcoholFollowsBartender: props["bAlcoholFollowsBartender"]?.e2Bool == true,
                additionalSpecialSkill: refAsset(props["AdditionalSpecialSkill"]),
                additionalSkills: (d.additionalSkills ?? [])
                    .compactMap { e -> E2DrinkSkillEntry? in
                        guard let skill = e.skill else { return nil }
                        return E2DrinkSkillEntry(skill: skill, weight: e.weight ?? 0)
                    }
            )
        }
        self.drinkByAsset = Dictionary(uniqueKeysWithValues: drinks.map { ($0.asset, $0) })

        // --- famRules（id==0 的 DA_FamSkillItem_Deck 为容器占位，不是规则） ---
        self.famRules = raw.famSkills.filter { $0.id != 0 }.map { f in
            let rank0 = f.skillDataMap?.first?.ranks?.first
            var abilityClasses: [String] = []
            var eventMagnitude: Double? = nil
            for e in rank0?.effects ?? [] {
                if let ability = e.famAbilityClass, !abilityClasses.contains(ability) {
                    abilityClasses.append(ability)
                }
                if let m = e.eventMagnitude?.e2Number { eventMagnitude = m }
            }
            return E2FamRuleDef(
                asset: f.asset,
                id: f.id,
                name: f.name,
                category: f.cutInCategory,
                description: rank0?.descriptionMain ?? "",
                abilityClasses: abilityClasses,
                eventMagnitude: eventMagnitude
            )
        }
        self.famRuleByAsset = Dictionary(uniqueKeysWithValues: famRules.map { ($0.asset, $0) })

        // --- mainRule ---
        let mr = raw.mainRule
        self.transformRules = (mr["drinkTransformRules"]?.e2Array ?? []).map { r in
            let obj = r.e2Object ?? [:]
            return E2TransformRule(
                sourceDrink: refAsset(obj["SourceDrink"]) ?? "",
                targetDrink: refAsset(obj["TargetDrink"]) ?? "",
                rate: obj["Rate"]?.e2Number ?? 0,
                requireTargetUnlocked: obj["bRequireTargetUnlocked"]?.e2Bool == true
            )
        }
        self.drinkDeckPatterns = (mr["drinkDeckPatterns"]?.e2Array ?? []).map { p in
            let obj = p.e2Object ?? [:]
            return E2DeckPattern(
                strongCount: Int(obj["StrongDrinkCount"]?.e2Number ?? 0),
                weakCount: Int(obj["WeakDrinkCount"]?.e2Number ?? 0),
                weight: obj["Weight"]?.e2Number ?? 0
            )
        }
        self.initialUnlockedDrinks = refArray(mr["initialUnlockedDrinks"])
        self.initialAlcoholMax = mr["initialAlcoholMax"]?.e2Number ?? 14
        self.hardFamAlcoholMultiplier = mr["hardModifiers"]?.e2Object?["FamAlcoholMaxMultiplier"]?.e2Number ?? 1.5
        self.checkSkillAsset = refAsset(mr["checkSkillItem"]) ?? "DA_SkillItemV2_0001"
        self.selfDestructTrickAsset = refAsset(mr["selfDestructTrick"])
        self.selfDestructUseCount = Int(mr["selfDestructUseCount"]?.e2Number ?? 3)

        // --- playerLevels（reverse §20：DT_PlayerLevelStatus 20 级成长表；表缺失默认 20 级 —— reverse §20.3） ---
        self.playerLevels = (raw.playerLevels ?? []).map { r in
            E2PlayerLevelRow(
                level: r.level,
                xpToThisLevel: r.xpToThisLevel ?? 0,
                xpToThisLevelHard: r.xpToThisLevelHard ?? -1,
                alcoholMax: r.alcoholMax ?? 0,
                trickCount: r.trickCount ?? 0,
                handLimit: r.handLimit ?? 0,
                lp: r.lp ?? 0,
                soulCapacity: r.soulCapacity ?? 0,
                soulVariety: r.soulVariety ?? 0
            )
        }
        self.playerLevelByLevel = Dictionary(uniqueKeysWithValues: playerLevels.map { ($0.level, $0) })
        self.maxPlayerLevel = playerLevels.last?.level ?? 20

        // --- levels ---
        self.levels = raw.levels.map { l in
            let ac = l.advanceCondition ?? [:]
            return E2LevelDef(
                asset: l.asset,
                rounds: (l.rounds ?? []).map { r in
                    E2LevelRound(
                        roundIndex: r.roundIndex,
                        famAlcoholMax: r.famAlcoholMax,
                        rerollCostBaseOverride: r.rerollCostBaseOverride ?? 0
                    )
                },
                rerollCostBase: l.rerollCostBase,
                advanceKeyItems: refArray(ac["RequiredKeyItems"]),
                requireScriptApproval: ac["bRequireScriptApproval"]?.e2Bool == true,
                requiredLevelWinCount: ac["RequiredLevelWinCount"]?.e2Number.map { Int($0) },
                famSkillItems: (l.famSkillItems ?? []).map { e in
                    E2FamSkillEntry(skill: e.skill ?? "", weight: e.weight ?? 0, changeCost: e.changeCost ?? 0,
                        weightScaling: e.weightScaling ?? "None")
                },
                famSkillComboBaseChance: l.famSkillComboBaseChance,
                famSkillCombos: (l.famSkillCombos ?? []).map { c in
                    E2FamSkillCombo(
                        skillA: refAsset(c.SkillItem),
                        skillB: refAsset(c.PartnerSkillItem),
                        weight: c.Weight ?? 1,
                        randomPair: c.bRandomPair == true,
                        changeCost: c.ChangeCost ?? 0
                    )
                },
                battleBgmByAlcohol: (l.battleBgmByAlcohol ?? []).compactMap { b in
                    guard let sound = b.sound else { return nil }
                    return E2BgmRule(minAlcohol: b.minAlcohol ?? 0, sound: sound)
                },
                searchBgm: l.searchBgm,
                keyItemsLostOnLevelStart: l.keyItemsLostOnLevelStart ?? [],
                keyItemsReturnedOnWin: (l.keyItemsReturnedOnWin ?? []).compactMap { e in
                    guard let count = e.levelWinCount, let items = e.keyItems, !items.isEmpty else { return nil }
                    return E2KeyItemsReturnedOnWin(levelWinCount: count, keyItems: items)
                }
            )
        }

        // --- souls ---
        self.souls = raw.souls.map { s in
            let ac = s.AppearCondition ?? [:]
            let ae = s.AcquireEffect ?? [:]
            let pe = s.PassiveEffect ?? [:]
            let ne = s.NextRoundEffect ?? [:]

            let appearCondition = E2SoulAppearCondition(
                requiredSoulIDs: ac["RequiredSoulIDs"]?.e2Array?.compactMap { $0.e2String },
                minGameLevel: ac["MinGameLevel"]?.e2Number.map { Int($0) },
                allowedGameLevels: ac["AllowedGameLevels"]?.e2Array?.compactMap { $0.e2Number.map { Int($0) } },
                requiredLevelWinCount: ac["RequiredLevelWinCount"]?.e2Number.map { Int($0) },
                requiredUnlockedSpecialDrinkCount: ac["RequiredUnlockedSpecialDrinkCount"]?.e2Number.map { Int($0) }
            )
            let acquireEffect = E2SoulAcquireEffect(
                grantKeyItems: refArray(ae["GrantKeyItems"]),
                rankUpSkillItems: refArray(ae["RankUpSkillItems"]),
                rankUpTo: ae["RankUpTo"]?.e2Number.map { Int($0) },
                unlockDrinks: refArray(ae["UnlockDrinks"])
            )
            let passiveEffect = E2SoulPassiveEffect(
                handLimitBonus: pe["HandLimitBonus"]?.e2Number.map { Int($0) },
                alcoholMaxBonus: pe["AlcoholMaxBonus"]?.e2Number,
                freeChangeCountBonus: pe["FreeChangeCountBonus"]?.e2Number.map { Int($0) }
            )
            let drawCandidates: [E2SkillWeight] = (ne["DrawSkillItemCandidates"]?.e2Array ?? []).compactMap { c in
                let obj = c.e2Object ?? [:]
                guard let skill = refAsset(obj["SkillItem"]) else { return nil }
                return E2SkillWeight(skill: skill, weight: obj["Weight"]?.e2Number ?? 1)
            }
            // 与 TS 对齐：先读 Drink 再读 DrinkItem，boost 取 Boost/RateBoost（目录实际字段
            // 为 RateMultiplier —— TS 同样读不到而落到 0，此处逐行保持该偏差）
            let rateBoosts: [E2DrinkRateBoost] = (ne["SpecialDrinkRateBoosts"]?.e2Array ?? []).compactMap { b in
                let obj = b.e2Object ?? [:]
                guard let drink = refAsset(obj["Drink"]) ?? refAsset(obj["DrinkItem"]) else { return nil }
                return E2DrinkRateBoost(
                    drink: drink,
                    boost: obj["Boost"]?.e2Number ?? obj["RateBoost"]?.e2Number ?? 0
                )
            }
            let nextRoundEffect = E2SoulNextRoundEffect(
                requiredAlcoholOffset: ne["RequiredAlcoholOffset"]?.e2Number,
                drawSkillItemCount: ne["DrawSkillItemCount"]?.e2Number.map { Int($0) },
                drawSkillItemCandidates: drawCandidates,
                alcoholMaxBonus: ne["AlcoholMaxBonus"]?.e2Number,
                coinGainedMultiplier: ne["CoinGainedMultiplier"]?.e2Number,
                freeChangeCountBonus: ne["FreeChangeCountBonus"]?.e2Number.map { Int($0) },
                specialDrinkRateBoosts: rateBoosts
            )

            return E2SoulDef(
                asset: s.asset,
                id: s.id,
                name: s.name,
                requiredCoin: s.requiredCoin ?? 0,
                drawWeight: s.drawWeight,
                appearOn: s.appearOn,
                guaranteedWhenAvailable: s.bGuaranteedWhenAvailable == true,
                appearCondition: appearCondition,
                acquireEffect: acquireEffect,
                passiveEffect: passiveEffect,
                nextRoundEffect: nextRoundEffect,
                iconFlipbook: s.iconFlipbook,
                menuIconFlipbook: s.menuIconFlipbook,
                fixedSpotCandidates: (s.fixedSpotCandidates ?? []).map { raw in
                    // 枚举前缀剥除（EBCS_SearchModeInteractPointID::WallMirror → WallMirror）——与 TS data.ts 对齐
                    raw.replacingOccurrences(of: "EBCS_SearchModeInteractPointID::", with: "")
                },
                acquireScript: s.acquireScript
            )
        }
        self.soulByAsset = Dictionary(uniqueKeysWithValues: souls.map { ($0.asset, $0) })
    }

    /// 恶魔之肝 / 烂醉 资产判断（数据已证实 passive）
    public func isPassiveAsset(_ asset: String) -> Bool {
        playerSkillByAsset[asset]?.passive == true
    }

    /// Loads `semanticsCatalog.json` from the target bundle. The JSON is copied
    /// into both the app target and the test target (see project.yml), so
    /// `Bundle(for:)` anchors resolve in either context — same pattern as v1.
    public static func load() -> E2GameData {
        let url = Bundle(for: E2BundleLookup.self).url(forResource: "semanticsCatalog", withExtension: "json")
        if let url, let data = try? Data(contentsOf: url), let gd = try? E2GameData(catalog: data) {
            return gd
        }
        fatalError("semanticsCatalog.json missing or invalid — it must be part of the target's resources")
    }

    /// Shared instance for app runtime use.
    public static let shared: E2GameData = E2GameData.load()
}

private final class E2BundleLookup {}
