//
//  E2DialogueTests.swift
//  剧情对话系统单元测试 —— 与 src/engine2/dialogue.test.ts（vitest）对齐。
//  测试全部基于打包进 test target 的 dialogueData.json（纯文本结构索引，
//  不含音频二进制）；音频缺失/静音降级路径是 CI 环境的默认假设。
//

import XCTest

final class E2DialogueTests: XCTestCase {

    private var data: E2DialogueData!

    override func setUp() {
        super.setUp()
        data = E2DialogueData.shared
    }

    // MARK: - 数据管道结构（对照 TS：六个表全部进管道）

    func testSixTablesInPipeline() {
        // 2026-12-12 一夜情线接通：item/ui 表白名单键补录（SYS_MEMO_130_TITLE/150_TITLE/_TEXT + SYS_BAR_FAMROOM_DOOR
        // —— CS_EVENT_090_00 / CS_Search_FamRoomMemo/Door 实证引用，对照 TS dialogue.test.ts）
        let tables = Set(data.entries.map { $0.table })
        XCTAssertEqual(tables, ["bartalk", "battle", "event", "past", "endingcall", "bar_femme", "system", "item", "ui"])
        XCTAssertGreaterThan(data.entries.count, 700)
    }

    func testBartalkEntriesAllHaveAudio() {
        let bartalk = data.entries.filter { $0.table == "bartalk" }
        XCTAssertEqual(bartalk.count, 200)
        XCTAssertTrue(bartalk.allSatisfy { $0.hasAudio })
    }

    func testBartalkGroupsPhaseAndOrder() {
        let groups = data.bartalkGroups(forPhase: "000")
        XCTAssertGreaterThan(groups.count, 10)
        for g in groups {
            XCTAssertTrue(g.hasPrefix("BAR_TALK_PHASE000_"))
            let keys = data.bartalkGroups[g] ?? []
            XCTAssertGreaterThanOrEqual(keys.count, 2)
            XCTAssertEqual(keys, keys.sorted(), "组内句序应为 key 升序")
        }
    }

    func testBattleCheersVariants() {
        let keys = data.variantKeys("BATTLE_CHEERS_PHASE000")
        XCTAssertGreaterThanOrEqual(keys.count, 5)
        XCTAssertEqual(keys.first, "BATTLE_CHEERS_PHASE000_000")
    }

    // MARK: - key 解析与索引

    func testEntryIndex() {
        let e = data.entry("BAR_TALK_PHASE000_000_010")
        XCTAssertEqual(e?.group, "BAR_TALK_PHASE000_000")
        XCTAssertEqual(e?.phase, "000")
        XCTAssertEqual(e?.sentence, "010")
    }

    func testTrickVoiceMapping() {
        XCTAssertEqual(data.trickVoiceBySkillAsset.count, 10)
        XCTAssertEqual(data.trickVoiceBySkillAsset["DA_SkillItemV2_0001"], "BATTLE_TRICK_CHECK")
    }

    // MARK: - 时长估算

    func testDurations() {
        XCTAssertEqual(E2DialogueData.subtitleDuration("短"), 1.8, accuracy: 0.001)
        XCTAssertGreaterThan(E2DialogueData.subtitleDuration("这是一句比较长比较长的台词文本内容用于测试时长估算"), 1.8)
        XCTAssertEqual(E2DialogueData.subtitleDuration(String(repeating: "x", count: 200)), 4.5, accuracy: 0.001)
        XCTAssertEqual(E2DialogueData.clampVoiceDuration(0.5), 1.2, accuracy: 0.001)
        XCTAssertEqual(E2DialogueData.clampVoiceDuration(3), 3, accuracy: 0.001)
        XCTAssertEqual(E2DialogueData.clampVoiceDuration(30), 6, accuracy: 0.001)
    }

    func testPhaseSuffix() {
        XCTAssertEqual(E2DialogueData.phaseSuffix(alcohol: 0, limit: 100), "000")
        XCTAssertEqual(E2DialogueData.phaseSuffix(alcohol: 40, limit: 100), "020")
        XCTAssertEqual(E2DialogueData.phaseSuffix(alcohol: 80, limit: 100), "040")
        XCTAssertEqual(E2DialogueData.phaseSuffix(alcohol: 10, limit: 0), "000")
    }

    // MARK: - 触发构建（推断级见报告）

