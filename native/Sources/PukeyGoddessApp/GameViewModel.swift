//
//  GameViewModel.swift
//  Observable state container bridging GameEngine (pure) and SwiftUI.
//

import Foundation

final class GameViewModel: ObservableObject {
    @Published private(set) var state: GameState
    @Published var coinFlip: CoinFlipResult?

    let data: GameData
    private let saveStore = SaveStore()

    struct CoinFlipResult {
        let value: Int
        let firstTurn: Turn
    }

    init() {
        let data = GameData.shared
        self.data = data
        let endings = saveStore.loadEndings()
        if let saved = saveStore.load(), saved.phase != .intro {
            self.state = saved
        } else {
            self.state = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: endings)
        }
    }

    private func apply(_ newState: GameState) {
        state = newState
        saveStore.save(newState)
        saveStore.saveEndings(newState.unlockedEndings)
    }

    func newGame(difficulty: Difficulty) {
        coinFlip = nil
        apply(GameEngine.newGame(data: data, difficulty: difficulty, unlockedEndings: saveStore.loadEndings()))
    }

    func flipCoinAndStart() {
        let coin = Int.random(in: 0...Int.max)
        coinFlip = CoinFlipResult(value: coin, firstTurn: coin % 2 != 0 ? .player : .goddess)
        apply(GameEngine.startGame(data: data, state: state, coin: coin))
    }

    func giveTurnToPlayer() {
        apply(GameEngine.giveTurnToPlayer(state: state))
    }

    func selectGlass(_ id: Int) {
        apply(GameEngine.selectGlass(state: state, id: id))
    }

    func useSkill(_ asset: String) {
        apply(GameEngine.usePlayerSkill(data: data, state: state, skillAsset: asset))
    }

    func confirm() {
        apply(GameEngine.confirmSelection(state: state))
    }

    func reveal() {
        apply(GameEngine.resolveRound(data: data, state: state))
    }

    func nextRound() {
        apply(GameEngine.nextRound(data: data, state: state))
    }

    func buySoul(_ asset: String) {
        apply(GameEngine.buySoul(data: data, state: state, soulAsset: asset))
    }

    func leaveShop() {
        apply(GameEngine.leaveShopToNextStage(data: data, state: state))
    }

    func wipeSave() {
        saveStore.clear()
        coinFlip = nil
        apply(GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: saveStore.loadEndings()))
    }

    func skillName(_ asset: String) -> String {
        data.playerSkillByAsset[asset]?.name ?? asset
    }

    func soul(_ asset: String) -> SoulDefinition? {
        data.soulByAsset[asset]
    }
}
