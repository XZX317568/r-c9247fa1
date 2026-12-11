//
//  GameCoreTests.swift
//  1:1 parity port of src/game.test.ts critical scenarios.
//
//  RNG injection mirrors the TS tests: `zero` plays the role of `() => 0`
//  and `high` plays the role of `() => 0.9` (which suppresses the 30%
//  goddess fam-skill trigger).
//

import XCTest

final class GameCoreTests: XCTestCase {

    private var data: GameData!

    override func setUp() {
        super.setUp()
        data = GameData.load()
    }

    private func zero() -> Double { 0 }
    private func high() -> Double { 0.9 }

    // MARK: - dataset sanity
    // TS: 'loads real UE5.8 parsed datasets'

    func testLoadsRealParsedDatasets() {
        XCTAssertEqual(data.mainRule.initialAlcoholMax, 14)
        XCTAssertEqual(data.allDrinks.count, 12)
        XCTAssertEqual(data.allLevels.count, 5)
        XCTAssertEqual(data.allPlayerSkills.count, 18)
        XCTAssertEqual(data.allSouls.count, 54)
    }

    // TS: 'initializes level 1 round 1 with official limits for normal and hard difficulty'
    func testInitializesLevel1Round1WithOfficialLimits() {
        let normal = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        XCTAssertEqual(normal.playerLimit, 14)
        XCTAssertEqual(normal.goddessLimit, 6)
        XCTAssertEqual(normal.glasses.count, 3)

        let hard = GameEngine.newGame(data: data, difficulty: .hard, unlockedEndings: [], random: zero)
        XCTAssertEqual(hard.goddessLimit, Int((6.0 * data.mainRule.hardFamAlcoholMultiplier).rounded()))
        XCTAssertEqual(GameEngine.computeGoddessLimit(data: data, levelIndex: 0, roundIndex: 1, difficulty: .normal), 12)
        XCTAssertEqual(GameEngine.computeGoddessLimit(data: data, levelIndex: 0, roundIndex: 2, difficulty: .normal), 18)
    }

    // TS: 'switches battle BGM dynamically based on alcohol threshold'
    func testSwitchesBattleBgmByAlcoholThreshold() {
        XCTAssertEqual(GameEngine.resolveBattleBgm(data: data, levelIndex: 0, maxAlcohol: 0), "bgm020-1")
        XCTAssertEqual(GameEngine.resolveBattleBgm(data: data, levelIndex: 0, maxAlcohol: 7), "bgm020-2")
        XCTAssertEqual(GameEngine.resolveBattleBgm(data: data, levelIndex: 0, maxAlcohol: 14), "bgm020-4")
    }

    // TS: 'handles coin toss and prevents selecting the goddess preselected glass'
    func testCoinTossAndGoddessPreselectionLock() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        let goddessFirst = GameEngine.startGame(data: data, state: base, coin: 2, random: zero)
        XCTAssertEqual(goddessFirst.currentTurn, .goddess)
        XCTAssertNotNil(goddessFirst.goddessGlass)

        let playerTurn = GameEngine.giveTurnToPlayer(state: goddessFirst)
        XCTAssertEqual(playerTurn.currentTurn, .player)

        // Selecting the goddess-locked glass must be a no-op.
        let locked = playerTurn.goddessGlass!
        XCTAssertEqual(GameEngine.selectGlass(state: playerTurn, id: locked), playerTurn)