    func testBartalkCueSoberPhase() {
        let player = E2DialoguePlayer(data: data)
        let cue = player.bartalkCue(bartenderAlcohol: 0, bartenderLimit: 100, random: 0.0)
        XCTAssertNotNil(cue)
        XCTAssertTrue(cue!.source.hasPrefix("bartalk:BAR_TALK_PHASE000_"))
        XCTAssertGreaterThanOrEqual(cue!.keys.count, 2)
        XCTAssertEqual(cue!.keys, cue!.keys.sorted())
    }

    func testBartalkCueDrunkMapsTo030() {
        let player = E2DialoguePlayer(data: data)
        let cue = player.bartalkCue(bartenderAlcohol: 80, bartenderLimit: 100, random: 0.0)
        XCTAssertTrue(cue!.source.hasPrefix("bartalk:BAR_TALK_PHASE030_"))
    }

    func testBattleCuePhaseAndFallback() {
        let player = E2DialoguePlayer(data: data)
        let cue = player.battleCue(family: "BATTLE_CHEERS", bartenderAlcohol: 40, bartenderLimit: 100, random: 0.0)
        XCTAssertEqual(cue?.keys.count, 1)
        XCTAssertTrue(cue!.keys[0].hasPrefix("BATTLE_CHEERS_PHASE020_"))
        // 不存在家族静默返回 nil（降级，不崩溃）
        XCTAssertNil(player.battleCue(family: "BATTLE_NONEXISTENT", bartenderAlcohol: 0, bartenderLimit: 100))
    }

    func testTrickCueMapping() {
        let player = E2DialoguePlayer(data: data)
        let cue = player.trickCue(skillAsset: "DA_SkillItemV2_0001", random: 0.0)
        XCTAssertTrue(cue!.keys[0].hasPrefix("BATTLE_TRICK_CHECK"))
        XCTAssertNil(player.trickCue(skillAsset: "DA_SkillItemV2_9999"))
    }

    // MARK: - 队列逻辑（对照 TS DialogueQueue）

    func testQueueSequentialPlayback() {
        let player = E2DialoguePlayer(data: data)
        player.enqueue(E2DialogueCue(source: "bartalk:G1", keys: ["A_000", "A_010"]))
        player.enqueue(E2DialogueCue(source: "battle:WIN", keys: ["W_000"]))
        // 第一条已开始播（无音频走字幕计时；这里只验证入队与计数语义）
        XCTAssertEqual(player.remainingCount, 3)
    }

    func testQueueIgnoresEmptyCue() {
        let player = E2DialoguePlayer(data: data)
        player.enqueue(E2DialogueCue(source: "x", keys: []))
        player.enqueue(nil)
        XCTAssertEqual(player.remainingCount, 0)
        XCTAssertNil(player.currentLine)
    }

    func testClearEmptiesQueue() {
        let player = E2DialoguePlayer(data: data)
        player.enqueue(E2DialogueCue(source: "a", keys: ["K1"]))
        player.clear()
        XCTAssertEqual(player.remainingCount, 0)
        XCTAssertNil(player.currentLine)
    }

    func testCurrentLineUsesZhText() {
        let player = E2DialoguePlayer(data: data)
        // 用真实 key：CI 无音频 → 静默降级纯字幕（正是要测的降级路径）
        let key = data.entries.first(where: { $0.table == "battle" && $0.hasAudio })!.key
        player.enqueue(E2DialogueCue(source: "test", keys: [key]))
        XCTAssertEqual(player.currentLine?.key, key)
        XCTAssertFalse(player.currentLine?.text.isEmpty ?? true)
        XCTAssertFalse(player.currentLine?.voiced ?? true, "CI 无素材：不应声称在播音")
    }
}

// ---- Bar_Femme 低语（第二批接入；对照 TS barFemmeCue） ----
extension E2DialogueTests {
    func testBarFemmeCueGroupRandomLine() {
        let cue = E2DialoguePlayer().barFemmeCue(group: "BAR_F_START000_PHASE000", random: 0)
        XCTAssertNotNil(cue)
        XCTAssertEqual(cue?.keys.count, 1)
        XCTAssertTrue(cue?.keys.first?.hasPrefix("BAR_F_START000_PHASE000_") ?? false)
        XCTAssertEqual(cue?.source, "barfemme:BAR_F_START000_PHASE000")
    }

    func testBarFemmeNextBattlePoolSize() {
        let keys = E2DialogueData.shared.variantKeys("BAR_F_NEXTBATTLE_PHASE000")
        XCTAssertGreaterThanOrEqual(keys.count, 10)
    }

    func testBarFemmeMissingGroupReturnsNil() {
        XCTAssertNil(E2DialoguePlayer().barFemmeCue(group: "BAR_F_NOPE"))
    }
}
