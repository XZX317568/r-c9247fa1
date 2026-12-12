//
//  E2SaveStore.swift
//  GameCore2 — UserDefaults persistence for E2EngineState, with schema-versioned migration.
//
//  存档格式版本史:
//    v1 — 裸 E2EngineState JSON（无版本号；2025-12 之前全部存量存档）
//    v2 — 信封格式 {"schemaVersion":2, "state":{…E2EngineState…}}
//
//  迁移框架:
//    - 无 schemaVersion 的 JSON 视为 v1。
//    - 迁移为链式步骤表（v1→v2、v2→v3、…），每步是对「存档 JSON 对象」的
//      明确变换，顺序执行直至 currentVersion。新增引擎字段时：加一步迁移、
//      把 currentVersion 加一、在迁移函数里给旧档补默认值——不要只依赖
//      decodeIfPresent 凑合（它掩盖 schema 变更历史，坏档与旧档无法区分）。
//    - 无法迁移/无法解码的存档：原数据以 `<key>.bak.<时间戳>` 键备份保留，
//      主键清除（调用方回落到新开局），绝不静默覆盖丢档。
//
//  元进度分层（维持现状语义，引擎重置战斗状态时不动它们）:
//    - endingsKey / playedEventsKey：跨周目持久（结局收集是一次性收集品）
//    - 主存档内 searchMeta（三联画/兔子/残机）：周目内持久、重开清零
//

import Foundation

public enum E2SaveLoadResult: Equatable {
    /// 无存档
    case empty
    /// 读档成功（含迁移后成功）
    case loaded(E2EngineState)
    /// 存档损坏或来自更高版本，已备份并清除，调用方应新开局
    case corruptedBackedUp
}

public final class E2SaveStore {
    private let defaults: UserDefaults
    private let key: String

    /// 当前存档 schema 版本。新增不兼容/需补默认值的字段时 +1 并注册迁移步骤。
    public static let currentVersion = 2

    public init(defaults: UserDefaults = .standard, key: String = "pukey.native.gamestate.v2") {
        self.defaults = defaults
        self.key = key
    }

    // MARK: - 写入

    /// v2+ 磁盘格式信封。Codable 合成 encode 保证 state 嵌套为对象而非二次转义字符串。
    private struct Envelope: Codable {
        var schemaVersion: Int
        var state: E2EngineState
    }

    public func save(_ state: E2EngineState) {
        let envelope = Envelope(schemaVersion: Self.currentVersion, state: state)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        defaults.set(data, forKey: key)
    }

    // MARK: - 读取与迁移

    public func load() -> E2EngineState? {
        switch loadResult() {
        case .loaded(let state): return state
        case .empty, .corruptedBackedUp: return nil
        }
    }

    /// 完整读档语义：迁移链 + 坏档备份。UI 层用 load() 即可（保持旧签名）。
    public func loadResult() -> E2SaveLoadResult {
        guard let data = defaults.data(forKey: key) else { return .empty }

        // 1. 解析为 JSON 对象；不是合法 JSON 对象 → 坏档
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              var object = raw as? [String: Any] else {
            backupCorrupt(data: data, reason: "not-a-json-object")
            return .corruptedBackedUp
        }

        // 2. 版本判定：无 schemaVersion → v1（存量裸档）
        let version = (object["schemaVersion"] as? Int) ?? 1

        if version > Self.currentVersion {
            // 来自更高版本的存档（降级安装场景）：备份保留，绝不覆盖，
            // 主键清除否则每局新状态都会覆写它。
            backupCorrupt(data: data, reason: "future-version-\(version)")
            return .corruptedBackedUp
        }

        // 3. 链式迁移至当前版本
        var v = version
        while v < Self.currentVersion {
            guard let step = Self.migrations[v] else {
                backupCorrupt(data: data, reason: "no-migration-from-v\(v)")
                return .corruptedBackedUp
            }
            object = step(object)
            v += 1
        }

        // 4. 取出 state 子对象（v2+ 信封）或整体（若未来迁移重排，由各步保证形态）
        guard let stateObject = object["state"] as? [String: Any],
              let stateData = try? JSONSerialization.data(withJSONObject: stateObject),
              let state = try? JSONDecoder().decode(E2EngineState.self, from: stateData) else {
            backupCorrupt(data: data, reason: "decode-failed")
            return .corruptedBackedUp
        }
        return .loaded(state)
    }

