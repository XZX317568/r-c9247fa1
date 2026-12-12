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
    // —— 2026-12-12 结局分流/触发器补全新增状态快照（默认值为关闭态，对照 TS EventTriggerContext）——
    public var keyItems: [String] = []
    public var keysGained: [String] = []
    public var fragmentJustSpat: Bool = false
    public var overkillWins: Int = 0
    public var fateChoicePending: Bool = false
    public var hellgateChoicePending: Bool = false
    public var hellRecallPending: Bool = false
    public var selfDestructJustNow: Bool = false
    public var unlockedEndings: [String] = []
    public var levelAdvanced: Bool = false
    // —— 2026-12-12 一夜情线（EVE_090/100 纵贯线）新增快照（对照 TS EventTriggerContext）——
    /// 入房当夜（famRoomDoorChoice(.enterRoom) 落定瞬间）—— EVE_090_NIGHT 当夜演出输入
    public var oneNightJustNow: Bool = false
    /// 当夜首次解放色欲之魂 —— EVE_090_LUST（035 句）输入
    public var lustSoulJustLiberated: Bool = false
    /// END_010 LUSSURIA 达成瞬间 —— EVE_100 结局演出输入（优先级高于通用败北映射）
    public var lussuriaJustReached: Bool = false
    /// 翌晨晨谈待决（CS_EVENT_090_01 IF FamRoomMorningTalk 实证）—— EVE_090_MORNING 输入
    public var morningTalkPending: Bool = false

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

