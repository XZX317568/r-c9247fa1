//
//  E2SaveStore.swift
//  GameCore2 — UserDefaults persistence for E2EngineState.
//
//  Mirrors the v1 SaveStore pattern: the full state tree is Codable, so a
//  lossless round-trip is trivial. Keys are namespaced `*.v2` so v1 and v2
//  saves never collide on the same device.
//

import Foundation

public final class E2SaveStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "pukey.native.gamestate.v2") {
        self.defaults = defaults
        self.key = key
    }

    public func save(_ state: E2EngineState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }

    public func load() -> E2EngineState? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(E2EngineState.self, from: data)
    }

    public func clear() {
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
