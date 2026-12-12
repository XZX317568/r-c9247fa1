//
//  GameData.swift
//  GameCore — 1:1 port of src/gameData.ts data models.
//
//  Decodes the UE5.8-parsed dataset from `gameRules.json` inside the app bundle.
//

import Foundation

public struct DeckPattern: Codable, Equatable {
    public let strongCount: Int
    public let weakCount: Int
    public let weight: Double
}

public struct TransformRule: Codable, Equatable {
    public let sourceDrink: String?
    public let targetDrink: String?
    public let rate: Double
    public let requireTargetUnlocked: Bool
}

public struct DrinkSkillEntry: Codable, Equatable {
    public let skill: String?
    public let weight: Double
}

public struct DrinkDefinition: Codable, Equatable {
    public let asset: String
    public let id: Int
    public let name: String
    public let alcohol: Int
    public let tp: Int
    public let drawOnlyByTransform: Bool
    public let ignorePerGlassAlcoholEffects: Bool
    public let icon: String?
    public let additionalSkills: [DrinkSkillEntry]
}

public struct LevelRound: Codable, Equatable {
    public let roundIndex: Int
    public let famAlcoholMax: Int
    public let famTableLevel: Int
}

public struct BattleBgmEntry: Codable, Equatable {
    public let minAlcohol: Double
    public let sound: String?
}

public struct FamSkillItemEntry: Codable, Equatable {
    public let skill: String?
    public let weight: Double
    public let changeCost: Double
}

public struct LevelDefinition: Codable, Equatable {
    public let asset: String
    public let rounds: [LevelRound]
    public let battleBgmByAlcohol: [BattleBgmEntry]
    public let searchBgm: String?
    public let famSkillItems: [FamSkillItemEntry]
}

public struct PlayerSkillDefinition: Codable, Equatable {
    public let asset: String
    public let id: Int
    public let name: String
    public let description: String
    public let icon: String?
    public let requiredAlcohol: Int
    public let randomDrawRate: Double
    public let requiresUnopenedGlass: Bool
    public let effects: [String]
}

public struct FamSkillDefinition: Codable, Equatable {
    public let asset: String
    public let id: Int
    public let name: String
    public let description: String
    // In the parsed JSON this field is sometimes a texture asset path string,
    // sometimes null, sometimes a structured export — keep it flexible.
    public let icon: AnyCodable?
}

public struct SoulDefinition: Codable, Equatable {
    public let asset: String
    public let id: String
    public let category: String
    public let name: String
    public let descriptionMain: String
    public let descriptionSub: String
    public let requiredCoin: Int
    public let drawWeight: Double
    public let series: String
    public let unlockDrinks: [String]
}

public struct MainRule: Codable, Equatable {
    public let initialAlcoholMax: Int
    public let hardFamAlcoholMultiplier: Double
    public let initialUnlockedDrinks: [String]
    public let deckPatterns: [DeckPattern]
    public let transformRules: [TransformRule]
}

public struct GameRules: Codable, Equatable {
    public let generatedAt: String?
    public let source: String?
    public let mainRule: MainRule
    public let drinks: [DrinkDefinition]
    public let levels: [LevelDefinition]
    public let playerSkills: [PlayerSkillDefinition]
    public let famSkills: [FamSkillDefinition]
    public let souls: [SoulDefinition]
}

/// Minimal JSONValue representation so heterogeneous fields can be decoded
/// without crashing when the parser output shape differs per asset.
public enum AnyCodable: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: AnyCodable])
    case array([AnyCodable])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([AnyCodable].self) {
            self = .array(a)
        } else {
            self = .object((try? container.decode([String: AnyCodable].self)) ?? [:])
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .object(let o): try container.encode(o)
        case .array(let a): try container.encode(a)
        case .null: try container.encodeNil()
        }
    }
}

/// Runtime dataset with lookup maps, mirroring `gameData.ts`.
public final class GameData {
    public let rules: GameRules
    public let mainRule: MainRule
    public let allDrinks: [DrinkDefinition]
    public let allLevels: [LevelDefinition]
    public let allPlayerSkills: [PlayerSkillDefinition]
    public let allFamSkills: [FamSkillDefinition]
    public let allSouls: [SoulDefinition]

