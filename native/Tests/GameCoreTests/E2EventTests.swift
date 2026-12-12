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

    func testVictoryTriggersEnd02() {
        XCTAssertTrue(E2EventTriggers.eventsForTransition(
            makeCtx(nextPhase: "victory", winner: "player")
        ).contains("EVE_END02"))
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
