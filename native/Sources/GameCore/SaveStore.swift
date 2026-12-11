//
//  SaveStore.swift
//  GameCore — UserDefaults persistence for GameState.
//
//  Mirrors the web prototype's localStorage save/load role: the full
//  GameState struct is Codable, so a lossless round-trip is trivial.
//

import Foundation

public final class SaveStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "pukey.native.gamestate.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func save(_ state: GameState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }

    public func load() -> GameState? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(GameState.self, from: data)
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }

    /// Unlocked endings persist across playthroughs under their own key.
    public static let endingsKey = "pukey.native.unlockedEndings.v1"

    public func saveEndings(_ endings: [String]) {
        defaults.set(endings, forKey: SaveStore.endingsKey)
    }

    public func loadEndings() -> [String] {
        defaults.stringArray(forKey: SaveStore.endingsKey) ?? []
    }
}