    public let drinkByAsset: [String: DrinkDefinition]
    public let playerSkillByAsset: [String: PlayerSkillDefinition]
    public let famSkillByAsset: [String: FamSkillDefinition]
    public let soulByAsset: [String: SoulDefinition]

    public init(rules: GameRules) {
        self.rules = rules
        self.mainRule = rules.mainRule
        self.allDrinks = rules.drinks
        self.allLevels = rules.levels
        self.allPlayerSkills = rules.playerSkills
        self.allFamSkills = rules.famSkills
        self.allSouls = rules.souls
        self.drinkByAsset = Dictionary(uniqueKeysWithValues: rules.drinks.map { ($0.asset, $0) })
        self.playerSkillByAsset = Dictionary(uniqueKeysWithValues: rules.playerSkills.map { ($0.asset, $0) })
        self.famSkillByAsset = Dictionary(uniqueKeysWithValues: rules.famSkills.map { ($0.asset, $0) })
        self.soulByAsset = Dictionary(uniqueKeysWithValues: rules.souls.map { ($0.asset, $0) })
    }

    public convenience init(jsonData: Data) throws {
        let rules = try JSONDecoder().decode(GameRules.self, from: jsonData)
        self.init(rules: rules)
    }

    /// Loads `gameRules.json` from the target bundle. The JSON is copied into
    /// both the app target and the test target, so `Bundle(for:)` anchors on
    /// this class resolve correctly in either context.
    public static func load() -> GameData {
        let url = Bundle(for: BundleLookup.self).url(forResource: "gameRules", withExtension: "json")
        if let url, let data = try? Data(contentsOf: url), let gd = try? GameData(jsonData: data) {
            return gd
        }
        fatalError("gameRules.json missing or invalid — it must be part of the target's resources")
    }

    /// Shared instance for app runtime use.
    public static let shared: GameData = GameData.load()

    /// Ending thumbnails ported from gameData.ts `endingThumbnails`.
    public static let endingThumbnails: [(id: String, title: String)] = [
        // 原作结局名（CS_EVENT_ENDxx 脚本注释与  资产名实证对齐，2026-12-12 结局分流修订）：
        // END_000 PERDITION（永劫沉沦）/ END_020 RIVEDER LE STELLE（重见繁星）/ END_030 COCYTUS（极寒冰狱）
        // END_040 DARLING DIED / END_050 SELF-POLLUTION / END_060 PANDORA'S BOX
        // END_070 BEHOLD, HELL IS WITHIN YOU（心生地狱）/ END_080 GODDESS REGAINED（女神重临）
        // END_090 PARADISE LOST（失乐园）/ END_100 A TOAST TO HELL（为地狱干杯）
        ("T_ENDING_000", "结局 000 · 永劫沉沦 PERDITION"),
        ("T_ENDING_010", "结局 010 · 沉沦卢苏里亚 LUSSURIA"),
        ("T_ENDING_020", "结局 020 · 重见繁星 RIVEDER LE STELLE"),
        ("T_ENDING_030", "结局 030 · 极寒冰狱 COCYTUS"),
        ("T_ENDING_040", "结局 040 · 达令之死 DARLING DIED"),
        ("T_ENDING_050", "结局 050 · 自我污染 SELF-POLLUTION"),
        ("T_ENDING_060", "结局 060 · 潘多拉之盒 PANDORA'S BOX"),
        ("T_ENDING_070", "结局 070 · 心生地狱 BEHOLD, HELL IS WITHIN YOU"),
        ("T_ENDING_080", "结局 080 · 女神重临 GODDESS REGAINED"),
        ("T_ENDING_090", "结局 090 · 失乐园 PARADISE LOST"),
        ("T_ENDING_100", "结局 100 · 为地狱干杯 A TOAST TO HELL"),
    ]
}

private final class BundleLookup {}
