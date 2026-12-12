//
//  Engine2EventData.swift
//  GameCore2 —— 剧情事件播放层数据与纯状态机（1:1 对照 src/engine2/events.ts）。
//
//  数据管道：tools/build_events_data.mjs 从原作 ChobiScript（CS_EVENT_*）的
//  SourceText 线性提取台词+动画演出流，生成 eventsData.json 并同步到 native/Resources/。
//  触发映射置信度与证据链见 ios_port/docs/剧情事件侦察.md。
//
//  降级承诺：事件无语音（实测 EVE 表零同名音频）；flipbook 缺失或原作视频演出
//  未转换时 line.flipbook 可能为 nil 或近似素材 —— UI 层静默降级 emoji，绝不崩溃。
//

import Foundation

public struct E2EventLine: Decodable, Equatable {
    public let key: String
    public let text: String
    public let anim: String?
    public let flipbook: String?
    public let loop: Bool
}

public struct E2StoryEvent: Decodable, Equatable {
    public let id: String
    public let lines: [E2EventLine]
}

private struct RawEventsData: Decodable {
    let events: [String: E2StoryEvent]
}

/// 事件数据索引（对照 TS EventsData）
public final class E2EventData {
    public let events: [String: E2StoryEvent]

    public init(data: Data) throws {
        let raw = try JSONDecoder().decode(RawEventsData.self, from: data)
        self.events = raw.events
    }

    public func event(_ id: String) -> E2StoryEvent? {
        events[id]
    }

    public static func load() -> E2EventData {
        let url = Bundle(for: E2EventBundleLookup.self).url(forResource: "eventsData", withExtension: "json")
        if let url, let data = try? Data(contentsOf: url), let ed = try? E2EventData(data: data) {
            return ed
        }
        fatalError("eventsData.json missing or invalid — it must be part of the target's resources")
    }

    public static let shared: E2EventData = E2EventData.load()
}

private final class E2EventBundleLookup {}

// MARK: - 触发映射（对照 TS eventsForTransition；置信度注释与 TS 侧一致）

public struct E2EventTriggerContext {
    public var firstLaunch: Bool
    public var levelIndex: Int
    public var levelWinCount: Int
    public var prevPhase: String
    public var nextPhase: String
    public var winner: String?
    public var played: (String) -> Bool
    public var endingId: String?

    public init(firstLaunch: Bool, levelIndex: Int, levelWinCount: Int, prevPhase: String,
                nextPhase: String, winner: String?, played: @escaping (String) -> Bool, endingId: String?) {
        self.firstLaunch = firstLaunch
        self.levelIndex = levelIndex
        self.levelWinCount = levelWinCount
        self.prevPhase = prevPhase
        self.nextPhase = nextPhase
        self.winner = winner
        self.played = played
        self.endingId = endingId
    }
}

/// 一次性剧情事件触发判定（对照 TS eventsForTransition）。
/// 证据链：
///  - EVE_000：CS_EVENT_000_00/01 原作 new game 开场（实测·高置信）
///  - EVE_010：CS_EVENT_010_00 注释「ファムに初回勝利時」，由 CS_Battle_Win 调用（高置信）
///  - EVE_110：CS_EVENT_110_00 注释「LEVEL3 の最終勝利（3 勝目）」（高置信）
///  - EVE_230：CS_EVENT_230_00 注释「LEVEL4 の最終勝利（3 勝目）」（高置信）
///  - EVE_END02：通关胜利统一映射脱出结局（推断·低置信：原作 END 分流条件
///    依赖探索模式收集要素，本移植无探索模式）
public enum E2EventTriggers {
    public static func eventsForTransition(_ ctx: E2EventTriggerContext) -> [String] {
        var ids: [String] = []

        if ctx.firstLaunch && !ctx.played("EVE_000") {
            ids.append("EVE_000")
        }

        if ctx.prevPhase != "continueOrLeave" && ctx.nextPhase == "continueOrLeave" && !ctx.played("EVE_010") {
            ids.append("EVE_010")
        }

        if ctx.nextPhase == "continueOrLeave" && ctx.prevPhase != "continueOrLeave" {
            if ctx.levelIndex == 2 && ctx.levelWinCount >= 3 && !ctx.played("EVE_110") {
                ids.append("EVE_110")
            }
            if ctx.levelIndex == 3 && ctx.levelWinCount >= 3 && !ctx.played("EVE_230") {
                ids.append("EVE_230")
            }
        }

        if ctx.nextPhase == "victory" && ctx.prevPhase != "victory" && !ctx.played("EVE_END02") {
            ids.append("EVE_END02")
        }

        return ids
    }
}

// MARK: - 播放状态机（对照 TS EventPlayback / EventQueue；驱动方计时）

public struct E2EventPlayback {
    public let event: E2StoryEvent
    public private(set) var index = 0
    public var fastForward = false

    public init(event: E2StoryEvent) {
        self.event = event
    }

    public func currentLine() -> E2EventLine? {
        event.lines.indices.contains(index) ? event.lines[index] : nil
    }

    /// 推进一句；返回 false 表示事件播完
    @discardableResult
    public mutating func advance() -> Bool {
        guard index < event.lines.count else { return false }
        index += 1
        return index < event.lines.count
    }

    /// 当前句显示秒数（无语音按字数 0.28s/字 钳制 [2.0, 5.5]；快进 0.4）
    public func currentDuration() -> Double {
        guard let line = currentLine() else { return 0 }
        if fastForward { return 0.4 }
        let chars = line.text.filter { !$0.isWhitespace }.count
        return min(5.5, max(2.0, Double(chars) / 3.6))
    }

    public var finished: Bool {
        index >= event.lines.count
    }
}

/// 事件队列：多触发排队去重，一次播一个（对照 TS EventQueue）
public struct E2EventQueue {
    private var pending: [String] = []
    public private(set) var activeId: String?

    public init() {}

    public mutating func enqueue(_ id: String) {
        if activeId == id || pending.contains(id) { return }
        pending.append(id)
    }

    /// 取下一个应播事件 id（激活中不重取；无则 nil）
    public mutating func next() -> String? {
        if let activeId { return activeId }
        activeId = pending.isEmpty ? nil : pending.removeFirst()
        return activeId
    }

    public mutating func finishActive() {
        activeId = nil
    }

    public var idle: Bool {
        activeId == nil && pending.isEmpty
    }

    public mutating func clear() {
        pending = []
        activeId = nil
    }
}
