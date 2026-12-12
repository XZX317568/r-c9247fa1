//
//  E2OneNightTests.swift
//  GameCore2 — 一夜情线（EVE_090/100 纵贯线）测试，与 TS onenight.test.ts 逐条对应。
//
//  证据链（全部 CS SourceText 一手实证，docs/剧情事件侦察.md §7 详录）：
//   - CS_EVENT_080_00：LEVEL3+ 超醉胜利 → @SetFamInRoom true（梵闭门）
//   - CS_Search_FamRoomDoor：闭门期间房门可交互 → 三择「出来た / まだ / 部屋に入る」
//   - CS_EVENT_090_00：入房当夜 → 翌晨在房间醒来 → 书き置き自动播（SYS_MEMO_130）
//     → 初夜解放色欲之魂（@MarkTipAcquired LustSoul + SYS_MEMO_150）
//   - CS_Search_FamRoomExit：内扉「バーに戻る」→ IF FamRoomMorningTalk → CS_EVENT_090_01 晨谈
//   - CS_EVENT_100_00：第 3 次入房 → END_010 LUSSURIA（@AchieveEnding 2 → T_ENDING_010）
//

import XCTest

final class E2OneNightTests: XCTestCase {

    private var data: E2GameData!

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
    }

    private func rng(_ v: Double) -> E2Random { { v } }

    /// 构造「LEVEL3+ 超醉胜利后、梵闭门」的探索状态（跳过完整战斗，直写结算后果）
    private func searchingWithFamInRoom(oneNightCount: Int = 0, lustSoulLiberated: Bool = false) -> E2EngineState {
        var base = Engine2.newBattle(data: data, random: rng(0.99))
        base.levelIndex = 2
        var exploring = E2SearchEngine.enterSearch(data: data, state: base, outcome: .win, random: rng(0.5))
        exploring.famInRoom = true // CS_EVENT_080_00 @SetFamInRoom true 实证
        exploring.searchMeta.oneNightCount = oneNightCount
        exploring.searchMeta.lustSoulLiberated = lustSoulLiberated
        return exploring
    }

    // MARK: - 梵闭门与房门交互（CS_EVENT_080_00 / CS_Search_FamRoomDoor 实证）

    func testDoorAndStoolVisibilityByFamInRoom() {
        let closed = searchingWithFamInRoom()
        let stool = E2SearchEngine.point("Stool")!
        let door = E2SearchEngine.point("FamRoomDoor")!
        XCTAssertFalse(E2SearchEngine.pointVisible(stool, state: closed)) // 「スツールで話せない」实证
        XCTAssertTrue(E2SearchEngine.pointVisible(door, state: closed))   // 「こもっている間だけ」实证

        var open = closed
        open.famInRoom = false
        XCTAssertTrue(E2SearchEngine.pointVisible(stool, state: open))
        XCTAssertFalse(E2SearchEngine.pointVisible(door, state: open))
    }

    func testInspectDoorReturnsThreeWayChoice() {
        let s = searchingWithFamInRoom()
        let r = E2SearchEngine.inspectPoint(s, pointId: "FamRoomDoor", random: rng(0.5))
        guard case .famRoomDoorChoice = r.presentation else {
            return XCTFail("应为 famRoomDoorChoice 载荷，实得 \(r.presentation)")
        }
        XCTAssertEqual(r.state.search?.actionsLeft, s.search?.actionsLeft) // 门不耗次数（cost 0）
    }

    func testComeOutReleasesFamWithoutBattle() {
        let next = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .comeOut)
        XCTAssertFalse(next.famInRoom)
        XCTAssertEqual(next.phase, .exploring) // PAF-654：不开战
        XCTAssertNotNil(next.search)
    }

    func testNotYetKeepsExploring() {
        let next = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .notYet)
        XCTAssertTrue(next.famInRoom)
        XCTAssertEqual(next.phase, .exploring)
    }

    func testDoorChoiceRejectedWhenNotFamInRoom() {
        var s = searchingWithFamInRoom()
        s.famInRoom = false
        for choice in [E2FamRoomDoorChoice.comeOut, .notYet, .enterRoom] {
            XCTAssertEqual(E2SearchEngine.famRoomDoorChoice(s, choice: choice), s)
        }
    }

    // MARK: - 入房当夜与翌晨（CS_EVENT_090_00 实证）

    func testFirstEnterRoomSetsMorningAndLiberatesLust() {
        let next = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .enterRoom)
        XCTAssertEqual(next.searchMeta.oneNightCount, 1) // @RecordOneNight 实证
        XCTAssertEqual(next.search?.scene, .famRoom)     // 翌朝部屋の中で目覚め 实证
        XCTAssertEqual(next.search?.morningAfterOneNight, true)
        XCTAssertTrue(next.searchMeta.lustSoulLiberated) // @MarkTipAcquired LustSoul 实证（首次）
        XCTAssertTrue(next.oneNightJustNow)
        XCTAssertTrue(next.lustSoulJustLiberated)
        XCTAssertEqual(next.phase, .exploring) // 1・2 次不是结局
        XCTAssertTrue(next.famInRoom)          // 晨谈后梵才出房（CS_EVENT_090_01）
    }

    func testSecondNightDoesNotReliberate() {
        let next = E2SearchEngine.famRoomDoorChoice(
            searchingWithFamInRoom(oneNightCount: 1, lustSoulLiberated: true), choice: .enterRoom)
        XCTAssertEqual(next.searchMeta.oneNightCount, 2)
        XCTAssertFalse(next.lustSoulJustLiberated) // IF !TipAcquired(LustSoul) 实证
        XCTAssertEqual(next.phase, .exploring)
    }

    func testFamRoomMemoAutoShowsOnce() {
        let s = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .enterRoom)
        let r1 = E2SearchEngine.checkFamRoomMemo(s)
        guard case .famRoomMemo = r1.presentation else {
            return XCTFail("应为 famRoomMemo 载荷，实得 \(r1.presentation)")
        }
        XCTAssertEqual(r1.state.search?.famRoomMemoShown, true)
        let r2 = E2SearchEngine.checkFamRoomMemo(r1.state)
        XCTAssertEqual(r2.presentation, .none) // 「1 回だけ」实证
    }

    func testMorningNavigationLocked() {
        let s = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .enterRoom)
        // 翌晨态下自由导航离开被拒
        let blocked = E2SearchEngine.moveToScene(s, scene: .bar)
        XCTAssertEqual(blocked.search?.scene, .famRoom)
        // 非翌晨态自由导航进入被拒
        let normal = searchingWithFamInRoom()
        let blockedIn = E2SearchEngine.moveToScene(normal, scene: .famRoom)
        XCTAssertEqual(blockedIn.search?.scene, .bar)
    }

    func testExitToBarTriggersMorningTalkChain() {
        let s = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .enterRoom)
        let next = E2SearchEngine.famRoomExitChoice(s, backToBar: true)
        XCTAssertTrue(next.morningTalkPending)   // IF FamRoomMorningTalk 实证
        XCTAssertFalse(next.famInRoom)           // @SetFamInRoom false 实证
        XCTAssertEqual(next.search?.scene, .bar)
        XCTAssertEqual(next.search?.morningAfterOneNight, false)
        let acked = E2SearchEngine.acknowledgeMorningTalk(next)
        XCTAssertFalse(acked.morningTalkPending) // @ClearFamRoomMorningTalk 实证
    }

    func testExitStayKeepsRoom() {
        let s = E2SearchEngine.famRoomDoorChoice(searchingWithFamInRoom(), choice: .enterRoom)
        let next = E2SearchEngine.famRoomExitChoice(s, backToBar: false)
        XCTAssertEqual(next.search?.scene, .famRoom)
        XCTAssertFalse(next.morningTalkPending)
    }

    // MARK: - END_010 LUSSURIA（CS_EVENT_100_00 实证）

    func testThirdNightReachesLussuria() {
        let next = E2SearchEngine.famRoomDoorChoice(
            searchingWithFamInRoom(oneNightCount: 2, lustSoulLiberated: true), choice: .enterRoom)
        XCTAssertEqual(next.phase, .gameOver)
        XCTAssertEqual(next.winner, .goddess)
        XCTAssertNil(next.search)
        XCTAssertTrue(next.lussuriaJustReached)
        XCTAssertTrue(next.unlockedEndings.contains("T_ENDING_010")) // @AchieveEnding 2 实证
        XCTAssertEqual(next.searchMeta.oneNightCount, 3)
    }

    // MARK: - 色欲之魂出现门（CS_EVENT_090_00 实证 —— 解放 ID 数据缺失按注释实现）

    func testLustSoulGatedByLiberation() {
        let lust = "DA_Soul_Unique_Lust01"
        var before = Engine2.newBattle(data: data, random: rng(0.99))
        before.levelIndex = 2
        XCTAssertFalse(Engine2.soulAvailable(data: data, soulAsset: lust, state: before))
        before.searchMeta.lustSoulLiberated = true
        XCTAssertTrue(Engine2.soulAvailable(data: data, soulAsset: lust, state: before))
    }

    // MARK: - 事件触发器（实证分流，非一次性）

    private func ctxBase(played: @escaping (String) -> Bool = { _ in true }) -> E2EventTriggerContext {
        E2EventTriggerContext(
            firstLaunch: false, levelIndex: 2, levelWinCount: 1,
            prevPhase: "exploring", nextPhase: "exploring",
            winner: nil, played: played, endingId: nil)
    }

    func testNightEventsQueued() {
        var ctx = ctxBase()
        ctx.oneNightJustNow = true
        ctx.lustSoulJustLiberated = true
        XCTAssertEqual(E2EventTriggers.eventsForTransition(ctx), ["EVE_090_NIGHT", "EVE_090_LUST"])
        ctx.lustSoulJustLiberated = false
        XCTAssertEqual(E2EventTriggers.eventsForTransition(ctx), ["EVE_090_NIGHT"])
    }

    func testMorningTalkQueuedEvenIfPlayed() {
        var ctx = ctxBase() // played=true —— 非一次性事件仍出
        ctx.morningTalkPending = true
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_090_MORNING"))
    }

    func testLussuriaSuppressesGenericDefeatMapping() {
        var ctx = ctxBase(played: { _ in false })
        ctx.endingId = "T_ENDING_010"
        ctx.lussuriaJustReached = true
        ctx.oneNightJustNow = true
        let ids = E2EventTriggers.eventsForTransition(ctx)
        XCTAssertTrue(ids.contains("EVE_100"))
        XCTAssertFalse(ids.contains("EVE_020"))
    }

    func testNormalDefeatStillMapsEve020() {
        var ctx = ctxBase(played: { _ in false })
        ctx.endingId = "T_ENDING_010"
        let ids = E2EventTriggers.eventsForTransition(ctx)
        XCTAssertTrue(ids.contains("EVE_020"))
        XCTAssertFalse(ids.contains("EVE_100"))
    }

    // MARK: - 拆分事件入库

    func testSplitEventsInPipeline() {
        let night = E2EventData.shared.event("EVE_090_NIGHT")
        let lust = E2EventData.shared.event("EVE_090_LUST")
        let morning = E2EventData.shared.event("EVE_090_MORNING")
        XCTAssertEqual(night?.lines.map { $0.key }, ["EVE_090_000", "EVE_090_010", "EVE_090_020"])
        XCTAssertEqual(lust?.lines.map { $0.key }, ["EVE_090_035"])
        XCTAssertEqual(morning?.lines.map { $0.key }, ["EVE_090_040", "EVE_090_050", "EVE_090_060"])
        XCTAssertEqual(E2EventData.shared.event("EVE_100")?.lines.count, 4)
    }

    // MARK: - memo 键在 dialogueData 管道内

    func testMemoKeysInDialogueData() {
        XCTAssertNotNil(E2DialogueData.shared.entry(E2SearchEngine.famRoomMemoKeys.titleKey)?.zh)
        XCTAssertTrue(E2DialogueData.shared.entry(E2SearchEngine.famRoomMemoKeys.textKey)?.zh.contains("早上好") ?? false)
        XCTAssertTrue(E2DialogueData.shared.entry(E2SearchEngine.lustSoulMemoKeys.titleKey)?.zh.contains("色欲之魂") ?? false)
    }

    // MARK: - 存档向后兼容（新增字段缺失解码默认值）

    func testSaveMigrationNewFieldsDefault() throws {
        // 旧档（无一夜情字段）的 searchMeta JSON 解码应为默认值
        let json = """
        {"paintingsSeen":[],"rabbitTotalFound":0,"overkillDefeats":0,"lifePoints":3,"searchSessions":0,"overkillWins":0}
        """.data(using: .utf8)!
        let meta = try JSONDecoder().decode(E2SearchMeta.self, from: json)
        XCTAssertEqual(meta.oneNightCount, 0)
        XCTAssertFalse(meta.lustSoulLiberated)

        let searchJson = """
        {"scene":"famRoom","outcome":"Win","actionsLeft":4,"soulSpots":[]}
        """.data(using: .utf8)!
        let search = try JSONDecoder().decode(E2SearchState.self, from: searchJson)
        XCTAssertFalse(search.morningAfterOneNight)
        XCTAssertFalse(search.famRoomMemoShown)
    }
}
