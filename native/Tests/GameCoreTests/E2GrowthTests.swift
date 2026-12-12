//
//  E2GrowthTests.swift
//  GameCore2 — reverse §20-§25 玩家成长系统测试（对照 TS engine.test.ts 成长 describe 块）。
//  第三轮 native 反汇编实证：XP=饮酒量 1:1 / 跨级连升 / LP 计数器 / 自毁 per-trick 计数。
//

import XCTest

final class E2GrowthTests: XCTestCase {

    private var data: E2GameData!

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
    }

    private func rng(_ v: Double) -> E2Random {
        { v }
    }

    private func glassWith(_ id: Int, asset: String) -> E2Glass {
        let def = data.drinkByAsset[asset]!
        return E2Glass(
            id: id,
            drinkAsset: asset,
            alcohol: def.alcohol,
            baseAlcohol: def.alcohol,
            revealed: false,
            consumed: false,
            specialSkill: def.additionalSpecialSkill
        )
    }

    private func battlePlayerFirst() -> E2EngineState {
        Engine2.newBattle(data: data, random: rng(0.99))
    }

    private func battleAtTrick() -> E2EngineState {
        Engine2.acceptBoard(data: data, state: battlePlayerFirst(), random: rng(0.5))
    }

    private func battleAtSelect() -> E2EngineState {
        Engine2.passTrick(data: data, state: battleAtTrick(), random: rng(0.5))
    }

    private func withHand(_ state: E2EngineState, _ assets: [String]) -> E2EngineState {
        var s = state
        s.hand = assets.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
        return s
    }

    /// 玩家喝 1 杯酒 + 梵喝爆（胜利用例）
    private func victoryWithPlayerDrink(_ playerDrink: String, playerAlcohol: Double,
                                        bartenderAlcohol: Double, bartenderLimit: Double,
                                        consumed: Int = 0, playerLimitBase: Double? = nil) -> E2EngineState {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: playerDrink), glassWith(1, asset: "DA_Drink_0040"), glassWith(2, asset: "DA_Drink_0040")]
        s.playerAlcohol = playerAlcohol
        s.bartenderAlcohol = bartenderAlcohol
        s.bartenderLimit = bartenderLimit
        s.bartenderGlassIds = [1]
        s.playerGlassIds = []
        s.waitingOn = .player
        s.battleAlcoholConsumed = consumed
        if let base = playerLimitBase { s.playerLimitBase = base }
        return Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
    }

    private func settleTest(_ state: E2EngineState, consumed: Int) -> E2EngineState {
        var s = state
        s.battleAlcoholConsumed = consumed
        return Engine2.settleBattleXP(data: data, state: s, showGrowthScreen: true).state
    }

    func testGrowthXPIsBattleDrinkingOneToOne() {
        // XP = 本场饮酒量 1:1（DA_Drink_0010 度数 1 → totalXP+1 —— reverse §20.1 实证）
        let won = victoryWithPlayerDrink("DA_Drink_0010", playerAlcohol: 0, bartenderAlcohol: 0, bartenderLimit: 6)
        XCTAssertEqual(won.winner, .player)
        XCTAssertEqual(won.battleAlcoholConsumed, 1)
        XCTAssertEqual(won.totalXP, 1)
        XCTAssertEqual(won.playerLevel, 1)
    }

    func testGrowthMultiLevelUp() {
        // 跨级连升：XP 100 → L1 直达 L4（累计 30+33+37=100，表数据实证）
        let lv = settleTest(Engine2.newBattle(data: data, random: rng(0.99)), consumed: 100)
        XCTAssertEqual(lv.playerLevel, 4)
        XCTAssertEqual(lv.totalXP, 100)
    }

    func testGrowthAlcoholMaxIncrementApplied() {
        // 升级写值：L1→L2 醉意基础上限 +1（表 15→16 增量；InitialAlcoholMax=14 是修正项 —— reverse §22 裁决）
        let lv = settleTest(Engine2.newBattle(data: data, random: rng(0.99)), consumed: 30)
        XCTAssertEqual(lv.playerLevel, 2)
        XCTAssertEqual(lv.playerLimitBase, 15, accuracy: 0.001) // 14 + (16-15)
    }

    func testGrowthLPIncrement() {
        // L2→L3 残机 0→1（表 LP 列数据已证实）
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        s.playerLevel = 2
        s.lp = 0
        s.totalXP = 30
        s.battleAlcoholConsumed = 33
        let after = Engine2.settleBattleXP(data: data, state: s, showGrowthScreen: true).state
        XCTAssertEqual(after.playerLevel, 3)
        XCTAssertEqual(after.lp, 1)
    }

    func testGrowthHardModeSlower() {
        // 困难列 33+38=71 > 63 → XP 63 普通到 L3，困难只到 L2（reverse §20.2 实证）
        let normal = settleTest(Engine2.newBattle(data: data, random: rng(0.99)), consumed: 63)
        XCTAssertEqual(normal.playerLevel, 3)
        let hard = settleTest(Engine2.newBattle(data: data, difficulty: .hard, random: rng(0.99)), consumed: 63)
        XCTAssertEqual(hard.playerLevel, 2)
    }

    func testGrowthScreenShowsOnVictoryNotOnDefeat() {
        // 胜利：爆梵 + 足量 XP → 成长画面待决 + 差分内容（CS 注释实证「勝利後は必ず成長画面」）
        let won = victoryWithPlayerDrink("DA_Drink_0020", playerAlcohol: 25, bartenderAlcohol: 0,
                                         bartenderLimit: 6, consumed: 25, playerLimitBase: 60)
        XCTAssertEqual(won.winner, .player)
        XCTAssertEqual(won.totalXP, 30) // 25 + 5（本场增量 1:1）
        XCTAssertEqual(won.playerLevel, 2)
        XCTAssertTrue(won.growthReportPending)
        XCTAssertNotNil(won.growthReport)
        XCTAssertEqual(won.growthReport?.handLimit.from, 2)
        XCTAssertEqual(won.growthReport?.handLimit.to, 3)
        XCTAssertEqual(won.growthReport?.alcoholMax.from, 15)
        XCTAssertEqual(won.growthReport?.alcoholMax.to, 16)
        // dismiss 清除
        let dismissed = Engine2.dismissGrowthReport(state: won)
        XCTAssertFalse(dismissed.growthReportPending)
        XCTAssertNil(dismissed.growthReport)
        // 败北：XP 照加但成长画面不弹（推断·中置信 —— CS 注释口径）
        var lose = battleAtSelect()
        lose.glasses = [glassWith(0, asset: "DA_Drink_0040"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        lose.playerAlcohol = 10
        lose.playerLimitBase = 5
        lose.lp = 0
        lose.bartenderAlcohol = 0
        lose.bartenderLimit = 999
        lose.bartenderGlassIds = [1]
        lose.playerGlassIds = []
        lose.waitingOn = .player
        let lost = Engine2.selectGlass(data: data, state: lose, glassId: 0, random: rng(0.99))
        XCTAssertEqual(lost.winner, .goddess)
        XCTAssertEqual(lost.totalXP, 9)
        XCTAssertFalse(lost.growthReportPending)
    }

    func testXpToNextLevelMatchesTable() {
        XCTAssertEqual(Engine2.xpToNextLevel(data: data, playerLevel: 1, totalXP: 0, hard: false), 30)
        XCTAssertEqual(Engine2.xpToNextLevel(data: data, playerLevel: 1, totalXP: 0, hard: true), 33)
        XCTAssertEqual(Engine2.xpToNextLevel(data: data, playerLevel: 1, totalXP: 20, hard: false), 10)
    }

    func testLPMaxTable() {
        // 等级表上限：L1=0 / L3=1 / L6=2 / L10=3（数据已证实）
        XCTAssertEqual(Engine2.lpMaxForLevel(data: data, level: 1), 0)
        XCTAssertEqual(Engine2.lpMaxForLevel(data: data, level: 3), 1)
        XCTAssertEqual(Engine2.lpMaxForLevel(data: data, level: 6), 2)
        XCTAssertEqual(Engine2.lpMaxForLevel(data: data, level: 10), 3)
        XCTAssertEqual(Engine2.lpMaxForLevel(data: data, level: 20), 3)
    }

    func testLPRevivesOnBust() {
        // 爆杯免败：残机 >0 时扣 1 免除败北继续战斗（推断·中置信）
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0040"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 10
        s.playerLimitBase = 5
        s.lp = 1
        s.bartenderAlcohol = 0
        s.bartenderLimit = 999
        s.bartenderGlassIds = [1]
        s.playerGlassIds = []
        s.waitingOn = .player
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertNil(after.winner)
        XCTAssertEqual(after.lp, 0)
        XCTAssertNotEqual(after.phase, .gameOver)
        XCTAssertLessThan(after.playerAlcohol, 5)
    }

    func testLPDecreaseClampedAndResetToMax() {
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        s.playerLevel = 10
        s.lp = 3
        XCTAssertEqual(Engine2.decreaseLP(state: s).lp, 2)
        var zero = s
        zero.lp = 0
        XCTAssertEqual(Engine2.decreaseLP(state: zero).lp, 0)
        var low = s
        low.lp = 1
        XCTAssertEqual(Engine2.resetLP(data: data, state: low).lp, 3)
    }

    func testTrickUseCountsPerCardAndSelfDestruct() {
        // per-trick 计数（reverse §23 trick[+0xac] 实证，跨卡独立）
        var s = battleAtTrick()
        s = withHand(s, ["DA_SkillItemV2_0003", "DA_SkillItemV2_0001"])
        s.playerAlcohol = 40
        let p1 = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: nil, random: rng(0.5))
        XCTAssertEqual(p1.trickUseCounts["DA_SkillItemV2_0003"], 1)
        let p2 = Engine2.playTrick(data: data, state: p1, handIndex: 0, targetGlassId: nil, random: rng(0.5))
        XCTAssertEqual(p2.trickUseCounts["DA_SkillItemV2_0001"] ?? 0, 1)
        XCTAssertEqual(p2.trickUseCounts["DA_SkillItemV2_0003"], 1) // 互不影响

        // END_050 解锁链：冷静第 3 次 → 上限压 0 + pending + gameOver
        var cur = battleAtTrick()
        cur = withHand(cur, ["DA_SkillItemV2_0003", "DA_SkillItemV2_0003", "DA_SkillItemV2_0003"])
        cur.playerAlcohol = 40
        var n = Engine2.playTrick(data: data, state: cur, handIndex: 0, targetGlassId: nil, random: rng(0.5))
        n.hand.append(E2HandCard(asset: "DA_SkillItemV2_0003", remainingTurns: nil, faceDown: false))
        n = Engine2.playTrick(data: data, state: n, handIndex: n.hand.count - 1, targetGlassId: nil, random: rng(0.5))
        n.hand.append(E2HandCard(asset: "DA_SkillItemV2_0003", remainingTurns: nil, faceDown: false))
        n = Engine2.playTrick(data: data, state: n, handIndex: n.hand.count - 1, targetGlassId: nil, random: rng(0.5))
        XCTAssertEqual(n.trickUseCounts["DA_SkillItemV2_0003"], 3)
        XCTAssertTrue(n.selfDestructPending)
        XCTAssertEqual(n.playerLimitBase, 0)
        XCTAssertEqual(n.phase, .gameOver)
        XCTAssertTrue(n.unlockedEndings.contains("T_ENDING_050"))
    }

    func testTrickUseCountsResetPerBattle() {
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        s.trickUseCounts = ["DA_SkillItemV2_0003": 2]
        s.phase = .continueOrLeave
        let next = Engine2.chooseContinue(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(next.trickUseCounts["DA_SkillItemV2_0003"] ?? 0, 0)
    }

    func testSoulCapacityBlocksContract() {
        // L1 容量 3：持有 3 魂后不可再契约；L5（容量 4）可契约（推断·中置信）
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        let keys = data.souls.map { $0.asset }
        guard keys.count >= 4 else { return }
        let first3 = Array(keys.prefix(3))
        s.phase = .soulBar
        s.coins = 999
        s.ownedSouls = first3
        s.soulOffers = [keys[3]]
        let after = Engine2.contractSoul(data: data, state: s, soulAsset: keys[3])
        XCTAssertEqual(after.ownedSouls.count, 3) // 容量满拒绝
        var leveled = s
        leveled.playerLevel = 5
        let after2 = Engine2.contractSoul(data: data, state: leveled, soulAsset: keys[3])
        XCTAssertEqual(after2.ownedSouls.count, 4)
    }

    func testInitialTrickCountByLevel() {
        // L1 trickCount=0 → 开局固定 2 张；L6=1 → 3 张；L15=2 → 4 张（推断·低置信消费点）
        let h1 = Engine2.newBattle(data: data, random: rng(0.99)).hand
        XCTAssertEqual(h1.count, 2)
        let h6 = Engine2.buildInitialHand(data: data, level: 6, asm: .standard, random: rng(0.5))
        XCTAssertEqual(h6.count, 3)
        let h15 = Engine2.buildInitialHand(data: data, level: 15, asm: .standard, random: rng(0.5))
        XCTAssertEqual(h15.count, 4)
    }

    func testHandLimitTableExtended() {
        // L11-15=5 / L16-19=6 / L20=7（DT 数据已证实）
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 1), 2)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 11), 5)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 16), 6)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 20), 7)
    }
}
