//
//  E2UISmokeTests.swift
//  GameCore2 — v2 UI 层 smoke 测试的引擎侧等价物。
//
//  说明：E2GameViewModel 位于 app target，unit-test bundle 无法直接引用
//  （除非把 SwiftUI app 源码并入测试 target，风险大于收益）。这里复刻
//  ViewModel 的完整驱动逻辑（与 E2GameViewModel 逐条对应），验证：
//  1. 存档 round-trip（E2SaveStore 编解码无损）
//  2. 自动对局在有限步数内推进不卡死、不崩溃，且状态机转移合法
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
        if let glass = state.glasses.first(where: { !$0.consumed }) {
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
            let signature = "\(state.phase)-\(state.turnCount)-\(state.log.count)-\(state.playerAlcohol)-\(state.bartenderAlcohol)"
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

            case .shuffleDrinks:
                XCTFail("shuffleDrinks 不应停留（引擎内瞬时态）")

            case .selectTrickCard:
                // 50% 尝试出第一张可用卡，否则 pass —— 与 UI 行为等价
                if step % 2 == 0, let index = state.hand.indices.first(where: {
                    Engine2.trickUseError(data: data, state: state, handIndex: $0) == nil
                }) {
                    let targets = state.glasses.filter { !$0.consumed }
                    state = Engine2.playTrick(data: data, state: state, handIndex: index,
                                              targetGlassId: targets.first?.id)
                    // 出牌后若仍在出卡阶段（未 forceMove），pass 继续
                    if state.phase == .selectTrickCard {
                        state = Engine2.passTrick(data: data, state: state)
                    }
                } else {
                    state = Engine2.passTrick(data: data, state: state)
                }

            case .selectGlassPlayer:
                if state.pendingTrick.skipPlayerSelect {
                    state = Engine2.confirmSkipSelect(data: data, state: state)
                } else {
                    let needed = state.pendingTrick.doubleDrink ? 2 : 1
                    let available = state.glasses.filter {
                        !$0.consumed && !state.bartenderGlassIds.contains($0.id)
                    }.map { $0.id }
                    for id in available.prefix(needed) {
                        state = Engine2.selectGlass(data: data, state: state, glassId: id)
                    }
                    // 选不出来（极端：无可选杯）则强退防死循环
                    if state.phase == .selectGlassPlayer {
                        break
                    }
                }

            case .selectedGlassBoth, .cheer:
                XCTFail("锁定/结算为引擎内瞬时态，UI 不应观察到停留")

            case .drawCard:
                state = Engine2.advanceAfterDraw(data: data, state: state)

            case .ruleProposal:
                state = step % 2 == 0
                    ? Engine2.acceptRuleProposal(data: data, state: state)
                    : Engine2.rejectRuleProposal(data: data, state: state)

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

            case .gameOver, .victory:
                // 一局结束：验证 unlockedEndings 记录，然后重开
                if state.winner == .goddess {
                    XCTAssertTrue(state.unlockedEndings.contains("T_ENDING_010"))
                }
                state = Engine2.newBattle(data: data, difficulty: .normal)
            }

            // 选杯死锁兜底（不应发生，但保护测试自身）
            if state.phase == .selectGlassPlayer,
               state.glasses.allSatisfy({ $0.consumed || state.bartenderGlassIds.contains($0.id) }) {
                XCTFail("选杯阶段无可选杯 —— 引擎死锁")
                break
            }
        }

        // 自动对局应至少触达规则提案与抽卡阶段（覆盖主要流转链）
        XCTAssertTrue(visitedPhases.contains(.selectTrickCard))
        XCTAssertTrue(visitedPhases.contains(.selectGlassPlayer))
        XCTAssertTrue(visitedPhases.contains(.drawCard))
        XCTAssertTrue(visitedPhases.contains(.ruleProposal))
        XCTAssertTrue(visitedPhases.contains(.playDrinkToBoard))
    }

    // MARK: - ViewModel 依赖的派生逻辑自查

    func testViewModelDerivations() {
        let state = Engine2.newBattle(data: data, difficulty: .normal)
        // 重掷费用：L1 为 0（免费）
        XCTAssertEqual(Engine2.rerollCost(data: data, state: state), 0)
        // 手牌上限默认 4
        XCTAssertEqual(Engine2.handLimit(data: data, state: state), 4)
        // skillRank 不越界
        for skill in data.playerSkills {
            let rank = Engine2.skillRank(data: data, skillAsset: skill.asset,
                                         playerAlcohol: 0, playerLimit: 14)
            XCTAssertTrue(rank >= 0 && rank < max(skill.ranks.count, 1))
        }
        // 双杯双饮目标杯集合非空（开局 6 杯）
        XCTAssertEqual(state.glasses.count, 6)
    }
}
