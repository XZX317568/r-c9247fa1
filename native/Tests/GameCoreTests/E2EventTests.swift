//
//  E2EventTests.swift
//  剧情事件播放层单元测试 —— 与 src/engine2/events.test.ts（vitest）对齐。
//  数据基于打包进 test target 的 eventsData.json（原作 ChobiScript SourceText
//  线性提取的纯文本结构，不含媒体二进制）。
//

import XCTest

final class E2EventTests: XCTestCase {

    private var data: E2EventData!

    override func setUp() {
        super.setUp()
        data = E2EventData.shared
    }

    private func makeCtx(
        firstLaunch: Bool = false,
        levelIndex: Int = 0,
        levelWinCount: Int = 0,
        prevPhase: String = "selectGlass",
        nextPhase: String = "selectGlass",
        winner: String? = nil,
        playedIds: Set<String> = [],
        endingId: String? = nil
    ) -> E2EventTriggerContext {
        E2EventTriggerContext(
            firstLaunch: firstLaunch,
            levelIndex: levelIndex,
            levelWinCount: levelWinCount,
            prevPhase: prevPhase,
            nextPhase: nextPhase,
            winner: winner,
            played: { playedIds.contains($0) },
            endingId: endingId
        )
    }

    // MARK: - 数据管道结构

    func testCoreEventsPresent() {
        for id in ["EVE_000", "EVE_010", "EVE_110", "EVE_230", "EVE_END02"] {
            XCTAssertNotNil(data.event(id), "\(id) 应进管道")
        }
    }

    func testEve000StartsAtFirstLine() {
        let ev = data.event("EVE_000")
        XCTAssertEqual(ev?.lines.first?.key, "EVE_000_000")
        XCTAssertGreaterThanOrEqual(ev?.lines.count ?? 0, 10)
    }

    func testEvent010FlipbookBinding() {
        let lines = data.event("EVE_010")?.lines ?? []
        XCTAssertEqual(lines.dropFirst(0).first?.flipbook, "PF_FAM_PUKE_A_02_FRONT_Event_010_00")
        XCTAssertEqual(lines.dropFirst(1).first?.flipbook, "PF_FAM_PUKE_A_02_FRONT_Event_010_01")
        XCTAssertEqual(lines.dropFirst(2).first?.flipbook, "PF_FAM_PUKE_A_02_FRONT_Event_010_02")
    }

    func testAllLinesHaveTextAndNoUiKeys() {
        for (_, ev) in data.events {
            for line in ev.lines {
                XCTAssertFalse(line.text.isEmpty, "\(line.key) 文本不应为空")
                XCTAssertFalse(line.key.hasPrefix("SYS_"), "UI 文案不应进剧情 lines")
            }
        }
    }

    func testEpilogueSplitEvents() {
        // EPILOGUE 拆分（实证顺序：END10→StaffRoll→EPILOGUE 000 系；CHALLENGE_100→EPILOGUE 010 系）
        XCTAssertEqual(data.event("EVE_END10")?.lines.map { $0.key }, ["EVE_END10_000", "EVE_END10_010"])
        XCTAssertEqual(data.event("EVE_EPILOGUE")?.lines.map { $0.key },
                       ["EPILOGUE_000_000", "EPILOGUE_000_010", "EPILOGUE_000_020"])
        XCTAssertEqual(data.event("EVE_EPILOGUE_CHALLENGE")?.lines.map { $0.key },
                       ["EPILOGUE_010_000", "EPILOGUE_010_010"])
    }

    func testStaffrollEvent() {
        // 职员表合成事件（DA_StaffRoll_Ending 实证；只含非空文本行）
        guard let sr = data.event("EVE_STAFFROLL") else {
            XCTFail("EVE_STAFFROLL missing")
            return
        }
        XCTAssertGreaterThanOrEqual(sr.lines.count, 10)
        XCTAssertEqual(sr.lines.first?.text, "PUKEY GODDESS SHOT TRICK")
        for line in sr.lines {
            XCTAssertFalse(line.text.isEmpty)
        }
    }