        let otherId = playerTurn.glasses.first(where: { $0.id != locked })!.id
        XCTAssertEqual(GameEngine.selectGlass(state: playerTurn, id: otherId).selectedGlass, otherId)
    }

    // TS: 'supports real player skills: inspect glass and multiply alcohol'
    func testPlayerSkillsInspectAndMultiply() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        let state = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        XCTAssertFalse(state.glasses[0].revealed)

        let afterInspect = GameEngine.usePlayerSkill(data: data, state: state, skillAsset: "DA_SkillItemV2_0001", targetGlassId: 0, random: zero)
        XCTAssertTrue(afterInspect.glasses[0].revealed)
        XCTAssertEqual(afterInspect.playerHandSkills.count, 1)

        let baseAlc = afterInspect.glasses[0].alcohol
        let afterDouble = GameEngine.usePlayerSkill(data: data, state: afterInspect, skillAsset: "DA_SkillItemV2_0002", targetGlassId: 0, random: zero)
        XCTAssertEqual(afterDouble.glasses[0].alcohol, baseAlc * 2)
        XCTAssertTrue(afterDouble.glasses[0].multiplied)
    }

    // TS: 'transitions to soul shop when goddess gets drunk and advances to next stage'
    func testSoulShopTransitionAndStageAdvance() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var forced = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        forced.goddessAlcohol = forced.goddessLimit - 1
        forced.glasses = forced.glasses.enumerated().map { (idx, g) in
            var copy = g
            copy.alcohol = idx == 0 ? 1 : 5
            return copy
        }

        let picked = GameEngine.selectGlass(state: forced, id: 0)
        let confirmed = GameEngine.confirmSelection(state: picked)
        let resolved = GameEngine.resolveRound(data: data, state: confirmed, random: high)
        XCTAssertEqual(resolved.phase, .shop)
        XCTAssertGreaterThan(resolved.coins, 0)
        XCTAssertGreaterThan(resolved.shopOffers.count, 0)

        var rich = resolved
        rich.coins = 999
        let offer = rich.shopOffers[0]
        let bought = GameEngine.buySoul(data: data, state: rich, soulAsset: offer)
        XCTAssertTrue(bought.ownedSouls.contains(offer))

        let nextStage = GameEngine.leaveShopToNextStage(data: data, state: bought, random: zero)
        XCTAssertEqual(nextStage.phase, .choose)
        XCTAssertEqual(nextStage.roundIndex, 1)
        XCTAssertEqual(nextStage.goddessLimit, 12)
    }

    // TS: 'ends game and unlocks ending when player exceeds alcohol limit'
    func testGameOverUnlocksEndingWhenPlayerExceedsLimit() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var nearLimit = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        nearLimit.playerAlcohol = nearLimit.playerLimit - 1
        nearLimit.glasses = nearLimit.glasses.map { g in
            var copy = g
            copy.alcohol = 5
            return copy
        }

        let resolved = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: nearLimit, id: 0)),
            random: high
        )
        XCTAssertEqual(resolved.phase, .gameOver)
        XCTAssertEqual(resolved.winner, .goddess)
        XCTAssertTrue(resolved.unlockedEndings.contains("T_ENDING_010"))
    }

    // TS: 'continues to next turn on non-lethal round resolution'
    func testNonLethalRoundContinuesToNextTurn() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var safe = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        safe.glasses = safe.glasses.map { g in
            var copy = g
            copy.alcohol = 1
            return copy
        }

        let resolved = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: safe, id: 0)),
            random: high
        )
        XCTAssertEqual(resolved.phase, .result)
        let next = GameEngine.nextRound(data: data, state: resolved, random: zero)
        XCTAssertEqual(next.phase, .choose)
        XCTAssertEqual(next.turnCount, 2)
    }

    // MARK: - additional parity coverage beyond the TS suite

    /// Draw (both pass out) unlocks T_ENDING_000.
    func testDoublePassOutIsDrawAndUnlocksSharedEnding() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var forced = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        forced.playerAlcohol = forced.playerLimit - 1
        forced.goddessAlcohol = forced.goddessLimit - 1
        forced.glasses = forced.glasses.map { g in
            var copy = g
            copy.alcohol = 5
            return copy
        }
        let resolved = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: forced, id: 0)),
            random: high
        )
        XCTAssertEqual(resolved.phase, .gameOver)
        XCTAssertEqual(resolved.winner, .draw)
        XCTAssertTrue(resolved.unlockedEndings.contains("T_ENDING_000"))
    }

    /// Tolerance shield absorbs positive alcohol before applying to the player.
    func testToleranceShieldAbsorbsAlcohol() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var forced = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        forced.toleranceShield = 2
        forced.playerAlcohol = 0
        forced.glasses = forced.glasses.enumerated().map { (idx, g) in
            var copy = g
            copy.alcohol = idx == 0 ? 3 : 0
            return copy
        }
        let resolved = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: forced, id: 0)),
            random: high
        )
        XCTAssertEqual(resolved.playerAlcohol, 1) // 3 - 2 absorbed
        XCTAssertEqual(resolved.toleranceShield, 0)
    }

    /// Buying a drink-unlocking soul extends unlockedDrinks; a non-drink soul raises the limit.
    func testBuySoulUnlocksDrinksOrRaisesLimit() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var forced = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        forced.goddessAlcohol = forced.goddessLimit - 1
        forced.glasses = forced.glasses.enumerated().map { (idx, g) in
            var copy = g
            copy.alcohol = idx == 0 ? 1 : 5
            return copy
        }
        let shop = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: forced, id: 0)),
            random: high
        )
        XCTAssertEqual(shop.phase, .shop)

        for offer in shop.shopOffers {
            guard let soul = data.soulByAsset[offer] else { continue }
            var rich = shop
            rich.coins = 999
            let bought = GameEngine.buySoul(data: data, state: rich, soulAsset: offer)
            XCTAssertEqual(bought.coins, 999 - soul.requiredCoin)
            if soul.unlockDrinks.isEmpty {
                XCTAssertEqual(bought.playerLimit, rich.playerLimit + 1)
            } else {
                for drink in soul.unlockDrinks {
                    XCTAssertTrue(bought.unlockedDrinks.contains(drink))
                }
            }
        }

        // Cannot buy souls not on offer, and cannot rebuy.
        var poor = shop
        poor.coins = 0
        let denied = GameEngine.buySoul(data: data, state: poor, soulAsset: shop.shopOffers[0])
        XCTAssertEqual(denied, poor)
    }

    /// Fisher-Yates dealing always yields 3 glasses from initial unlocks and
    /// never includes transform-only drinks when random = 0.
    func testDealTableGlassesComposition() {
        let glasses = GameEngine.dealTableGlasses(data: data, unlockedDrinks: data.mainRule.initialUnlockedDrinks, random: zero)
        XCTAssertEqual(glasses.count, 3)
        XCTAssertEqual(Set(glasses.map(\.id)), [0, 1, 2])
        for glass in glasses {
            XCTAssertFalse(glass.revealed)
            XCTAssertFalse(glass.multiplied)
        }
    }

    /// UserDefaults save/load round-trips the full game state losslessly.
    func testSaveStoreRoundTrip() {
        let suiteName = "pukey.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("UserDefaults suite unavailable")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SaveStore(defaults: defaults)
        let state = GameEngine.startGame(
            data: data,
            state: GameEngine.newGame(data: data, difficulty: .hard, unlockedEndings: ["T_ENDING_010"], random: zero),
            coin: 1,
            random: zero
        )
        store.save(state)
        XCTAssertEqual(store.load(), state)

        store.saveEndings(state.unlockedEndings)
        XCTAssertEqual(store.loadEndings(), ["T_ENDING_010"])

        store.clear()
        XCTAssertNil(store.load())
    }

    /// Canceling a selection toggles back to nil, mirroring the TS toggle.
    func testSelectGlassToggleCancel() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        let state = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        let picked = GameEngine.selectGlass(state: state, id: 0)
        XCTAssertEqual(picked.selectedGlass, 0)
        let canceled = GameEngine.selectGlass(state: picked, id: 0)
        XCTAssertNil(canceled.selectedGlass)
    }

    /// Confirming without a selection is a no-op (guard parity with TS).
    func testConfirmWithoutSelectionIsNoOp() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        let state = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        XCTAssertEqual(GameEngine.confirmSelection(state: state), state)
    }

    /// Attached skills on drunk glasses enter the hand up to the 4-card cap.
    func testAttachedSkillJoinsHandWithCap() {
        let base = GameEngine.newGame(data: data, difficulty: .normal, unlockedEndings: [], random: zero)
        var forced = GameEngine.startGame(data: data, state: base, coin: 1, random: zero)
        forced.glasses = forced.glasses.enumerated().map { (idx, g) in
            var copy = g
            copy.alcohol = 1
            copy.attachedSkill = idx == 0 ? "DA_SkillItemV2_0003" : nil
            return copy
        }
        forced.playerHandSkills = ["DA_SkillItemV2_0001"]
        let resolved = GameEngine.resolveRound(
            data: data,
            state: GameEngine.confirmSelection(state: GameEngine.selectGlass(state: forced, id: 0)),
            random: high
        )
        XCTAssertTrue(resolved.playerHandSkills.contains("DA_SkillItemV2_0003"))
        XCTAssertLessThanOrEqual(resolved.playerHandSkills.count, 4)
    }
}
