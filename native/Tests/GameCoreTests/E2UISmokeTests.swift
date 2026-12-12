//
//  E2UISmokeTests.swift
//  GameCore2 — v2 UI 层 smoke 测试的引擎侧等价物（v2.1 适配）。
//
//  说明：E2GameViewModel 位于 app target，unit-test bundle 无法直接引用
//  （除非把 SwiftUI app 源码并入测试 target，风险大于收益）。这里复刻
//  ViewModel 的完整驱动逻辑（与 E2GameViewModel 逐条对应），验证：
//  1. 存档 round-trip（E2SaveStore 编解码无损）
//  2. 自动对局在有限步数内推进不卡死、不崩溃，且状态机转移合法
//  3. ViewModel 依赖的派生逻辑（骰子/费用/上限）自查
//

import XCTest

final class E2UISmokeTests: XCTestCase {

    private var data: E2GameData!

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
    }

    // MARK: - 存档 round-trip

    func testSaveStoreRoundTrip() {
        let defaults = UserDefaults(suiteName: "e2smoke.\(UUID().uuidString)")!
        let store = E2SaveStore(defaults: defaults, key: "test.state")

        var state = Engine2.newBattle(data: data, difficulty: .hard)
        state.unlockedEndings = ["T_ENDING_010"]
        state = Engine2.acceptBoard(data: data, state: state)
        state = Engine2.passTrick(data: data, state: state)
        if state.waitingOn == .player, let glass = state.glasses.first(where: { !$0.consumed }) {
            state = Engine2.selectGlass(data: data, state: state, glassId: glass.id)
        }

        store.save(state)
        let restored = store.load()
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored, state, "存档 round-trip 必须无损")

        store.saveEndings(state.unlockedEndings)
        XCTAssertEqual(store.loadEndings(), ["T_ENDING_010"])

        store.clear()
        XCTAssertNil(store.load())
    }

    // MARK: - 完整回合流转不崩溃（复刻 E2GameViewModel 驱动链）

    /// 模拟 VM 的自动决策：每个阶段执行 UI 会触发的同一批引擎调用。
    func testFullAutoplayNeverStallsNorCrashes() {
        var state = Engine2.newBattle(data: data, difficulty: .normal)
        var visitedPhases = Set<E2Phase>()
        var lastSignature = ""
        var stallCount = 0

        for step in 0..<400 {
            visitedPhases.insert(state.phase)
            // 卡死检测：同一 phase 连续多步且日志/回合毫无变化
            let signature = "\(state.phase)-\(state.turnCount)-\(state.log.count)-\(state.playerAlcohol)-\(state.bartenderAlcohol)-\(state.hand.count)"
            if signature == lastSignature {
                stallCount += 1
                XCTAssertLessThan(stallCount, 6, "状态机在 \(state.phase) 卡死")
                if stallCount >= 6 { break }
            } else {
                stallCount = 0
            }
            lastSignature = signature

            switch state.phase {
            case .playDrinkToBoard:
                state = Engine2.acceptBoard(data: data, state: state)

            case .selectTrickCard:
                // 50% 尝试出第一张可用卡，否则 pass —— 与 UI 行为等价
                if step % 2 == 0, let index = state.hand.indices.first(where: {
                    Engine2.trickUseError(data: data, state: state, handIndex: $0) == nil
                }) {
                    let targets = state.glasses.filter { !$0.consumed }
                    state = Engine2.playTrick(data: data, state: state, handIndex: index,
                                              targetGlassId: targets.first?.id)
                    // 出牌后若仍在出卡阶段（非 forceMove），pass 继续
                    if state.phase == .selectTrickCard {
                        state = Engine2.passTrick(data: data, state: state)
                    }
                } else {
                    state = Engine2.passTrick(data: data, state: state)
                }

            case .selectGlass:
                // ping-pong：轮到玩家才需要出手；轮到梵属引擎内部推进（防御性断言）
                if state.waitingOn == .player {
                    let needed = Engine2.playerPickQuota(state: state)
                    let available = state.glasses.filter {
                        !$0.consumed && !state.playerGlassIds.contains($0.id) && !state.bartenderGlassIds.contains($0.id)
                    }.map { $0.id }
                    for id in available.prefix(max(needed, 1)) {
                        if state.phase == .selectGlass && state.waitingOn == .player {
                            state = Engine2.selectGlass(data: data, state: state, glassId: id)
                        }
                    }
                    // 选不出来（极端：无可选杯）则强退防死循环
                    if state.phase == .selectGlass && state.waitingOn == .player
                        && available.isEmpty {
                        XCTFail("选杯阶段轮到玩家但无可选杯 —— 引擎死锁")
                        break
                    }
                } else {
                    // waitingOn 为 bartender/nil 时引擎应已自动推进 —— 防御性断言
                    if state.waitingOn == .bartender {
                        XCTFail("waitingOn=bartender 不应停留（引擎自动推进梵）")
                        break
                    }
                }

            case .discardMode:
                // 弃牌：弃第一张直到回到正常流程
                state = Engine2.discardCards(data: data, state: state, indexes: [0])

            case .ruleProposal:
                // 两键（A5 证伪免费拒绝）：Accept 或付费 Change（钱够才按）
                if step % 3 == 1, state.coins >= Int(Engine2.famRuleChangeCost(data: data, state: state)) {
                    state = Engine2.changeRuleProposal(data: data, state: state)
                } else {
                    state = Engine2.acceptRuleProposal(data: data, state: state)
                }

            case .tpCardChoice:
                state = Engine2.chooseTpCard(data: data, state: state, index: 0)

            case .continueOrLeave:
                state = step % 3 == 0
                    ? Engine2.chooseLeave(data: data, state: state)
                    : Engine2.chooseContinue(data: data, state: state)

            case .soulBar:
                if let affordable = state.soulOffers.first(where: {
                    (data.soulByAsset[$0]?.requiredCoin ?? .max) <= state.coins
                }) {
                    state = Engine2.contractSoul(data: data, state: state, soulAsset: affordable)
                }
                state = Engine2.leaveSoulBar(data: data, state: state)

            case .exploring:
                // spec §6.5 探索模式：抽一次免费调查（画/兔子/钥匙不耗次数），
                // 然后上凳子发起胜负 —— 胜推进/败再战都回到战斗。
                if step % 2 == 0, let search = state.search {
                    let scenePoints = E2SearchEngine.interactPoints.filter {
                        $0.scene == search.scene && E2SearchEngine.pointVisible($0, state: state) && E2SearchEngine.pointEnabled($0, state: state)
                    }
                    if let freePoint = scenePoints.first(where: { $0.cost == 0 }) {
                        let result = E2SearchEngine.inspectPoint(state, pointId: freePoint.id)
                        if result.state != state { state = result.state }
                        if state.phase == .exploring { break }
                    }
                }
                if state.phase == .exploring {
                    state = E2SearchEngine.sitOnStool(state)
                    state = E2SearchEngine.stoolStartBattle(data: data, state: state)
                }

            case .gameOver:
                // 一局结束：验证 unlockedEndings 记录，失败优先再战（spec §2.9）
                if state.winner == .goddess {
                    XCTAssertTrue(state.unlockedEndings.contains("T_ENDING_010") || state.unlockedEndings.contains("T_ENDING_END05"))
                    state = Engine2.retryAfterDefeat(data: data, state: state)
                } else {
                    state = Engine2.newBattle(data: data, difficulty: .normal)
                }

            case .victory:
                state = Engine2.newBattle(data: data, difficulty: .normal)
            }
        }

        // 自动对局应至少触达主要流转链
        XCTAssertTrue(visitedPhases.contains(.selectTrickCard))
        XCTAssertTrue(visitedPhases.contains(.selectGlass))
        XCTAssertTrue(visitedPhases.contains(.ruleProposal))
        XCTAssertTrue(visitedPhases.contains(.playDrinkToBoard))
    }

    // MARK: - ViewModel 依赖的派生逻辑自查

    func testViewModelDerivations() {
        let state = Engine2.newBattle(data: data, difficulty: .normal)
        // reverse §3：L1 RerollCostBase=0 恒免费（A1 裁决：乘法自然归零）
        XCTAssertEqual(Engine2.rerollCost(data: data, state: state), 0)
        // reverse §10：手牌上限 = 等级表 L1=2
        XCTAssertEqual(Engine2.handLimit(data: data, state: state), 2)
        // skillRank 不越界
        for skill in data.playerSkills {
            let rank = Engine2.skillRank(data: data, skillAsset: skill.asset,
                                         playerAlcohol: 0, playerLimit: 14)
            XCTAssertTrue(rank >= 0 && rank < max(skill.ranks.count, 1))
        }
        // 开局 3 杯制（spec §2.2 字节码裁决）
        XCTAssertEqual(state.glasses.count, 3)
        // 骰子 1-6 且 waitingOn 初始为 nil
        XCTAssertTrue((1...6).contains(state.diceRoll))
        XCTAssertNil(state.waitingOn)
        // reverse §15：换规则费用 = 提案条目自带 ChangeCost（开战初无提案 → 兜底价）
        XCTAssertEqual(Engine2.famRuleChangeCost(data: data, state: state), E2Assumptions.standard.famRuleChangeFallbackCost)
    }
}
