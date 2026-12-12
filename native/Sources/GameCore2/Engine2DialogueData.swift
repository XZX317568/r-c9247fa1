//
//  Engine2DialogueData.swift
//  GameCore2 —— dialogueData.json 解码与索引（1:1 对照 src/engine2/dialogue.ts 的 DialogueCatalog）。
//
//  数据管道：tools/build_dialogue_data.mjs 从六张本地化表生成
//  app/src/generated/dialogueData.json 并同步到 native/Resources/。
//  版权边界：JSON 只含原文文本与结构索引，不含任何音频二进制。
//

import Foundation

public struct E2DialogueEntry: Decodable {
    public let key: String
    public let zh: String
    public let group: String
    public let phase: String?
    public let sentence: String?
    public let table: String
    public let hasAudio: Bool
}

private struct RawDialogueData: Decodable {
    let entries: [E2DialogueEntry]
    let bartalkGroups: [String: [String]]
    let trickVoiceBySkillAsset: [String: String]
}

/// 对话数据索引（对照 TS DialogueCatalog）
public final class E2DialogueData {
    public let entries: [E2DialogueEntry]
    public let bartalkGroups: [String: [String]]
    public let trickVoiceBySkillAsset: [String: String]

    private let byKey: [String: E2DialogueEntry]
    private let byGroup: [String: [E2DialogueEntry]]

    public init(data: Data) throws {
        let raw = try JSONDecoder().decode(RawDialogueData.self, from: data)
        self.entries = raw.entries
        self.bartalkGroups = raw.bartalkGroups
        self.trickVoiceBySkillAsset = raw.trickVoiceBySkillAsset

        var byKey: [String: E2DialogueEntry] = [:]
        var groupMap: [String: [E2DialogueEntry]] = [:]
        for e in raw.entries {
            byKey[e.key] = e
            groupMap[e.group, default: []].append(e)
        }
        for (g, list) in groupMap {
            groupMap[g] = list.sorted { $0.key < $1.key }
        }
        self.byKey = byKey
        self.byGroup = groupMap
    }

    public func entry(_ key: String) -> E2DialogueEntry? {
        byKey[key]
    }

    public func groupEntries(_ group: String) -> [E2DialogueEntry] {
        byGroup[group] ?? []
    }

    /// 某醉意阶段的全部 BarTalk 组 id（对照 TS bartalkGroupsForPhase）
    public func bartalkGroups(forPhase phase: String) -> [String] {
        bartalkGroups.keys
            .filter { $0.hasPrefix("BAR_TALK_PHASE\(phase)_") }
            .sorted()
    }

    /// 组内变体 key（句序）
    public func variantKeys(_ group: String) -> [String] {
        groupEntries(group).map { $0.key }
    }

    /// 与 TS/E2AudioManager 同口径的醉意阶段分档
    public static func phaseSuffix(alcohol: Double, limit: Double) -> String {
        guard limit > 0 else { return "000" }
        let ratio = alcohol / limit
        if ratio >= 0.7 { return "040" }
        if ratio >= 0.35 { return "020" }
        return "000"
    }

    /// 无语音时字幕时长估算（对照 TS subtitleDuration）：0.28s/字 钳制 [1.8, 4.5]
    public static func subtitleDuration(_ text: String) -> Double {
        let chars = text.filter { !$0.isWhitespace }.count
        return min(4.5, max(1.8, Double(chars) / 3.6))
    }

    /// 有语音时字幕时长钳制 [1.2, 6.0]
    public static func clampVoiceDuration(_ sec: Double) -> Double {
        min(6.0, max(1.2, sec))
    }

    public static func load() -> E2DialogueData {
        let url = Bundle(for: E2DialogueBundleLookup.self).url(forResource: "dialogueData", withExtension: "json")
        if let url, let data = try? Data(contentsOf: url), let dd = try? E2DialogueData(data: data) {
            return dd
        }
        fatalError("dialogueData.json missing or invalid — it must be part of the target's resources")
    }

    public static let shared: E2DialogueData = E2DialogueData.load()
}

private final class E2DialogueBundleLookup {}
