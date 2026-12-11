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
    }

    /// Unlocked endings persist across playthroughs under their own key.
    public static let endingsKey = "pukey.native.unlockedEndings.v2"

    public func saveEndings(_ endings: [String]) {
        defaults.set(endings, forKey: E2SaveStore.endingsKey)
    }

    public func loadEndings() -> [String] {
        defaults.stringArray(forKey: E2SaveStore.endingsKey) ?? []
    }
}