/// 一次性剧情事件触发判定（对照 TS eventsForTransition —— 2026-12-12 结局分流版）。
/// 证据链全部转写自 CS 脚本注释（docs/剧情事件侦察.md 详录）：实证条目标脚本名，推断条目标推断。
public enum E2EventTriggers {
    public static func eventsForTransition(_ ctx: E2EventTriggerContext) -> [String] {
        var ids: [String] = []
        func enter(_ phase: String) -> Bool { ctx.prevPhase != phase && ctx.nextPhase == phase }

        // 首次启动开场（原作：new game → 探索入店 → 开场白 → 第一战）
        if ctx.firstLaunch && !ctx.played("EVE_000") {
            ids.append("EVE_000")
        }

        // ---- 钥匙契约事件（CS_EVENT_030/050 实证·高置信） ----
        if ctx.keysGained.contains("DA_KeyItem_Silver") && !ctx.played("EVE_030") { ids.append("EVE_030") }
        if ctx.keysGained.contains("DA_KeyItem_Gold") && !ctx.played("EVE_050") { ids.append("EVE_050") }

        // ---- 战斗开场演出（LevelAdvanced 首战冒头 —— CS_EVENT_040_01/070_01/220_01 实证） ----
        if ctx.levelAdvanced && enter("playDrinkToBoard") {
            if ctx.levelIndex == 1 && !ctx.played("EVE_040") { ids.append("EVE_040") }
            if ctx.levelIndex == 2 {
                if !ctx.played("EVE_060") { ids.append("EVE_060") }
                if !ctx.played("EVE_070") { ids.append("EVE_070") }
            }
            if ctx.levelIndex == 3 && !ctx.played("EVE_220") { ids.append("EVE_220") }
            if ctx.levelIndex == 4 && !ctx.played("EVE_CHALLENGE_000") { ids.append("EVE_CHALLENGE_000") }
        }

        // ---- 胜利结算系 ----
        if enter("continueOrLeave") {
            // 碎片吐出最先播（CS_EVENT_GoddessFragment_00 实证「ほかの勝利イベントより前」）
            if ctx.fragmentJustSpat && !ctx.played("EVE_GoddessFragment") { ids.append("EVE_GoddessFragment") }
            if !ctx.played("EVE_010") { ids.append("EVE_010") }
            if ctx.levelIndex == 2 && ctx.levelWinCount >= 3 && !ctx.played("EVE_110") { ids.append("EVE_110") }
            if ctx.levelIndex == 3 && ctx.levelWinCount >= 3 && !ctx.played("EVE_230") { ids.append("EVE_230") }
            // EVE_080 超醉胜利（原作在胜利台本内 —— 本移植作为追加事件，推断·中置信）
            if ctx.overkillWins > 0 && ctx.levelIndex >= 2 && !ctx.played("EVE_080") { ids.append("EVE_080") }
        }

        // ---- 地狱之门 / 回想链（选择支驱动，CS_EVENT_120/200 实证） ----
        if ctx.hellgateChoicePending { ids.append("EVE_120") } // 门分支可重复（原作实证「話しかけるたびにここへ来る」）
        if ctx.hellRecallPending { ids.append("EVE_200") } // 回想链可重复

        // ---- 一夜情线（CS_EVENT_090_00/01 + CS_EVENT_100_00 + CS_Search_FamRoomMemo/Exit/Door 实证链） ----
        // 非一次性：每次入房/每个翌晨都播（原作 @RunScript 无 once 语义 —— 与 EVE_120 同口径）。
        // 顺序（CS_EVENT_090_00 实证脚本顺序）：当夜 000~020 →（首次）035 色欲解放 → 翌晨 memo（UI 层）
        // → 内扉出房 → 晨谈 040~060。第 3 次入房由 lussuriaJustReached 接 EVE_100 结局演出。
        if ctx.oneNightJustNow {
            ids.append("EVE_090_NIGHT")
            if ctx.lustSoulJustLiberated { ids.append("EVE_090_LUST") }
        }
        if ctx.morningTalkPending {
            ids.append("EVE_090_MORNING") // CS_EVENT_090_01 实证（EVE_090_040~060）
        }
        // LUSSURIA 结局演出（原作实证：漫画未闭即入 CS_EVENT_100_00）——排在结局 id 映射之前
        if ctx.lussuriaJustReached && !ids.contains("EVE_100") { ids.append("EVE_100") }

        // ---- 结局事件按 endingId 精确分流（CS 实证 —— 取代旧统一低置信映射） ----
        if let endingId = ctx.endingId {
            let endingEvent: [String: String] = [
                "T_ENDING_000": "EVE_020",   // END_000/平手 —— 最接近的死亡演出
                "T_ENDING_010": "EVE_020",   // END_010/败北（原作残机尽败北 CS_EVENT_020_00 实证）
                "T_ENDING_040": "EVE_END05",   // END_040 DARLING DIED（实证）
                "T_ENDING_050": "EVE_END06",     // END_050 SELF-POLLUTION（实证）
                "T_ENDING_060": "EVE_END07",  // END_060 PANDORA（实证 —— END07 正统链已接通：吧台画 FEMMEART_03 确认 OK → reachPandoraEnding）
                "T_ENDING_020": "EVE_END02",     // END_020 RIVEDER LE STELLE（实证）
                "T_ENDING_030": "EVE_END03",     // END_030 COCYTUS（实证）
                "T_ENDING_070": "EVE_END08",     // END_070 BEHOLD, HELL IS WITHIN YOU（实证）
                "T_ENDING_080": "EVE_END09",     // END_080 GODDESS REGAINED（实证）
                "T_ENDING_090": "EVE_END10",     // END_090 PARADISE LOST（实证；StaffRoll+EPILOGUE 链接续）
                "T_ENDING_100": "EVE_CHALLENGE_100", // END_100 A TOAST TO HELL（实证）
            ]
            // END_010 LUSSURIA 特判（2026-12-12 一夜情线接通）：lussuriaJustReached 时
            // EVE_100 已在一夜情分支排队（原作实证演出链），跳过通用 T_ENDING_010 → EVE_020 败北映射。
            // 占位冲突如实标注：移植原型 a18_endingLose 同为 T_ENDING_010（普通败北），
            // 而原作 T_ENDING_010 即 LUSSURIA（CS_EVENT_100_00 @ShowEnding 实证）——
            // 本特判只修正演出分流，不改结局 id 归属。
            let isLussuriaPresentation = endingId == "T_ENDING_010" && ctx.lussuriaJustReached
            if let ev = endingEvent[endingId], !ctx.played(ev), !isLussuriaPresentation { ids.append(ev) }
            // END10 实证顺序（CS_EVENT_END10_00）：EVE_END10 → StaffRoll → EPILOGUE
            if endingId == "T_ENDING_090" {
                if !ctx.played("EVE_STAFFROLL") { ids.append("EVE_STAFFROLL") }
                if !ctx.played("EVE_EPILOGUE") { ids.append("EVE_EPILOGUE") } // EPILOGUE_000 系实证
            }
            if endingId == "T_ENDING_100" && !ctx.played("EVE_EPILOGUE_CHALLENGE") {
                ids.append("EVE_EPILOGUE_CHALLENGE") // EPILOGUE_010 系实证（CHALLENGE_100 無音 C088）
            }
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
