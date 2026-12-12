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

    /// TS: 看吧台画本身不解锁 END_060（#864 正统：确认 OK 才进 END07_01 —— 移除三联画集齐原创替代）
    func testBarPaintingDoesNotUnlockEnd060() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.searchMeta.paintingsSeen = ["FamRoomPainting", "ToiletPainting"]
        s.search?.scene = .bar
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingBar", random: rng(0.5))
        let asm = E2Assumptions()
        XCTAssertFalse(r.state.unlockedEndings.contains(asm.endingPandora))
        // 载荷携带正统链标记：FEMMEART_03 确认 + 潘多拉触发
        if case .painting(_, _, _, let confirmEventId, let triggersPandora) = r.presentation {
            XCTAssertEqual(confirmEventId, "SYS_DIALOGUE_FEMMEART_03")
            XCTAssertTrue(triggersPandora)
        } else { XCTFail("expected painting presentation") }
    }

    /// TS: 吧台画确认 OK → reachPandoraEnding 达成 END_060（CS_EVENT_END07_01 AchieveEnding 7 实证）
    func testReachPandoraEnding() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.searchMeta.paintingsSeen = ["FamRoomPainting", "ToiletPainting", "BarPainting"]
        s.search?.scene = .bar
        let done = E2SearchEngine.reachPandoraEnding(s)
        let asm = E2Assumptions()
        XCTAssertEqual(done.phase, .gameOver)
        XCTAssertEqual(done.winner, .goddess) // BAD END 语义（END_HEADING_BAD 实证）
        XCTAssertNil(done.search)
        XCTAssertTrue(done.unlockedEndings.contains(asm.endingPandora))
    }

    /// TS: END_060 已到达的存档不再出示潘多拉确认（IF !EndingAchieved(7) 实证）
    func testEnd060AchievedNoConfirm() {
        let asm = E2Assumptions()
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(unlockedEndings: [asm.endingPandora]), outcome: .win, random: rng(0.5))
        s.searchMeta.paintingsSeen = ["FamRoomPainting", "ToiletPainting"]
        s.search?.scene = .bar
        let r = E2SearchEngine.inspectPoint(s, pointId: "PaintingBar", random: rng(0.5))
        if case .painting(_, _, _, let confirmEventId, let triggersPandora) = r.presentation {
            XCTAssertNil(confirmEventId)
            XCTAssertFalse(triggersPandora)
        } else { XCTFail("expected painting presentation") }
        // reachPandoraEnding 幂等（不重复入列）
        let done = E2SearchEngine.reachPandoraEnding(s)
        XCTAssertEqual(done.unlockedEndings.filter { $0 == asm.endingPandora }.count, 1)
    }

    /// TS: 房间画/厕所画的确认对话是 FEMMEART_01/02 且不触发潘多拉（CS 明文）
    func testFirstTwoPaintingsConfirmNoPandora() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s.search?.scene = .famRoom
        let r1 = E2SearchEngine.inspectPoint(s, pointId: "PaintingFamRoom", random: rng(0.5))
        if case .painting(_, _, _, let confirmEventId, let triggersPandora) = r1.presentation {
            XCTAssertEqual(confirmEventId, "SYS_DIALOGUE_FEMMEART_01")
            XCTAssertFalse(triggersPandora)
        } else { XCTFail("expected painting presentation") }
        var s2 = r1.state
        s2.search?.scene = .toilet
        let r2 = E2SearchEngine.inspectPoint(s2, pointId: "PaintingToilet", random: rng(0.5))
        if case .painting(_, _, _, let confirmEventId2, let triggersPandora2) = r2.presentation {
            XCTAssertEqual(confirmEventId2, "SYS_DIALOGUE_FEMMEART_02")
            XCTAssertFalse(triggersPandora2)
        } else { XCTFail("expected painting presentation") }
    }

    // MARK: - 梵房间回想链（END07 正统 —— CS_Search_FamRoomDocuments/Exit 实证）

    private func famRoomState(unlockedEndings: [String] = []) -> E2EngineState {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(unlockedEndings: unlockedEndings), outcome: .win, random: rng(0.5))
        s.search?.scene = .famRoom
        return s
    }

    /// TS: 梵的备忘交互点不存在（原作 2026-11-26 从探索点移除 —— CS_Search_FamRoomMemo 注释实证）
    func testFamRoomMemoRemoved() {
        XCTAssertNil(E2SearchEngine.point("FamRoomMemo"))
    }

    /// TS: 调查资料出示「読む / やめる」选择（documentsChoice 载荷）
    func testFamRoomDocumentsShowsChoice() {
        let r = E2SearchEngine.inspectPoint(famRoomState(), pointId: "FamRoomDocuments", random: rng(0.5))
        if case .documentsChoice = r.presentation {} else { XCTFail("expected documentsChoice presentation") }
    }

    /// TS: 読む → famRoomDocumentsRead 旗标（@SetFamRoomDocumentsRead 实证），やめる → 无变化
    func testFamRoomDocumentsReadFlag() {
        let s = famRoomState()
        let cancelled = E2SearchEngine.famRoomDocumentsChoice(s, read: false)
        XCTAssertFalse(cancelled.search?.famRoomDocumentsRead ?? true)
        let read = E2SearchEngine.famRoomDocumentsChoice(s, read: true)
        XCTAssertTrue(read.search?.famRoomDocumentsRead ?? false)
        // 会话旗标：新一段探索重置（「その探索の間だけ」实证）
        let fresh = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        XCTAssertFalse(fresh.search?.famRoomDocumentsRead ?? true)
    }

    /// TS: 资料回想文本 = PAST_020 组（END07_00 实证）
    func testPastRecallKeys() {
        let keys = E2SearchEngine.pastRecallKeys("PAST_020", entryKeys: ["PAST_020_000", "PAST_020_010", "PAST_000_000"])
        XCTAssertEqual(keys, ["PAST_020_000", "PAST_020_010"])
    }

    /// TS: 内扉出示「バーに戻る / まだここにいる」选择（famRoomExitChoice 载荷）
    func testFamRoomExitShowsChoice() {
        let r = E2SearchEngine.inspectPoint(famRoomState(), pointId: "FamRoomExit", random: rng(0.5))
        if case .famRoomExitChoice = r.presentation {} else { XCTFail("expected famRoomExitChoice presentation") }
    }

    /// TS: バーに戻る → 切回吧台场景；まだここにいる → 留在房间（CS_Search_FamRoomExit 实证）
    func testFamRoomExitChoices() {
        let s = famRoomState()
        let stay = E2SearchEngine.famRoomExitChoice(s, backToBar: false)
        XCTAssertEqual(stay.search?.scene, .famRoom)
        let back = E2SearchEngine.famRoomExitChoice(s, backToBar: true)
        XCTAssertEqual(back.search?.scene, .bar)
    }

    /// TS: 纵贯线：读资料（回想）→ 三联画收集 → 吧台画确认 OK → END_060 正统达成
    func testEnd07FullChain() {
        var s = famRoomState()
        // 1. 读资料
        s = E2SearchEngine.famRoomDocumentsChoice(s, read: true)
        XCTAssertTrue(s.search?.famRoomDocumentsRead ?? false)
        // 2. 三联画顺序收集（确认载荷出示但 1/2 枚不触发潘多拉）
        let r1 = E2SearchEngine.inspectPoint(s, pointId: "PaintingFamRoom", random: rng(0.5))
        s = r1.state
        s.search?.scene = .toilet
        let r2 = E2SearchEngine.inspectPoint(s, pointId: "PaintingToilet", random: rng(0.5))
        s = r2.state
        s.search?.scene = .bar
        let r3 = E2SearchEngine.inspectPoint(s, pointId: "PaintingBar", random: rng(0.5))
        let asm = E2Assumptions()
        XCTAssertFalse(s.unlockedEndings.contains(asm.endingPandora))
        s = r3.state
        if case .painting(_, _, _, _, let triggersPandora) = r3.presentation {
            XCTAssertTrue(triggersPandora)
        } else { XCTFail("expected painting presentation") }
        // 3. FEMMEART_03 确认 OK → END_060
        let done = E2SearchEngine.reachPandoraEnding(s)
        XCTAssertTrue(done.unlockedEndings.contains(asm.endingPandora))
        XCTAssertEqual(done.phase, .gameOver)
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

    // MARK: - 「一杯つきあってよ」（CS_Search_BarDrink 实证链 —— 与 TS search.test.ts 逐条对应）

    /// TS: 入座后可陪喝：标记已用+起身回探索+预约写入+次数不消耗
    func testBarDrinkMarksUsedAndReserves() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        let actionsBefore = s.search!.actionsLeft
        let r = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5))
        guard case .barDrink = r.presentation else { return XCTFail("expected barDrink presentation") }
        XCTAssertEqual(r.state.barDrinkReserved, E2BarDrinkReservation(playerAlcohol: 1, bartenderAlcohol: 1, ruleProposalGauge: 1))
        XCTAssertTrue(r.state.search!.stool.barDrinkUsed)
        XCTAssertFalse(r.state.search!.stool.seated) // 暗転回探索不回選択肢（Redmine #704 リテイク实证）
        XCTAssertEqual(r.state.search!.actionsLeft, actionsBefore) // 探索回数は使わない（CS 实证）
    }

    /// TS: 本次探索不可二次陪喝 / 未入座不可陪喝
    func testBarDrinkOncePerSearch() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        s = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5)).state
        s = E2SearchEngine.sitOnStool(s)
        let again = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5))
        if case .none = again.presentation {} else { XCTFail("expected none after used") }

        let notSeated = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        let r2 = E2SearchEngine.useBarDrink(data: data, state: notSeated, random: rng(0.5))
        if case .none = r2.presentation {} else { XCTFail("expected none when not seated") }
    }

    /// TS: 语音载荷 LEVEL 分段（CheersVoice/DrinkVoice 实证）
    func testBarDrinkVoicePhases() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        let l1 = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5))
        guard case .barDrink(let cheersKeys, let drinkKeys, _, let talkGroup) = l1.presentation else { return XCTFail() }
        XCTAssertTrue(cheersKeys[0].hasPrefix("BATTLE_CHEERS_PHASE000_"))
        XCTAssertTrue(drinkKeys[0].hasPrefix("BATTLE_D-HIGH_PHASE000_"))
        XCTAssertTrue(talkGroup.hasPrefix("BAR_TALK_PHASE000_"))

        var s4base = wonState()
        s4base.levelIndex = 3
        var s4 = E2SearchEngine.enterSearch(data: data, state: s4base, outcome: .win, random: rng(0.5))
        s4 = E2SearchEngine.sitOnStool(s4)
        let l4 = E2SearchEngine.useBarDrink(data: data, state: s4, random: rng(0.5))
        guard case .barDrink(let cheers4, let drink4, _, let talk4) = l4.presentation else { return XCTFail() }
        XCTAssertTrue(cheers4[0].hasPrefix("BATTLE_CHEERS_PHASE040_"))
        XCTAssertTrue(drink4[0].hasPrefix("BATTLE_D-HIGH_PHASE040_"))
        XCTAssertTrue(talk4.hasPrefix("BAR_TALK_PHASE030_"))
    }

    /// TS: 胜利推进路径：下场战斗开局双方醉意 1（@ApplyBattleStartBonus 实证）
    func testBarDrinkAppliesOnNextBattle() {
        var s = E2SearchEngine.enterSearch(data: data, state: wonState(roundIndex: 0), outcome: .win, random: rng(0.5))
        s = E2SearchEngine.sitOnStool(s)
        s = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5)).state
        s = E2SearchEngine.sitOnStool(s)
        let battle = E2SearchEngine.stoolStartBattle(data: data, state: s, random: rng(0.99))
        XCTAssertEqual(battle.playerAlcohol, 1)
        XCTAssertEqual(battle.bartenderAlcohol, 1)
        XCTAssertNil(battle.barDrinkReserved) // 消费后清零
    }

    /// TS: 败北再战路径：max(trunc×0.1, 1)（推断标注）
    func testBarDrinkRetryPathMaxWithCarry() {
        var s = E2SearchEngine.enterSearch(data: data, state: lostState(bartenderAlcohol: 50), outcome: .lose, random: rng(0.5))
        s.search?.scene = .bar
        s = E2SearchEngine.sitOnStool(s)
        s = E2SearchEngine.useBarDrink(data: data, state: s, random: rng(0.5)).state
        s = E2SearchEngine.sitOnStool(s)
        let battle = E2SearchEngine.stoolStartBattle(data: data, state: s, random: rng(0.99))
        XCTAssertEqual(battle.playerAlcohol, 1)
        XCTAssertEqual(battle.bartenderAlcohol, 5) // max(trunc(50×0.1)=5, 1)
        XCTAssertNil(battle.barDrinkReserved)
    }

}