    // MARK: - 触发映射（对照 TS）

    func testFirstLaunchTriggersEve000() {
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(firstLaunch: true)).contains("EVE_000"))
    }

    func testPlayedIntroNotRetriggered() {
        XCTAssertFalse(E2EventTriggers.eventsForTransition(
            makeCtx(firstLaunch: true, playedIds: ["EVE_000"])
        ).contains("EVE_000"))
    }

    func testFirstWinTriggersEve010() {
        XCTAssertTrue(E2EventTriggers.eventsForTransition(
            makeCtx(nextPhase: "continueOrLeave")
        ).contains("EVE_010"))
    }

    func testFinalWinEventsByLevel() {
        XCTAssertTrue(E2EventTriggers.eventsForTransition(
            makeCtx(levelIndex: 2, levelWinCount: 3, nextPhase: "continueOrLeave")
        ).contains("EVE_110"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(
            makeCtx(levelIndex: 3, levelWinCount: 3, nextPhase: "continueOrLeave")
        ).contains("EVE_230"))
        XCTAssertFalse(E2EventTriggers.eventsForTransition(
            makeCtx(levelIndex: 2, levelWinCount: 1, nextPhase: "continueOrLeave")
        ).contains("EVE_110"))
    }

    func testEndingPreciseBranching() {
        // 结局按 endingId 精确分流（CS 实证 —— 对照 TS eventsForTransition 2026-12-12 版）
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_020")).contains("EVE_END02"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_030")).contains("EVE_END03"))
        XCTAssertFalse(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_030")).contains("EVE_END02"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_070")).contains("EVE_END08"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_080")).contains("EVE_END09"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_090")).contains("EVE_END10"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "victory", endingId: "T_ENDING_100")).contains("EVE_CHALLENGE_100"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_050")).contains("EVE_END06"))
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_040")).contains("EVE_END05"))
    }

    func testEnd090QueuesStaffrollAndEpilogue() {
        // END10 实证顺序（CS_EVENT_END10_00）：EVE_END10 → StaffRoll → EPILOGUE_000 系
        let ids = E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "gameOver", endingId: "T_ENDING_090"))
        XCTAssertTrue(ids.contains("EVE_END10"))
        XCTAssertTrue(ids.contains("EVE_STAFFROLL"))
        XCTAssertTrue(ids.contains("EVE_EPILOGUE"))
        if let end10 = ids.firstIndex(of: "EVE_END10"), let sr = ids.firstIndex(of: "EVE_STAFFROLL"), let ep = ids.firstIndex(of: "EVE_EPILOGUE") {
            XCTAssertLessThan(end10, sr)
            XCTAssertLessThan(sr, ep)
        }
        // END_100 的 EPILOGUE 010 系（CHALLENGE_100 实证 · 無音 BGM C088）
        let ids100 = E2EventTriggers.eventsForTransition(makeCtx(nextPhase: "victory", endingId: "T_ENDING_100"))
        XCTAssertTrue(ids100.contains("EVE_EPILOGUE_CHALLENGE"))
    }

    func testKeyContractEvents() {
        // EVE_030/050：钥匙契约后会话（CS_EVENT_030/050 实证）
        var ctx = makeCtx()
        ctx.keysGained = ["DA_KeyItem_Silver"]
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_030"))
        ctx.keysGained = ["DA_KeyItem_Gold"]
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_050"))
        ctx.keysGained = []
        XCTAssertFalse(E2EventTriggers.eventsForTransition(ctx).contains("EVE_030"))
    }

    func testLevelAdvancedBattleStartEvents() {
        // LevelAdvanced 首战冒头（CS_EVENT_040_01/070_01/220_01 实证）
        var ctx = makeCtx(nextPhase: "playDrinkToBoard")
        ctx.levelAdvanced = true
        ctx.levelIndex = 1
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_040"))
        ctx.levelIndex = 2
        let l3 = E2EventTriggers.eventsForTransition(ctx)
        XCTAssertTrue(l3.contains("EVE_060"))
        XCTAssertTrue(l3.contains("EVE_070"))
        ctx.levelIndex = 3
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_220"))
        ctx.levelIndex = 4
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_CHALLENGE_000"))
        // 非晋级不触发
        var noAdv = makeCtx(nextPhase: "playDrinkToBoard")
        noAdv.levelIndex = 1
        noAdv.levelAdvanced = false
        XCTAssertFalse(E2EventTriggers.eventsForTransition(noAdv).contains("EVE_040"))
    }

    func testFragmentSpitOrderedFirst() {
        // 碎片吐出先于其他胜利事件（CS_EVENT_GoddessFragment_00 实证「ほかの勝利イベントより前」）
        var ctx = makeCtx(levelIndex: 2, levelWinCount: 3, nextPhase: "continueOrLeave")
        ctx.fragmentJustSpat = true
        let ids = E2EventTriggers.eventsForTransition(ctx)
        XCTAssertTrue(ids.contains("EVE_GoddessFragment"))
        if let frag = ids.firstIndex(of: "EVE_GoddessFragment"), let e110 = ids.firstIndex(of: "EVE_110") {
            XCTAssertLessThan(frag, e110)
        }
    }

    func testOverkillWinEve080() {
        var ctx = makeCtx(levelIndex: 2, levelWinCount: 1, nextPhase: "continueOrLeave")
        ctx.overkillWins = 1
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_080"))
        ctx.levelIndex = 0
        XCTAssertFalse(E2EventTriggers.eventsForTransition(ctx).contains("EVE_080"))
    }

    func testBranchPendingEventsRepeatable() {
        // 地狱之门/回想链由选择支驱动，可重复触发（原作实证「話しかけるたびにここへ来る」）
        var ctx = makeCtx(playedIds: ["EVE_120"])
        ctx.hellgateChoicePending = true
        XCTAssertTrue(E2EventTriggers.eventsForTransition(ctx).contains("EVE_120"))
        var recall = makeCtx(playedIds: ["EVE_200"])
        recall.hellRecallPending = true
        XCTAssertTrue(E2EventTriggers.eventsForTransition(recall).contains("EVE_200"))
    }

    func testNormalTurnNoEvents() {
        XCTAssertTrue(E2EventTriggers.eventsForTransition(makeCtx()).isEmpty)
    }

    // MARK: - 播放状态机（对照 TS EventPlayback）

    func testPlaybackAdvancesToEnd() {
        guard let ev = data.event("EVE_010") else {
            XCTFail("EVE_010 missing")
            return
        }
        var pb = E2EventPlayback(event: ev)
        XCTAssertEqual(pb.currentLine()?.key, "EVE_010_000")
        var steps = 0
        while pb.advance() { steps += 1 }
        XCTAssertTrue(pb.finished)
        XCTAssertEqual(steps, ev.lines.count - 1)
        XCTAssertFalse(pb.advance())
    }

    func testDurationClampAndFastForward() {
        guard let ev = data.event("EVE_010") else {
            XCTFail("EVE_010 missing")
            return
        }
        var pb = E2EventPlayback(event: ev)
        let d = pb.currentDuration()
        XCTAssertGreaterThanOrEqual(d, 2.0)
        XCTAssertLessThanOrEqual(d, 5.5)
        pb.fastForward = true
        XCTAssertEqual(pb.currentDuration(), 0.4)
    }

    // MARK: - 队列（对照 TS EventQueue）

    func testQueueDedupAndOrder() {
        var q = E2EventQueue()
        q.enqueue("EVE_010")
        q.enqueue("EVE_110")
        q.enqueue("EVE_010") // 重复不入
        XCTAssertEqual(q.next(), "EVE_010")
        XCTAssertEqual(q.next(), "EVE_010") // 激活中不重取
        q.finishActive()
        XCTAssertEqual(q.next(), "EVE_110")
        q.finishActive()
        XCTAssertTrue(q.idle)
        XCTAssertNil(q.next())
    }
}