    // MARK: - 迁移链（每步：存档 JSON 对象 → 迁移后的 JSON 对象）

    /// key 为「起始版本」。v1→v2：裸 E2EngineState 包装进信封。
    /// 后续 schema 变更在此追加 v2→v3 等步骤，每步必须自文档化变换内容。
    static let migrations: [Int: ([String: Any]) -> [String: Any]] = [
        1: { object in
            // v1 存档整体就是 E2EngineState；仅需包信封，字段本身不增删
            // （后加字段 confiscatedKeys/search/searchMeta/… 由 E2EngineState
            //   自定义 decoder 的 decodeIfPresent 默认值补齐——v1 与 v2 的
            //   字段集相同，故本步无字段级变换）。
            [
                "schemaVersion": 2,
                "state": object,
            ]
        },
    ]

    // MARK: - 坏档备份

    /// 损坏/不可迁移的原始数据备份到 `<key>.bak.<unix 时间戳>`，主键清除。
    /// 时间戳后缀保证多次坏档不互相覆盖；clear() 也不会清 .bak（见下）。
    private func backupCorrupt(data: Data, reason: String) {
        let stamp = Int(Date().timeIntervalSince1970)
        let backupKey = "\(key).bak.\(stamp)"
        // 同一秒内重复备份时附加 reason 区分，避免互相覆盖
        if defaults.data(forKey: backupKey) != nil {
            defaults.set(data, forKey: "\(backupKey).\(reason)")
        } else {
            defaults.set(data, forKey: backupKey)
        }
        defaults.removeObject(forKey: key)
    }

    /// 已备份的坏档键列表（调试用；备份不自动删除，留给玩家/客服抢救）
    public func backupKeys() -> [String] {
        defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix("\(key).bak.") }
            .sorted()
    }

    public func clear() {
        // 只清主键与一次性事件记录；.bak 备份与跨周目结局（endingsKey）不动。
        // 结局收集语义维持现状：wipeSave/截图测试清档不丢结局与坏档备份。
        defaults.removeObject(forKey: key)
        clearPlayedEvents()
    }

    /// Unlocked endings persist across playthroughs under their own key.
    public static let endingsKey = "pukey.native.unlockedEndings.v2"

    public func saveEndings(_ endings: [String]) {
        defaults.set(endings, forKey: E2SaveStore.endingsKey)
    }

    public func loadEndings() -> [String] {
        defaults.stringArray(forKey: E2SaveStore.endingsKey) ?? []
    }

    /// 已播放过的一次性剧情事件 id（EVE_000 开场等；跨周目持久，与结局同生命周期）。
    /// 截图测试冷启动（PG_WIPE_SAVE）会清掉全部 defaults —— 由 VM 层决定跳过开场事件，
    /// 不在这里做特判，保持存档语义纯粹。
    public static let playedEventsKey = "pukey.native.playedEvents.v2"

    public func markEventPlayed(_ id: String) {
        var played = loadPlayedEvents()
        if !played.contains(id) {
            played.append(id)
            defaults.set(played, forKey: E2SaveStore.playedEventsKey)
        }
    }

    public func loadPlayedEvents() -> [String] {
        defaults.stringArray(forKey: E2SaveStore.playedEventsKey) ?? []
    }

    public func clearPlayedEvents() {
        defaults.removeObject(forKey: E2SaveStore.playedEventsKey)
    }
}
