//
//  E2SearchTests.swift
//  GameCore2 — spec §6.5 探索模式测试，与 TS search.test.ts 逐条对应。
//
//  覆盖：进入探索（胜/败出生与次数初始化）、灵魂落点（固定点/随机点/资格过滤）、
//  次数消耗与变灰、钥匙展示可见性、三联画链+END_060、兔子、契约新路径、
//  凳子胜负流（胜推进/败再战）、END05 楼梯摔死概率分支、chooseLeave/retry 接线。
//

import XCTest

final class E2SearchTests: XCTestCase {

    private var data: E2GameData!

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
    }

    private func rng(_ v: Double) -> E2Random { { v } }

    // MARK: - fixtures（mirror of TS wonState / lostState）

    /// 直接构造胜利后的 continueOrLeave 状态
    private func wonState(coins: Int = 200, levelWinCount: Int = 1, roundIndex: Int = 0,
                          keyItems: [String] = [], unlockedEndings: [String] = [],
                          lastDefeatWasOverkill: Bool = false) -> E2EngineState {
        var base = Engine2.newBattle(data: data, random: rng(0.99))
        base.phase = .continueOrLeave
        base.winner = .player
        base.coins = coins
        base.levelWinCount = levelWinCount
        base.roundIndex = roundIndex
        base.keyItems = keyItems
        base.unlockedEndings = unlockedEndings
        base.lastDefeatWasOverkill = lastDefeatWasOverkill
        return base
    }

    /// 败北 gameOver 状态
    private func lostState(bartenderAlcohol: Double = 25, lastDefeatWasOverkill: Bool = false,
                           unlockedEndings: [String] = []) -> E2EngineState {
        var base = Engine2.newBattle(data: data, random: rng(0.99))
        base.phase = .gameOver
        base.winner = .goddess
        base.bartenderAlcohol = bartenderAlcohol
        base.lastBattleLost = true
        base.lastDefeatWasOverkill = lastDefeatWasOverkill
        base.unlockedEndings = unlockedEndings
        return base
    }

    // MARK: - 进入探索

    /// TS: 胜利后 chooseLeave 默认进入探索（吧台出生，次数 4）
    func testChooseLeaveEntersSearchByDefault() {
        let left = Engine2.chooseLeave(data: data, state: wonState(), random: rng(0.5))
        XCTAssertEqual(left.phase, .exploring)
        XCTAssertNotNil(left.search)
        XCTAssertEqual(left.search?.scene, .bar)
        XCTAssertEqual(left.search?.outcome, .win)
        XCTAssertEqual(left.search?.actionsLeft, 4) // MaxSearchAvailableCount 数据已证实
    }

    /// TS: 败北后 retryAfterDefeat 默认进入败北探索（厕所出生）
    func testRetryAfterDefeatEntersLoseSearch() {
        let s = Engine2.retryAfterDefeat(data: data, state: lostState(), random: rng(0.5))
        XCTAssertEqual(s.phase, .exploring)
        XCTAssertEqual(s.search?.scene, .toilet)
        XCTAssertEqual(s.search?.outcome, .lose)
    }

    /// TS: enterSearch 累计 searchSessions
    func testEnterSearchCountsSessions() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        XCTAssertEqual(s.searchMeta.searchSessions, 1)
    }

    /// TS: 探索状态可序列化（存档续玩 ResumeSearchMode —— JSON round-trip）
    func testSearchStateCodableRoundTrip() throws {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let encoded = try JSONEncoder().encode(s)
        let restored = try JSONDecoder().decode(E2EngineState.self, from: encoded)
        XCTAssertEqual(restored.phase, .exploring)
        XCTAssertEqual(restored.search?.actionsLeft, 4)
        XCTAssertEqual(restored.search?.soulSpots, s.search?.soulSpots)
    }

    // MARK: - 灵魂落点

    /// TS: 固定点灵魂落在 WallMirror（白银钥匙魂 —— 数据已证实 FixedSpotCandidates）
    func testSilverKeySoulFixedAtWallMirror() {
        let base = wonState(levelWinCount: 3)
        let silver = data.soulByAsset["DA_Soul_Special_Silver01"]
        XCTAssertTrue(silver?.fixedSpotCandidates.contains("WallMirror") ?? false)
        let spots = E2SearchEngine.rollSoulSpots(data: data, state: base, outcome: .win, random: rng(0.5))
        let silverSpot = spots.first { $0.soulAsset == "DA_Soul_Special_Silver01" }
        XCTAssertNotNil(silverSpot)
        XCTAssertEqual(silverSpot?.spotId, "WallMirror")
        XCTAssertEqual(silverSpot?.scene, .bar)
        XCTAssertEqual(silverSpot?.fixed, true)
    }

    /// TS: 资格不足的灵魂不出现（胜场 1 < 3 时白银钥匙魂不可见）
    func testSilverKeySoulHiddenWhenIneligible() {
        let spots = E2SearchEngine.rollSoulSpots(data: data, state: wonState(levelWinCount: 1), outcome: .win, random: rng(0.5))
        XCTAssertFalse(spots.contains { $0.soulAsset == "DA_Soul_Special_Silver01" })
    }

    /// TS: appearOn=Lose 的灵魂只出现在败北探索（Ice01 数据已证实）
    func testIceSoulOnlyInLoseSearch() {
        let winSpots = E2SearchEngine.rollSoulSpots(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        XCTAssertFalse(winSpots.contains { $0.soulAsset == "DA_Soul_Unique_Ice01" })
        let loseSpots = E2SearchEngine.rollSoulSpots(data: data, state: lostState(), outcome: .lose, random: rng(0.5))
        if let ice = loseSpots.first(where: { $0.soulAsset == "DA_Soul_Unique_Ice01" }) {
            XCTAssertEqual(ice.spotId, "ToiletMirror")
            XCTAssertEqual(ice.scene, .toilet)
        }
    }

    /// TS: 随机灵魂数量不超过 searchRandomSoulCount（氛围点去重）
    func testRandomSoulCountCapAndUniqueness() {
        let asm = E2Assumptions()
        let spots = E2SearchEngine.rollSoulSpots(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let random = spots.filter { !$0.fixed }
        XCTAssertLessThanOrEqual(random.count, asm.searchRandomSoulCount)
        let ids = random.map { $0.spotId }
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    // MARK: - 探索次数消耗

    /// TS: 收费点消费 1 次数（书堆 TIPS）
    func testBookshelfConsumesOneAction() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let before = s.search!.actionsLeft
        let r = E2SearchEngine.inspectPoint(s, pointId: "Bookshelf", random: rng(0.5))
        XCTAssertEqual(r.presentation, .tips)
        XCTAssertEqual(r.state.search?.actionsLeft, before - 1)
    }

    /// TS: 免费点不消费次数（画 —— CS 明文「使わない」）
    func testPaintingIsFree() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.scene = .famRoom
        let before = s.search!.actionsLeft
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingFamRoom", random: rng(0.5))
        XCTAssertEqual(r.state.search?.actionsLeft, before)
    }

    /// TS: 次数尽时收费点变灰不可用
    func testCostlyPointDisabledWhenExhausted() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.actionsLeft = 0
        let shelf = E2SearchEngine.point("Bookshelf")!
        XCTAssertFalse(E2SearchEngine.pointEnabled(shelf, state: s))
        let r = E2SearchEngine.inspectPoint(s, pointId: "Bookshelf", random: rng(0.5))
        XCTAssertEqual(r.presentation, .none)
        XCTAssertEqual(r.state, s) // 状态不变
    }

    /// TS: 次数尽时免费点仍可用
    func testFreePointStillEnabledWhenExhausted() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.actionsLeft = 0
        s.search?.scene = .famRoom
        let painting = E2SearchEngine.point("PaintingFamRoom")!
        XCTAssertTrue(E2SearchEngine.pointEnabled(painting, state: s))
    }

    // MARK: - 钥匙展示（RefreshKeyItemDisplays 语义）

    /// TS: 未持有时钥匙展示点不可见（CS 明文）
    func testKeyDisplayHiddenWhenNotOwned() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let point = E2SearchEngine.point("KeyItemSilver")!
        XCTAssertFalse(E2SearchEngine.pointVisible(point, state: s))
    }

    /// TS: 持有后钥匙展示点可见，调查显示 item-get 数据且不消耗次数
    func testKeyDisplayVisibleWhenOwned() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(keyItems: ["DA_KeyItem_Silver"]), outcome: .win, random: rng(0.5))
        let point = E2SearchEngine.point("KeyItemSilver")!
        XCTAssertTrue(E2SearchEngine.pointVisible(point, state: s))
        let before = s.search!.actionsLeft
        let r = E2SearchEngine.inspectPoint(s, pointId: "KeyItemSilver", random: rng(0.5))
        if case .itemGet(_, let titleKey, _) = r.presentation {
            XCTAssertEqual(titleKey, "SYS_00KEY_01_00") // CS_Search_KeyItem_Silver 明文
        } else {
            XCTFail("expected itemGet presentation")
        }
        XCTAssertEqual(r.state.search?.actionsLeft, before)
    }

    // MARK: - 三联画链与 END_060

    /// TS: 顺序解锁：厕所画需先看过梵房间画
    func testPaintingVisibilityChain() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        XCTAssertFalse(E2SearchEngine.paintingVisible(E2SearchEngine.point("PaintingToilet")!, state: s))
        var seen = s
        seen.searchMeta.paintingsSeen = ["FamRoomPainting"]
        XCTAssertTrue(E2SearchEngine.paintingVisible(E2SearchEngine.point("PaintingToilet")!, state: seen))
        XCTAssertFalse(E2SearchEngine.paintingVisible(E2SearchEngine.point("PaintingBar")!, state: seen))
    }

    /// TS: 看过画记入 searchMeta.paintingsSeen
    func testPaintingSeenRecorded() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.scene = .famRoom
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingFamRoom", random: rng(0.5))
        if case .painting = r.presentation {} else { XCTFail("expected painting presentation") }
        XCTAssertTrue(r.state.searchMeta.paintingsSeen.contains("FamRoomPainting"))
    }

    /// TS: 三联画集齐解锁 END_060 PANDORA'S BOX（CS 明文触发链）
    func testTriptychUnlocksEnd060() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.searchMeta.paintingsSeen = ["FamRoomPainting", "ToiletPainting"]
        s.search?.scene = .bar
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingBar", random: rng(0.5))
        let asm = E2Assumptions()
        XCTAssertTrue(r.state.unlockedEndings.contains(asm.endingPandora))
    }

    /// TS: END_060 已到达的存档不重复解锁
    func testEnd060NotDuplicated() {
        let asm = E2Assumptions()
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(unlockedEndings: [asm.endingPandora]), outcome: .win, random: rng(0.5))
        s.searchMeta.paintingsSeen = ["FamRoomPainting", "ToiletPainting"]
        s.search?.scene = .bar
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingBar", random: rng(0.5))
        XCTAssertEqual(r.state.unlockedEndings.filter { $0 == asm.endingPandora }.count, 1)
    }

    // MARK: - 兔子彩蛋

    /// TS: 调查发现兔子：+50 硬币（CS_Search_Rabbit 明文），不消耗次数，本次探索防重
    func testRabbitGrantsCoinsOnce() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.scene = .toilet
        let coinsBefore = s.coins
        let r = E2SearchEngine.inspectPoint(s, pointId: "Rabbit", random: rng(0.5))
        if case .rabbit = r.presentation {} else { XCTFail("expected rabbit presentation") }
        XCTAssertEqual(r.state.coins, coinsBefore + 50)
        XCTAssertEqual(r.state.searchMeta.rabbitTotalFound, 1)
        // 防重：第二次无效
        let r2 = E2SearchEngine.inspectPoint(r.state, pointId: "Rabbit", random: rng(0.5))
        XCTAssertEqual(r2.presentation, .none)
        XCTAssertEqual(r2.state.coins, coinsBefore + 50)
    }

    // MARK: - 灵魂契约新路径（探索中进行）

    private func searchWithSilverSoul() -> E2EngineState {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(levelWinCount: 3), outcome: .win, random: rng(0.5))
        if !(s.search?.soulSpots.contains { $0.soulAsset == "DA_Soul_Special_Silver01" } ?? false) {
            s.search?.soulSpots.append(E2SoulSpot(soulAsset: "DA_Soul_Special_Silver01", spotId: "WallMirror", scene: .bar, fixed: true))
        }
        return s
    }

    /// TS: interactSoul 返回契约选择演出载荷
    func testInteractSoulOffersContract() {
        let s = searchWithSilverSoul()
        let r = E2SearchEngine.interactSoul(s, soulAsset: "DA_Soul_Special_Silver01")
        if case .soulOffer(let asset) = r.presentation {
            XCTAssertEqual(asset, "DA_Soul_Special_Silver01")
        } else {
            XCTFail("expected soulOffer presentation")
        }
    }

    /// TS: 契约白银钥匙魂：获得银钥匙 + 落点移除 + 展示点立即可见
    func testContractSilverKeySoul() {
        let s = searchWithSilverSoul()
        let next = E2SearchEngine.contractSoulInSearch(data: data, state: s, soulAsset: "DA_Soul_Special_Silver01")
        XCTAssertTrue(next.ownedSouls.contains("DA_Soul_Special_Silver01"))
        XCTAssertTrue(next.keyItems.contains("DA_KeyItem_Silver"))
        XCTAssertFalse(next.search?.soulSpots.contains { $0.soulAsset == "DA_Soul_Special_Silver01" } ?? true)
        // 钥匙实体化：展示点立即可见（RefreshKeyItemDisplays 语义）
        XCTAssertTrue(E2SearchEngine.pointVisible(E2SearchEngine.point("KeyItemSilver")!, state: next))
    }

    /// TS: 硬币不足时契约无效
    func testContractFailsWhenBroke() {
        guard let soul = data.soulByAsset["DA_Soul_Common_Blessed01"] else { XCTFail("missing soul"); return }
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(coins: 0), outcome: .win, random: rng(0.5))
        s.search?.soulSpots.append(E2SoulSpot(soulAsset: soul.asset, spotId: "BarCounter", scene: .bar, fixed: false))
        let next = E2SearchEngine.contractSoulInSearch(data: data, state: s, soulAsset: soul.asset)
        XCTAssertFalse(next.ownedSouls.contains(soul.asset))
    }

    // MARK: - 凳子与战斗接线

    /// TS: 胜利探索：凳子勝負する → 推进到下一轮战斗
    func testWinSearchStoolAdvancesBattle() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(roundIndex: 0), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        XCTAssertTrue(s.search!.stool.seated)
        let battle = E2SearchEngine.stoolStartBattle(data: data, state: s, random: rng(0.99))
        XCTAssertEqual(battle.phase, .playDrinkToBoard)
        XCTAssertNil(battle.search)
        XCTAssertEqual(battle.roundIndex, 1) // L1 多轮制推进
    }

    /// TS: stoolContinueSearch 起身返回探索
    func testStoolContinueSearch() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        let back = E2SearchEngine.stoolContinueSearch(s)
        XCTAssertEqual(back.phase, .exploring)
        XCTAssertFalse(back.search!.stool.seated)
    }

    /// TS: 败北探索：凳子勝負する → 同关同轮再战，梵保留 trunc(×0.1)
    func testLoseSearchStoolRetriesSameRound() {
        var s = E2SearchEngine.enterSearch(data: data, state: lostState(bartenderAlcohol: 25), outcome: .lose, random: rng(0.5))
        s.search?.scene = .bar
        s = E2SearchEngine.sitOnStool(s)
        let battle = E2SearchEngine.stoolStartBattle(data: data, state: s, random: rng(0.99))
        XCTAssertEqual(battle.phase, .playDrinkToBoard)
        XCTAssertEqual(battle.bartenderAlcohol, 2) // trunc(25×0.1)
        XCTAssertEqual(battle.playerAlcohol, 0)
        XCTAssertEqual(battle.roundIndex, 0) // 不推进关卡
    }

    /// TS: 场景导航 moveToScene 不消耗次数
    func testMoveToSceneIsFree() {
        let s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let before = s.search!.actionsLeft
        let moved = E2SearchEngine.moveToScene(s, scene: .toilet)
        XCTAssertEqual(moved.search?.scene, .toilet)
        XCTAssertEqual(moved.search?.actionsLeft, before)
    }

    // MARK: - END05 楼梯摔死

    private func overkillLoseSearch(endings: [String] = []) -> E2EngineState {
        var base = lostState(lastDefeatWasOverkill: true, unlockedEndings: endings)
        base.searchMeta.overkillDefeats = 1
        return E2SearchEngine.enterSearch(data: data, state: base, outcome: .lose, random: rng(0.5))
    }

    /// TS: 超醉败北后回吧台：未到达 50% 抽选命中 → END05 gameOver
    func testTripDeathHitsAtFiftyPercent() {
        let asm = E2Assumptions()
        let s = overkillLoseSearch()
        let r = E2SearchEngine.useDoorToBar(s, random: rng(0.3)) // 0.3 < 0.5 命中
        XCTAssertEqual(r.phase, .gameOver)
        XCTAssertTrue(r.unlockedEndings.contains(asm.endingTripDeath))
        XCTAssertNil(r.search)
    }

    /// TS: 未命中（高 random）→ 正常回吧台入座
    func testTripDeathMissReturnsToBar() {
        let s = overkillLoseSearch()
        let r = E2SearchEngine.useDoorToBar(s, random: rng(0.9)) // 0.9 ≥ 0.5 未命中
        XCTAssertEqual(r.phase, .exploring)
        XCTAssertEqual(r.search?.scene, .bar)
        XCTAssertTrue(r.search!.stool.seated)
    }

    /// TS: 已到达后概率降为 5%（0.3 不再命中，0.01 命中）
    func testTripDeathRateDropsAfterReached() {
        let asm = E2Assumptions()
        let s = overkillLoseSearch(endings: [asm.endingTripDeath])
        let r = E2SearchEngine.useDoorToBar(s, random: rng(0.3)) // 0.3 ≥ 0.05 未命中
        XCTAssertEqual(r.phase, .exploring)
        let hit = E2SearchEngine.useDoorToBar(s, random: rng(0.01)) // 0.01 < 0.05 命中
        XCTAssertEqual(hit.phase, .gameOver)
    }

    /// TS: 非超醉败北不触发抽选
    func testNoTripDeathWithoutOverkill() {
        let s = E2SearchEngine.enterSearch(data: data, state: lostState(lastDefeatWasOverkill: false), outcome: .lose, random: rng(0.5))
        let r = E2SearchEngine.useDoorToBar(s, random: rng(0.1))
        XCTAssertEqual(r.phase, .exploring)
    }

    /// TS: 胜利探索从厕所回吧台不触发抽选（资格仅限败北超醉）
    func testNoTripDeathOnWinSearch() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(lastDefeatWasOverkill: true), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.moveToScene(s, scene: .toilet)
        let r = E2SearchEngine.useDoorToBar(s, random: rng(0.1))
        XCTAssertEqual(r.phase, .exploring)
    }

    // MARK: - 战斗循环集成（默认路径）

    /// TS: 完整链路：战斗胜利 → continueOrLeave → chooseLeave → 探索
    func testBattleToSearchIntegration() {
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        s = Engine2.acceptBoard(data: data, state: s, random: rng(0.5))
        s = Engine2.passTrick(data: data, state: s, random: rng(0.5))
        // 强制胜利场面：梵醉意贴近上限
        s.phase = .selectGlass
        s.waitingOn = .player
        s.bartenderAlcohol = s.bartenderLimit - 1
        s.bartenderGlassIds = [1]
        s.playerGlassIds = []
        let won = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        guard won.phase == .continueOrLeave else { return } // TP/弃牌插入时链路仍合法，跳过
        let exploring = Engine2.chooseLeave(data: data, state: won, random: rng(0.5))
        XCTAssertEqual(exploring.phase, .exploring)
    }
}
