//
//  Engine2Tests.swift
//  GameCore2 — 1:1 parity port of src/engine2/engine.test.ts (v2.1 字节码裁决版).
//
//  RNG injection mirrors the TS tests: constant-value closures play the role
//  of `rng(v)` and `seq` cycles through scripted values.
//  每个测试注释标注对应 TS 用例语义；90 个用例与 TS describe/it 逐条映射。
//

import XCTest

final class Engine2Tests: XCTestCase {

    private var data: E2GameData!

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
    }

    // MARK: - RNG helpers (mirror of TS rng / seq)

    private func rng(_ v: Double) -> E2Random {
        { v }
    }

    /// 序列随机：循环取值（与 TS seq 语义一致：首个调用取 vals[1]，循环）
    private func seq(_ vals: [Double]) -> E2Random {
        var i = 0
        return {
            i += 1
            if i % vals.count == 0 { return vals[0] }
            return vals[(i - 1) % vals.count]
        }
    }

    // MARK: - Test fixtures（mirror of TS glassWith / battleAtTrick / withHand / atPlayerPick）

    /// 生成一杯指定酒
    private func glassWith(_ id: Int, asset: String, alcoholOverride: Double? = nil, consumed: Bool = false) -> E2Glass {
        let def = data.drinkByAsset[asset]!
        return E2Glass(
            id: id,
            drinkAsset: asset,
            alcohol: alcoholOverride ?? def.alcohol,
            baseAlcohol: def.alcohol,
            revealed: false,
            consumed: consumed,
            specialSkill: def.additionalSpecialSkill
        )
    }

    /// 玩家先手的对局（骰子高位 → rollDice = 6 ≥ 4）
    private func battlePlayerFirst() -> E2EngineState {
        Engine2.newBattle(data: data, random: rng(0.99))
    }

    /// 进入 selectTrickCard 阶段的对局
    private func battleAtTrick() -> E2EngineState {
        Engine2.acceptBoard(data: data, state: battlePlayerFirst(), random: rng(0.5))
    }

    /// 进入选杯阶段（pass 后）的对局
    private func battleAtSelect() -> E2EngineState {
        Engine2.passTrick(data: data, state: battleAtTrick(), random: rng(0.5))
    }

    /// 给手牌塞卡
    private func withHand(_ state: E2EngineState, _ assets: [String]) -> E2EngineState {
        var s = state
        s.hand = assets.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
        return s
    }

    /// 构造：直接处于玩家选杯回合的状态（选杯单元测试用）
    private func atPlayerPick(_ state: E2EngineState) -> E2EngineState {
        var s = state
        s.phase = .selectGlass
        s.waitingOn = .player
        return s
    }

    private func handCard(_ asset: String, remainingTurns: Int? = nil) -> E2HandCard {
        E2HandCard(asset: asset, remainingTurns: remainingTurns, faceDown: false)
    }

    // MARK: - spec §1 · 数据加载与宏观结构

    /// TS: 语义目录数据齐全：18 技能 / 12 酒 / 19 规则 / 54 灵魂
    func testCatalogCounts() {
        XCTAssertEqual(data.playerSkillByAsset.count, 18)
        XCTAssertEqual(data.drinkByAsset.count, 12)
        XCTAssertEqual(data.soulByAsset.count, 54)
    }

    /// TS: 困难模式女神上限 ×1.5（数据已证实）
    func testBartenderLimitHardMode() {
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal), 6)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 0, difficulty: .hard), 9)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 2, difficulty: .normal), 18)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 3, roundIndex: 2, difficulty: .normal), 168)
    }

    // MARK: - spec §2.1 · 骰子先手（A6 证伪：不是硬币）

    /// TS: 骰子 1-6，≥4 玩家先手；仅开局掷一次
    func testDiceFirstMover() {
        let high = Engine2.newBattle(data: data, random: rng(0.99))
        XCTAssertEqual(high.diceRoll, 6)
        XCTAssertEqual(high.roundStarter, .player)
        let mid = Engine2.newBattle(data: data, random: rng(0.5))
        XCTAssertEqual(mid.diceRoll, 4)
        XCTAssertEqual(mid.roundStarter, .player)
        let low = Engine2.newBattle(data: data, random: rng(0.1))
        XCTAssertEqual(low.diceRoll, 1)
        XCTAssertEqual(low.roundStarter, .bartender)
    }

    /// TS: 骰子整场不变：acceptBoard 不再重掷
    func testDiceNotRerolledByAccept() {
        let s = Engine2.newBattle(data: data, random: rng(0.1))
        let after = Engine2.acceptBoard(data: data, state: s, random: rng(0.99))
        XCTAssertEqual(after.diceRoll, s.diceRoll)
        XCTAssertEqual(after.roundStarter, .bartender)
    }

    /// TS: 1stCheers：第一场第一杯玩家固定先选（即使骰子是梵先手）
    func testFirstCheerPlayerFirst() {
        let s = Engine2.newBattle(data: data, random: rng(0.1))
        XCTAssertEqual(s.roundStarter, .bartender)
        XCTAssertTrue(s.isFirstCheer)
        let sel = Engine2.passTrick(data: data, state: Engine2.acceptBoard(data: data, state: s, random: rng(0.5)), random: rng(0.5))
        XCTAssertEqual(sel.phase, .selectGlass)
        XCTAssertEqual(sel.waitingOn, .player)
        XCTAssertEqual(sel.playerGlassIds.count, 0)
        XCTAssertEqual(sel.bartenderGlassIds.count, 0)
    }

    /// TS: 非第一轮：按骰子先手 —— 梵先手则梵先自动选一杯
    func testNonFirstRoundUsesDiceStarter() {
        var s = Engine2.newBattle(data: data, random: rng(0.1)) // 梵先手
        s.isFirstCheer = false
        let sel = Engine2.passTrick(data: data, state: Engine2.acceptBoard(data: data, state: s, random: rng(0.5)), random: rng(0.5))
        XCTAssertEqual(sel.bartenderGlassIds.count, 1) // 梵已先选
        XCTAssertEqual(sel.waitingOn, .player)
    }

    /// TS: ping-pong 交替：玩家选完后梵自动补选，双方齐则锁定结算
    func testPingPongLockAfterBothPick() {
        let sel = battleAtSelect()
        XCTAssertEqual(sel.waitingOn, .player)
        let target = sel.glasses.first(where: { !$0.consumed })!.id
        let after = Engine2.selectGlass(data: data, state: sel, glassId: target, random: rng(0.5))
        XCTAssertNotEqual(after.phase, .selectGlass)
        XCTAssertEqual(after.bartenderGlassIds.count, 1)
    }

    // MARK: - spec §2.2/§2.5 · 3 杯制桌面与回收牌堆

    /// TS: 开局桌面恰好 3 杯（推翻 6 杯制）
    func testOpeningTableHasThreeGlasses() {
        let s = Engine2.newBattle(data: data, random: rng(0.5))
        XCTAssertEqual(s.glasses.count, 3)
        XCTAssertTrue(s.glasses.allSatisfy { !$0.consumed })
    }

    /// TS: 牌堆为有序数组且开局取走 3 张
    func testDeckOrderedAndDealTakesThree() {
        let deck = Engine2.buildDeck(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                     mods: .empty(), random: rng(0.5))
        XCTAssertEqual(deck.count, E2Assumptions.standard.deckBatchCount * 3)
        let dealt = Engine2.dealTable(data: data, deck: deck, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                      mods: .empty(), random: rng(0.5))
        XCTAssertEqual(dealt.glasses.count, 3)
        XCTAssertEqual(dealt.deck.count, deck.count - 3)
    }

    /// TS: 喝掉的酒随机插回牌堆（AddDrinkToDeckRandom），不消失
    func testAddDrinkToDeckRandomPositions() {
        let deck = ["DA_Drink_0010"]
        XCTAssertEqual(Engine2.addDrinkToDeckRandom(deck: deck, drinkAsset: "DA_Drink_0020", random: rng(0.999)),
                       ["DA_Drink_0010", "DA_Drink_0020"])
        XCTAssertEqual(Engine2.addDrinkToDeckRandom(deck: deck, drinkAsset: "DA_Drink_0020", random: rng(0)),
                       ["DA_Drink_0020", "DA_Drink_0010"])
    }

    /// TS: Cheer 后喝掉的酒回到牌堆：牌堆长度守恒
    func testCheerRecyclesDrinksToDeck() {
        var s = battleAtSelect()
        let glasses = (0..<3).map { glassWith($0, asset: "DA_Drink_0010") }
        let deckBefore = s.drinkDeck.count
        s.glasses = glasses
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        // 玩家 1 杯 + 梵 1 杯 = 2 杯插回 → 牌堆长度 = 原长 + 2
        XCTAssertEqual(after.drinkDeck.count, deckBefore + 2)
    }

    /// TS: 补杯：空位从牌堆顶补满 3 杯一批
    func testRefillGlassesFromDeckTop() {
        let glasses = [glassWith(0, asset: "DA_Drink_0010", consumed: true), glassWith(1, asset: "DA_Drink_0020")]
        let deck = ["DA_Drink_0010", "DA_Drink_0010", "DA_Drink_0010"]
        let refilled = Engine2.refillGlasses(data: data, glasses: glasses, deck: deck,
                                             unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                             mods: .empty(), random: rng(0.5))
        XCTAssertFalse(refilled.glasses[0].consumed)
        XCTAssertEqual(refilled.deck.count, deck.count - 1)
    }

    /// TS: 转换规则：解锁水后低随机触发 30% 转换（Rate30）
    func testTransformRuleTriggersWhenUnlocked() {
        let dealt = Engine2.dealTable(
            data: data,
            deck: ["DA_Drink_0010", "DA_Drink_0010", "DA_Drink_0010"],
            unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020", E2GameData.drinkWater],
            mods: .empty(), random: rng(0.1)
        )
        XCTAssertTrue(dealt.glasses.contains(where: { $0.drinkAsset == E2GameData.drinkWater }))
    }

    /// TS: 转换规则：目标未解锁时不生效
    func testTransformRuleRequiresUnlock() {
        let dealt = Engine2.dealTable(
            data: data,
            deck: ["DA_Drink_0010", "DA_Drink_0010", "DA_Drink_0010"],
            unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
            mods: .empty(), random: rng(0.1)
        )
        XCTAssertTrue(dealt.glasses.allSatisfy {
            $0.drinkAsset != E2GameData.drinkWater && $0.drinkAsset != E2GameData.drinkHellSpiritus
        })
    }

    /// TS: 阿斯塔龙舌兰 drawOnlyByTransform 不进普通候选池
    func testAstaquilaExcludedFromPool() {
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020", "DA_Drink_0120"], mods: .empty())
        XCTAssertFalse(pool.contains(where: { $0.asset == "DA_Drink_0120" }))
    }

    // MARK: - spec §2.2 · 重掷与上桌奖励

    /// reverse §3：免费次数内费用 0（默认免费 10 次），超出后线性递增
    func testRerollCostFreeThenLinear() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5)) // L2 base=20
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: s), 20)
        // rerollCount 0..10 全部免费（freeN=10，count = max(0, n-10)）
        for n in 0...10 {
            s.rerollCount = n
            XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 0, "count (n) 应免费")
        }
        s.rerollCount = 11
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 20) // (11-10)×20
        s.rerollCount = 12
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 40)
        s.rerollCount = 13
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 60)
    }

    /// reverse §3 / A1 裁决：L1 RerollCostBase=0 → 乘法自然归零恒免费
    func testLevel1RerollAlwaysFree() {
        var s = Engine2.newBattle(data: data, levelIndex: 0, random: rng(0.5))
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: s), 0)
        s.rerollCount = 99
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 0) // 远超免费次数也是 0
    }

    /// reverse §3：免费次数内重掷不扣硬币
    func testRerollFreeWithinFreeCount() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        s.coins = 100
        let after = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.coins, 100) // count 1 ≤ freeN 10 → 免费
        XCTAssertEqual(after.rerollCount, 1)
    }

    /// reverse §3：灵魂 FreeChangeCountBonus 在默认 10 次上累加免费次数
    func testFreeChangeCountBonusStacks() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        s.nextRoundBuffs.freeChangeCountBonus = 2
        // freeN = 10+2 = 12：count 12 免费，count 13 起收费
        s.rerollCount = 12
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 0)
        s.rerollCount = 13
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 20)
    }

    /// reverse §3：费用乘区 finite_or_1 —— 非有限/负值按 1.0 计
    func testFiniteOrOneMultiplier() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        s.rerollCount = 11
        let normalCost = Engine2.rerollCost(data: data, state: s)
        var nanAsm = E2Assumptions.standard
        nanAsm.coinMult1 = .nan
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s, asm: nanAsm), normalCost)
        var negAsm = E2Assumptions.standard
        negAsm.coinMult2 = -5
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s, asm: negAsm), normalCost)
        var x2 = E2Assumptions.standard
        x2.coinMult1 = 2
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s, asm: x2), normalCost * 2)
    }

    /// TS: 重掷一次一杯换杯（桌面仍是 3 杯），钱不够禁按
    func testRerollReplacesOneGlassAndDeniesWhenPoor() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        // 造出收费场景：rerollCount=11 → 费用 20
        s.coins = 5
        s.rerollCount = 11
        let denied = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(denied.coins, 5)
        XCTAssertEqual(denied.rerollCount, 11)
        XCTAssertTrue(denied.log.contains(where: { $0.contains("硬币不足") }))
        s.coins = 100
        let ok = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(ok.glasses.count, 3)
        XCTAssertEqual(ok.coins, 80) // 扣 20
    }

    /// TS: L5 round11+ 重掷覆写为 60（数据已证实）
    func testLevel5RerollOverride() {
        let s = Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 10, random: rng(0.5))
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: s), 60)
    }



    /// reverse §6：桌面奖励 = Σ杯酒精 + 5×特殊杯数；同酒过半 ×1.5（trunc）
    func testDeckBonusHalfSame() {
        let glasses = [
            glassWith(0, asset: "DA_Drink_0020"), // alc5
            glassWith(1, asset: "DA_Drink_0020"), // alc5 同度数
            glassWith(2, asset: "DA_Drink_0050"), // 路西法苦艾酒 alc1 isSpecial → +5
        ]
        // v = 5+5+1+5 = 16；maxSame=2 ×2=4 ≥ 3 → trunc(16×1.5)=24
        XCTAssertEqual(Engine2.calcDrinkDeckBonus(data: data, glasses: glasses), 24)
        var s = battlePlayerFirst()
        s.glasses = glasses
        s.coins = 0
        let after = Engine2.acceptBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.coins, 24)
    }

    /// reverse §6：全同 ×2 且不与 ×1.5 叠加；异度数无倍乘
    func testDeckBonusAllSameAndMixed() {
        let allSame = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        // v = 3 → ×2 = 6
        XCTAssertEqual(Engine2.calcDrinkDeckBonus(data: data, glasses: allSame), 6)
        // 0010(1)/0020(5)/水0030(-3)：v = 1+5-3 = 3，全不同无倍乘
        let mixed = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0030")]
        XCTAssertEqual(Engine2.calcDrinkDeckBonus(data: data, glasses: mixed), 3)
    }

    // MARK: - spec §2.3 · 出牌循环（一回合多卡）

    /// TS: 非 force 卡用完后保持 selectTrickCard，可继续出卡
    func testMultiCardChaining() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0001", "DA_SkillItemV2_0001"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: s.glasses[0].id, random: rng(0.99))
        XCTAssertEqual(after.phase, .selectTrickCard) // 可再出
        let second = Engine2.playTrick(data: data, state: after, handIndex: 0, targetGlassId: after.glasses.count > 1 ? after.glasses[1].id : nil, random: rng(0.99))
        XCTAssertEqual(second.hand.count, 0)
        XCTAssertEqual(second.phase, .selectTrickCard)
    }

    /// TS: forceMoveToSelectGlass 卡（双杯双饮）用后直进选杯，不可再出卡
    func testForceMoveToSelectGlassCard() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0002", "DA_SkillItemV2_0001"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(after.phase, .selectGlass)
        var selPhase = after
        selPhase.phase = .selectGlass
        XCTAssertTrue(Engine2.trickUseError(data: data, state: selPhase, handIndex: 0)?.contains("当前阶段") ?? false)
    }

    /// TS: passTrick 显式进入选杯
    func testPassTrickEntersSelection() {
        let s = battleAtTrick()
        let after = Engine2.passTrick(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.phase, .selectGlass)
    }

    /// TS: 错乱之钟：梵配额 2 杯（bartenderPickQuota）
    func testMadnessBellBartenderQuotaTwo() {
        var s = battleAtTrick()
        s.playerAlcohol = 50
        s.playerLimitBase = 60
        s = withHand(s, ["DA_SkillItemV2_0005"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertTrue(after.pendingTrick.madnessBell)
        XCTAssertEqual(Engine2.bartenderPickQuota(state: after), 2)
        var cur = after
        if cur.waitingOn == .player {
            let target = cur.glasses.first(where: { !$0.consumed })!.id
            cur = Engine2.selectGlass(data: data, state: cur, glassId: target, random: rng(0.5))
        }
        XCTAssertEqual(cur.bartenderGlassIds.count, 2)
    }

    /// TS: 双杯双饮：玩家配额 2 杯
    func testDoubleDrinkPlayerQuotaTwo() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0002"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(Engine2.playerPickQuota(state: after), 2)
    }

    // MARK: - spec §2.4 · Cheer 顺序结算（A3 证伪：先梵后玩家）

    /// TS: setupCheer —— 构造玩家/梵各一杯的选杯态
    private func setupCheer(playerG: String, bartenderG: String) -> E2EngineState {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: playerG), glassWith(1, asset: bartenderG), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderGlassIds = [1]
        return atPlayerPick(s)
    }

    /// TS: 每杯醉意 = trunc(alcohol × multiplier) 逐杯累加
    func testTruncPerGlassAccumulation() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0001"])
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: E2GameData.drinkWater), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.modifiers = mods
        s.playerAlcohol = 5
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        // 玩家喝水 trunc(-3×2)=-6 → 5-6=0（clamp）
        XCTAssertEqual(after.playerAlcohol, 0)
    }

    /// TS: 日志顺序：梵先饮，玩家后饮
    func testCheerLogOrderBartenderFirst() {
        let s = setupCheer(playerG: "DA_Drink_0010", bartenderG: "DA_Drink_0010")
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        let cheerLog = after.log.first(where: { $0.hasPrefix("Cheer：") })
        XCTAssertNotNil(cheerLog)
        if let cheerLog,
           let bRange = cheerLog.range(of: "梵先饮"),
           let pRange = cheerLog.range(of: "玩家后饮") {
            XCTAssertTrue(bRange.lowerBound < pRange.lowerBound)
        } else {
            XCTFail("Cheer 日志缺少梵先饮/玩家后饮标记")
        }
    }

    /// TS: 双倒判定（BustBoth）：玩家爆优先判、双倒最内层 → draw
    func testBustBothIsDraw() {
        var s = setupCheer(playerG: "DA_Drink_0020", bartenderG: "DA_Drink_0020")
        s.playerAlcohol = 10
        s.bartenderAlcohol = 3
        s.bartenderLimit = 6
        s.bartenderGlassIds = [1]
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        XCTAssertEqual(after.phase, .gameOver)
        XCTAssertEqual(after.winner, .draw)
        XCTAssertTrue(after.unlockedEndings.contains("T_ENDING_000"))
    }

    /// TS: 呕吐之吻转移可补判梵爆杯（OR bBusted 语义）：玩家转移后梵超上限 → 胜
    func testPukeyKissTransferRejudgeBartender() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0040"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 13
        s.bartenderAlcohol = 0
        s.bartenderLimit = 6
        s.pendingTrick.pukeyKiss = true
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        // 玩家 +9 转移给梵 → 梵 0+1(自饮)+9=10 ≥ 6 爆；玩家保持 13 < 14 不爆 → BustBartender
        XCTAssertEqual(after.winner, .player)
        XCTAssertEqual(after.playerAlcohol, 13)
        XCTAssertEqual(after.bartenderAlcohol, 10)
    }

    /// TS: 错乱之钟：梵喝两杯醉意累加两杯
    func testMadnessBellTwoGlassSum() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0020")]
        s.bartenderAlcohol = 0
        s.pendingTrick.madnessBell = true
        s.bartenderGlassIds = [1, 2]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        XCTAssertEqual(after.bartenderAlcohol, 10) // 5+5
    }

    /// TS: 强度/回收：双方喝掉的杯均 consumed 并插回牌堆
    func testBothConsumedGlassesMarked() {
        let s = setupCheer(playerG: "DA_Drink_0010", bartenderG: "DA_Drink_0020")
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        XCTAssertTrue(after.glasses[0].consumed)
        XCTAssertTrue(after.glasses[1].consumed)
    }

    // MARK: - spec §2.6 · 被动收集技能卡与超限弃牌

    /// TS: 喝酒按 AdditionalSkills 权重抽卡（命中时获得），可能为空
    func testPassiveSkillCollectionOnDrink() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.hand = []
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let hit = Engine2.selectGlass(data: data, state: s, glassId: 0, random: seq([0.5, 0.5, 0.5, 0.1]))
        XCTAssertTrue(hit.hand.contains(where: { $0.asset == "DA_SkillItemV2_0001" }))
    }

    /// TS: AdditionalSpecialSkill 必给无概率（若存在）
    func testAdditionalSpecialSkillAlwaysGranted() {
        let withSpecial = data.drinks.first(where: { $0.additionalSpecialSkill != nil })
        guard let specialDrink = withSpecial else {
            XCTAssertTrue(true) // 目录中无特殊附带酒，跳过
            return
        }
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: specialDrink.asset), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.hand = []
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertTrue(after.hand.contains(where: { $0.asset == specialDrink.additionalSpecialSkill }))
    }

    /// TS: 梵喝的酒不产卡（仅玩家喝下的生效）
    func testBartenderDrinksProduceNoCards() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.hand = []
        s.pendingTrick.skipPlayerSelect = true
        s = atPlayerPick(s)
        s.phase = .selectTrickCard
        s.waitingOn = nil
        let sel = Engine2.enterGlassSelection(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(sel.hand.filter { $0.asset == "DA_SkillItemV2_0001" }.count, 0)
    }

    /// reverse §10：满手后新抽卡静默丢弃，不进 discardMode
    func testSilentDropWhenHandFull() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 0
        s.bartenderLimit = 99
        s.bartenderGlassIds = [1]
        // 手牌已满 2 张（等级表 L1=2）+ 喝酒抽卡 → 新卡静默丢弃，手牌不变
        s.hand = (0..<2).map { _ in handCard("DA_SkillItemV2_0004") }
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: seq([0.5, 0.5, 0.1]))
        XCTAssertEqual(after.hand.count, 2) // 静默丢弃，不增加
        XCTAssertTrue(after.log.contains(where: { $0.contains("手牌已满") }))
        XCTAssertNotEqual(after.phase, .discardMode)
    }

    /// reverse §10：AllowOverLimit 路径（TP 3选1）超限后走强制弃牌
    func testOverLimitViaAllowOverLimitPath() {
        var s = battleAtTrick()
        s.phase = .tpCardChoice
        s.hand = (0..<2).map { _ in handCard("DA_SkillItemV2_0004") }
        s.tpCardOptions = ["DA_SkillItemV2_0003", "DA_SkillItemV2_0004", "DA_SkillItemV2_0001"]
        let after = Engine2.chooseTpCard(data: data, state: s, index: 1)
        XCTAssertEqual(after.hand.count, 3) // 超上限 2 → 3 张
        XCTAssertEqual(after.phase, .discardMode)
        XCTAssertEqual(after.discardReturnPhase, .continueOrLeave)
    }

    /// reverse §10：手牌上限等级表 L1=2, L2-5=3, L6-10=4, L11+=5（DT 数据已证实，L20=7）
    func testHandLimitLevelTable() {
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 1), 2)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 2), 3)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 5), 3)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 6), 4)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 10), 4)
        XCTAssertEqual(Engine2.handLimitForLevel(data: data, level: 11), 5)
    }

    /// TS: 弃牌不足上限时保持 discardMode
    func testDiscardStaysWhenStillOverLimit() {
        var s = battleAtTrick()
        s.phase = .discardMode
        s.discardReturnPhase = .ruleProposal
        s.hand = (0..<4).map { _ in handCard("DA_SkillItemV2_0001") }
        let after = Engine2.discardCards(data: data, state: s, indexes: [0], random: rng(0.5)) // 4-1=3 仍 > 2
        XCTAssertEqual(after.phase, .discardMode)
        let done = Engine2.discardCards(data: data, state: after, indexes: [0], random: rng(0.5)) // 3-1=2 ≤ 2
        XCTAssertEqual(done.phase, .ruleProposal)
    }

    // MARK: - spec §2.7 · 规则提案两键（A5 证伪：无免费拒绝）

    /// TS: Cheer 后自动进入规则提案（DrawCard→SuggestChangeRules 链）
    func testCheerLeadsToRuleProposalChain() {
        let s = battleAtSelect()
        let target = s.glasses.first(where: { !$0.consumed })!.id
        let after = Engine2.selectGlass(data: data, state: s, glassId: target, random: rng(0.5))
        XCTAssertTrue([E2Phase.ruleProposal, .discardMode, .continueOrLeave, .gameOver, .tpCardChoice].contains(after.phase))
    }

    /// TS: Accept：规则修饰作用于下一轮
    func testAcceptRuleAppliesModifiers() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        s.proposedRules = ["DA_FamSkillItem_0001"]
        let after = Engine2.acceptRuleProposal(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.phase, .playDrinkToBoard)
        XCTAssertEqual(after.modifiers.magnitude, 2)
        XCTAssertTrue(after.modifiers.activeRules.contains("DA_FamSkillItem_0001"))
    }

    /// reverse §15：换规则费用 = 条目自带 ChangeCost × 乘区（DA 50-300，非统一常数）
    func testFamRuleChangeCostEntryBased() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        // L1 DA_FamSkillItem_0001 的 ChangeCost=100（DA 数据）
        s.proposedRules = ["DA_FamSkillItem_0001"]
        XCTAssertEqual(Engine2.famRuleChangeCost(data: data, state: s), 100)
        // DA_FamSkillItem_0003 的 ChangeCost=50
        s.proposedRules = ["DA_FamSkillItem_0003"]
        XCTAssertEqual(Engine2.famRuleChangeCost(data: data, state: s), 50)
    }

    /// reverse §15：组合提案用 combo 条目 ChangeCost（L2 0008+0009 → 210）
    func testFamRuleChangeCostCombo() {
        var s = battleAtTrick()
        s.levelIndex = 1
        s.phase = .ruleProposal
        s.proposedRules = ["DA_FamSkillItem_0008", "DA_FamSkillItem_0009"]
        XCTAssertEqual(Engine2.famRuleChangeCost(data: data, state: s), 210)
    }

    /// reverse §15：付费重抽，支付后立即重提案
    func testChangeRulePaid() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        s.proposedRules = ["DA_FamSkillItem_0001"]
        s.coins = 500
        let after = Engine2.changeRuleProposal(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.coins, 400) // 0001 条目 ChangeCost=100
        XCTAssertEqual(after.famRuleChangeCount, 1)
        XCTAssertEqual(after.phase, .ruleProposal)
    }

    /// TS: Change：钱不够禁按（返回原状态+日志）
    func testChangeRuleDeniedWhenPoor() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        s.proposedRules = ["DA_FamSkillItem_0001"]
        s.coins = 0
        let after = Engine2.changeRuleProposal(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.coins, 0)
        XCTAssertEqual(after.famRuleChangeCount, 0)
        XCTAssertTrue(after.log.contains(where: { $0.contains("硬币不足") }))
    }

    /// TS: proposeRules 生成提案来自关卡权重表
    func testProposeRulesFromLevelTable() {
        let s = battleAtTrick()
        let proposed = Engine2.proposeRules(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(proposed.phase, .ruleProposal)
        XCTAssertGreaterThanOrEqual(proposed.proposedRules.count, 1)
    }

    // MARK: - spec §2.8 · TP 轨道与免费 3 选 1

    /// TS: 喝酒按酒 tp 累加 tpTrack
    func testTpAccumulatesPerGlass() {
        var s = battleAtSelect()
        // 利维坦阿夸维特 tp3
        s.glasses = [glassWith(0, asset: "DA_Drink_0100"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderLimit = 99
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.tpTrack, 3)
    }

    /// TS: 胜利结算时 TP 满 3 → 清零 + tpCardChoice 3 选 1
    func testTpFullTriggersCardChoiceOnVictory() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.tpTrack = 2
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
        XCTAssertEqual(after.winner, .player)
        XCTAssertEqual(after.phase, .tpCardChoice)
        XCTAssertEqual(after.tpTrack, 0)
        XCTAssertEqual(after.tpCardOptions.count, 3)
    }

    /// TS: chooseTpCard 加入手牌后进入 continueOrLeave
    func testChooseTpCardAddsToHand() {
        var s = battleAtTrick()
        s.phase = .tpCardChoice
        s.hand = [] // 空手选牌：加入后 1 ≤ 上限 2 不触发弃牌
        s.tpCardOptions = ["DA_SkillItemV2_0003", "DA_SkillItemV2_0004", "DA_SkillItemV2_0001"]
        let after = Engine2.chooseTpCard(data: data, state: s, index: 1)
        XCTAssertTrue(after.hand.contains(where: { $0.asset == "DA_SkillItemV2_0004" }))
        XCTAssertEqual(after.phase, .continueOrLeave)
    }

    /// TS: TP 未满 3 时胜利直接 continueOrLeave，无 tpCardChoice
    func testTpBelowThreeNoChoice() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.tpTrack = 0
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.phase, .continueOrLeave)
        XCTAssertEqual(after.tpTrack, 1) // 酒 tp1 累加不清零
    }

    /// TS: drawTpCardOptions 抽 3 张不重复主动卡
    func testDrawTpCardOptionsThreeDistinct() {
        let options = Engine2.drawTpCardOptions(data: data, random: rng(0.5))
        XCTAssertEqual(options.count, 3)
        XCTAssertEqual(Set(options).count, 3)
        XCTAssertTrue(options.allSatisfy { data.playerSkillByAsset[$0]?.passive != true })
    }

    // MARK: - spec §2.9 · 醉意跨场规则

    /// TS: winState —— 构造一场胜利
    private func winState() -> E2EngineState {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 3
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.tpTrack = 0
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        return Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.5))
    }

    /// TS: 玩家醉意每场清零（newBattle / chooseContinue）
    func testAlcoholClearsEachBattle() {
        let won = winState()
        XCTAssertGreaterThan(won.playerAlcohol, 0) // 胜利时玩家有醉意
        let cont = Engine2.chooseContinue(data: data, state: won, random: rng(0.5))
        XCTAssertEqual(cont.playerAlcohol, 0) // spec §2.9：每场清零
        XCTAssertEqual(cont.bartenderAlcohol, 0) // 胜利语义：梵清零
    }

    /// TS: chooseContinue 重掷骰子并复位 1stCheers
    func testContinueRerollsDiceAndResetsFirstCheer() {
        let won = winState()
        let cont = Engine2.chooseContinue(data: data, state: won, random: rng(0.1)) // 低位 → 梵先手
        XCTAssertEqual(cont.diceRoll, 1)
        XCTAssertEqual(cont.roundStarter, .bartender)
        XCTAssertTrue(cont.isFirstCheer)
        XCTAssertEqual(cont.glasses.count, 3)
    }

    /// TS: 失败再战：梵保留 trunc(×0.1) 醉意
    func testRetryAfterDefeatKeepsTenPercent() {
        var s = battleAtTrick()
        s.phase = .gameOver
        s.winner = .goddess
        s.bartenderAlcohol = 25
        // spec §6.5：默认路径下败北进入探索（见 E2SearchTests）；此处验证旧版降级路径语义
        var legacyAsm = E2Assumptions()
        legacyAsm.searchModeEnabled = false
        let retry = Engine2.retryAfterDefeat(data: data, state: s, random: rng(0.5), asm: legacyAsm)
        XCTAssertEqual(retry.bartenderAlcohol, 2) // trunc(25×0.1)=2
        XCTAssertEqual(retry.playerAlcohol, 0)
        XCTAssertEqual(retry.phase, .playDrinkToBoard)
    }

    /// TS: 战斗内无自然衰减：Cheer 不降低既有醉意（无酒时不变）
    func testNoNaturalDecayInBattle() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 5
        s.pendingTrick.skipPlayerSelect = true
        s = atPlayerPick(s)
        s.phase = .selectTrickCard
        s.waitingOn = nil
        let sel = Engine2.enterGlassSelection(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(sel.playerAlcohol, 5) // 无衰减
    }

    // MARK: - spec §4 (A9) · rank 阈值判定

    /// TS: 双杯双饮阈值 [2,14,26,38]：醉意跨阈值升 rank
    func testDoubleDrinkRankThresholds() {
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 0, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 2, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 14, playerLimit: 40), 1)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 26, playerLimit: 40), 2)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 38, playerLimit: 60), 3)
    }

    /// TS: 呕吐之吻 OffsetFromAlcoholMax 模式：醉意 ≥ 上限+负偏移
    func testPukeyKissOffsetFromMaxMode() {
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 9, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 10, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 11, playerLimit: 14), 1)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 13, playerLimit: 14), 3)
    }

    /// TS: 灵魂 RankUpTo 抬升 rank 下限
    func testSoulRankUpLiftsFloor() {
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0001", playerAlcohol: 0, playerLimit: 14,
                                         rankUps: ["DA_SkillItemV2_0001": 2]), 2)
    }

    // MARK: - spec §4 · 主动卡真实语义

    /// TS: 查验：揭示目标杯，rank0 无额外揭示
    func testCheckCardRevealsTarget() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        let targetId = s.glasses.first(where: { !$0.consumed })!.id
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx, targetGlassId: targetId, random: rng(0.99))
        XCTAssertTrue(after.glasses.first(where: { $0.id == targetId })?.revealed ?? false)
        XCTAssertEqual(after.glasses.filter { $0.revealed }.count, 1)
    }

    /// TS: 查验 rank3：90% 概率额外随机揭示一杯
    func testCheckCardRank3ExtraReveal() {
        var s = battleAtTrick()
        s.playerAlcohol = 40
        s.playerLimitBase = 60
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        let targetId = s.glasses[0].id
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx, targetGlassId: targetId, random: seq([0.5, 0.5]))
        XCTAssertGreaterThanOrEqual(after.glasses.filter { $0.revealed }.count, 2)
    }

    /// TS: 冷静：醉意 -8、上限 -3（rank0）
    func testCalmCardReducesAlcohol() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0003"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(after.playerAlcohol, 2)
        XCTAssertEqual(after.playerLimitBase, 14 - 3)
    }

    /// TS: 恶魔的祝福 rank0：选杯度数 ×2；rank3 ×5
    func testDevilBlessingMultiplies() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0004"])
        let targetId = s.glasses[0].id
        let base = s.glasses[0].alcohol
        let r0 = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: targetId, random: rng(0.5))
        XCTAssertEqual(r0.glasses.first(where: { $0.id == targetId })?.alcohol, base * 2)

        var s3 = s
        s3.playerAlcohol = 46
        s3.playerLimitBase = 60
        let r3 = Engine2.playTrick(data: data, state: s3, handIndex: 0, targetGlassId: targetId, random: rng(0.5))
        XCTAssertEqual(r3.glasses.first(where: { $0.id == targetId })?.alcohol, base * 5)
    }

    /// TS: 错乱之钟 rank0（50%）：random 高位时失败
    func testMadnessBellFailsOnHighRoll() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0005"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.9))
        XCTAssertFalse(after.pendingTrick.madnessBell)
    }

    /// TS: 碎杯破局：砸碎一杯并跳过玩家选杯，玩家配额为 0
    func testBreakGlassSkipsPlayerSelect() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0006"])
        let targetId = s.glasses[0].id
        let before = s.playerAlcohol
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: targetId, random: rng(0.5))
        XCTAssertTrue(after.glasses.first(where: { $0.id == targetId })?.consumed ?? false)
        XCTAssertTrue(after.pendingTrick.skipPlayerSelect)
        XCTAssertEqual(Engine2.playerPickQuota(state: after), 0)
        // 碎杯破局是 forceMoveToSelectGlass？查看数据 —— 若不是则需 pass；
        // 无论如何进入选杯流程后玩家不喝（配额 0 → 直接锁定）
        var sel = after.phase == .selectGlass ? after : Engine2.passTrick(data: data, state: after, random: rng(0.5))
        if sel.phase == .selectGlass && sel.waitingOn == .player {
            let t = sel.glasses.first(where: { !$0.consumed })!.id
            sel = Engine2.selectGlass(data: data, state: sel, glassId: t, random: rng(0.5))
        }
        XCTAssertEqual(sel.playerAlcohol, before)
    }

    /// TS: 兴奋剂：获得恶魔之肝被动卡（2 回合消失标记）
    func testStimulantGrantsLiver() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0007"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        let liver = after.hand.first(where: { $0.asset == "DA_SkillItemV2_0101" })
        XCTAssertNotNil(liver)
        XCTAssertEqual(liver?.remainingTurns, 2)
    }

    /// TS: 天堂地狱：正面变水 / 反面变地狱生命之水
    func testHeavenHellCoinFlip() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0008"])
        let targetId = s.glasses[0].id
        let heads = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: targetId, random: rng(0.1))
        XCTAssertEqual(heads.glasses.first(where: { $0.id == targetId })?.drinkAsset, E2GameData.drinkWater)

        var s2 = battleAtTrick()
        s2.playerAlcohol = 2
        s2 = withHand(s2, ["DA_SkillItemV2_0008"])
        let targetId2 = s2.glasses[0].id
        let tails = Engine2.playTrick(data: data, state: s2, handIndex: 0, targetGlassId: targetId2, random: rng(0.9))
        XCTAssertEqual(tails.glasses.first(where: { $0.id == targetId2 })?.drinkAsset, E2GameData.drinkHellSpiritus)
    }

    /// TS: 呕吐之吻：醉意转移给梵，抽牌后手牌清空（rank0）
    func testPukeyKissTransfersAlcohol() {
        var s = battleAtTrick()
        var glasses = s.glasses
        glasses[0] = glassWith(0, asset: "DA_Drink_0020")
        s.glasses = glasses
        s.playerAlcohol = 0
        s.bartenderAlcohol = 0
        s.bartenderLimit = 99
        s = withHand(s, ["DA_SkillItemV2_0009"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertTrue(after.pendingTrick.pukeyKiss)
        var trickPhase = after
        trickPhase.phase = .selectTrickCard
        let sel = Engine2.passTrick(data: data, state: trickPhase, random: rng(0.5))
        var picked = sel
        if sel.phase == .selectGlass && sel.waitingOn == .player {
            picked = Engine2.selectGlass(data: data, state: sel, glassId: 0, random: rng(0.5))
        }
        XCTAssertEqual(picked.playerAlcohol, 0) // 玩家醉意转移
        XCTAssertGreaterThanOrEqual(picked.bartenderAlcohol, 5)
    }

    /// TS: 重置一饮：其余手牌被随机重铸
    func testResetDrinkRecastsHand() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0010", "DA_SkillItemV2_0001", "DA_SkillItemV2_0001"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(after.hand.count, 2)
        XCTAssertTrue(after.hand.allSatisfy { data.playerSkillByAsset[$0.asset]?.passive != true })
    }

    // MARK: - spec §4 · 被动卡 offset 与过期

    private func passiveSetup(_ cardAsset: String) -> E2EngineState {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 0
        s.bartenderLimit = 99
        s.bartenderGlassIds = [1]
        s.hand = [handCard(cardAsset, remainingTurns: 2)]
        return atPlayerPick(s)
    }

    /// TS: 恶魔之肝饮酒 offset -2：max 聚合路径下惰性（reverse §29 ✅🟡）
    /// reverse §29 行为修正 2026-12-13：未消耗杯效果链为 max 聚合（只增不减），
    /// 负向 offset 恒惰性 —— v2.1 的「总额叠加」实现（5-2=3）证伪。
    func testLiverOffsetNegative() {
        let s = passiveSetup("DA_SkillItemV2_0102")
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.playerAlcohol, 5) // max 聚合：3 < 5 不采纳（只增不减）
    }

    /// TS: 恶魔之肝饮酒 offset -2：串联路径下生效 5-2=3（drinkGlassesUseMaxAggregation=false）
    func testLiverOffsetNegativeChainPath() {
        let s = passiveSetup("DA_SkillItemV2_0102")
        var chainAsm = E2Assumptions.standard
        chainAsm.drinkGlassesUseMaxAggregation = false
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99), asm: chainAsm)
        XCTAssertEqual(after.playerAlcohol, 3) // 串联覆盖：5-2
    }

    /// TS: 烂醉 Lv.2 饮酒 offset +2
    func testDrunkardOffsetPositive() {
        let s = passiveSetup("DA_SkillItemV2_0202")
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.playerAlcohol, 7) // 5+2
    }

    /// TS: 被动卡饮酒后衰减 remainingTurns 2→1
    func testPassiveCardAges() {
        let s = passiveSetup("DA_SkillItemV2_0101")
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        let card = after.hand.first(where: { $0.asset == "DA_SkillItemV2_0101" })
        XCTAssertEqual(card?.remainingTurns, 1)
    }

    /// TS: 只喝水时被动 offset 不生效（水免疫单杯效果）
    func testWaterImmunitySkipsPassiveOffset() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: E2GameData.drinkWater), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 10
        s.bartenderLimit = 99
        s.bartenderGlassIds = [1]
        s.hand = [handCard("DA_SkillItemV2_0101", remainingTurns: 2)]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        // 水 -3（无肝 offset -1）→ 10-3=7
        XCTAssertEqual(after.playerAlcohol, 7)
    }

    // MARK: - spec §4/§5 · 用卡门槛与规则交互

    /// TS: requiredAlcohol：醉意不足不可用卡
    func testRequiredAlcoholGate() {
        var s = battleAtTrick()
        s.playerAlcohol = 0
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("醉意不足") ?? false)
    }

    /// TS: 脑雾规则：用卡醉意需求 +20
    func testBrainFogRaisesRequirement() {
        var s = battleAtTrick()
        s.playerAlcohol = 15
        var mods = E2RoundModifiers.empty()
        mods.brainFog = true
        mods.activeRules = ["DA_FamSkillItem_0009"]
        s.modifiers = mods
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("醉意不足") ?? false)
        s.playerAlcohol = 21
        XCTAssertNil(Engine2.trickUseError(data: data, state: s, handIndex: idx))
    }

    /// TS: 诡计税：硬币不足不可用卡，够则扣税（A17 占位 10/卡）
    /// reverse §4：诡计税递增制 —— 首卡免费（count=0），第二张税 ×1、第三张 ×2
    func testTrickTaxEscalating() {
        var s = battleAtTrick()
        s.playerAlcohol = 5
        s.coins = 20
        var mods = E2RoundModifiers.empty()
        mods.trickTax = true
        mods.activeRules = ["DA_FamSkillItem_0019"]
        s.modifiers = mods
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        // 第一张卡：count=0 → 税 0（未用卡不征税），0 硬币也不会被 0 税卡住
        var s0 = s
        s0.coins = 0
        XCTAssertNil(Engine2.trickUseError(data: data, state: s0, handIndex: idx))
        let targetId = s.glasses[0].id
        let after1 = Engine2.playTrick(data: data, state: s, handIndex: idx, targetGlassId: targetId, random: rng(0.5))
        XCTAssertEqual(after1.coins, 20) // 不扣税
        XCTAssertEqual(after1.trickUseCount, 1)

        // 第二张卡：count=1 → floor(1.0 × 1.0 × 1) = 1
        XCTAssertEqual(Engine2.trickUseCoinCost(state: after1), 1)
        if let idx2 = after1.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) {
            var s2 = after1
            s2.coins = 20
            let after2 = Engine2.playTrick(data: data, state: s2, handIndex: idx2, targetGlassId: targetId, random: rng(0.5))
            XCTAssertEqual(after2.coins, 19)
            XCTAssertEqual(after2.trickUseCount, 2)
            // 第三张：count=2 → 税 2 —— 递增差异
            XCTAssertEqual(Engine2.trickUseCoinCost(state: after2), 2)
        }
    }

    /// reverse §11 码8：诡计税付不起 → 不可用卡
    func testTrickTaxGate() {
        var s = battleAtTrick()
        s.playerAlcohol = 5
        s.coins = 0
        s.trickUseCount = 3 // 税 = floor(1×1×3) = 3 > 0 硬币
        var mods = E2RoundModifiers.empty()
        mods.trickTax = true
        mods.activeRules = ["DA_FamSkillItem_0019"]
        s.modifiers = mods
        guard let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" }) else { return XCTFail("缺查验卡") }
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("诡计税") ?? false)
        // 硬币够税则可用
        s.coins = 3
        XCTAssertNil(Engine2.trickUseError(data: data, state: s, handIndex: idx))
    }

    // MARK: - spec §5 · 女神规则修饰系统

    /// TS: 双倍：度数 ×2（compileModifiers + trunc 结算）
    func testDoubleRuleMultipliesAlcohol() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0001"])
        XCTAssertEqual(mods.magnitude, 2)
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 0
        s.bartenderLimit = 99
        s.modifiers = mods
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.playerAlcohol, 10) // trunc(5×2)
    }

    /// TS: 三倍：度数 ×3
    func testTripleRuleMagnitude() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0002"])
        XCTAssertEqual(mods.magnitude, 3)
    }

    /// TS: 恶魔谕令：梵喝酒降醉意
    func testDemonEdictReducesBartenderAlcohol() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0013"])
        XCTAssertTrue(mods.famDrinkReducesAlcohol)
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderAlcohol = 10
        s.bartenderLimit = 99
        s.modifiers = mods
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.bartenderAlcohol, 5) // 10-5
    }

    /// TS: 末日决战：候选池只剩水/地狱生命之水
    func testArmageddonPool() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0011"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertEqual(pool.map { $0.asset }.sorted(), [E2GameData.drinkWater, E2GameData.drinkHellSpiritus].sorted())
    }

    /// TS: 殊死一搏：候选池只留 ≥5 度
    func testSuddenDeathPool() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0008"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertTrue(pool.allSatisfy { $0.alcohol >= 5 })
        XCTAssertFalse(pool.contains(where: { $0.asset == "DA_Drink_0010" }))
    }

    /// TS: 终杯宣告：未超醉（上限+10）则恢复上限-6，超醉才倒
    func testOverkillOnlyFinish() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0014"])
        XCTAssertTrue(mods.overkillOnlyFinish)
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.bartenderAlcohol = 8
        s.bartenderLimit = 6
        s.modifiers = mods
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        // 梵 8+5=13 ≥ 6 但 < 16 → 恢复 6-6=0，不倒
        XCTAssertNotEqual(after.winner, .player)
        XCTAssertEqual(after.bartenderAlcohol, 0)

        // 超醉：12+5=17 ≥ 16 → 倒
        var s2 = battleAtSelect()
        s2.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s2.bartenderAlcohol = 12
        s2.bartenderLimit = 6
        s2.modifiers = mods
        s2.bartenderGlassIds = [1]
        s2 = atPlayerPick(s2)
        let after2 = Engine2.selectGlass(data: data, state: s2, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after2.winner, .player)
    }

    /// TS: 酒后水规则：候选池混入水
    func testChaserRuleAddsWater() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0003"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertTrue(pool.contains(where: { $0.asset == E2GameData.drinkWater }))
    }

    // MARK: - spec §7 · 经济与胜利奖励

    /// reverse §2：胜利硬币 = floor(coinMult × (双方醉意和 + min(5, X)))，A16 证伪
    func testVictoryRewardReversed() {
        var s = Engine2.newBattle(data: data, levelIndex: 2, roundIndex: 1, random: rng(0.5))
        // 双方醉意 0 + X 兜底 5（×coinMult 1.0）→ 5 —— 不再是 40+lv15+rd10（那会得 80）
        XCTAssertEqual(Engine2.victoryReward(state: s), 5)
        s.playerAlcohol = 10
        s.bartenderAlcohol = 7
        XCTAssertEqual(Engine2.victoryReward(state: s), 22)
    }

    /// TS: BustBartender：梵爆杯胜利 + 奖励入账 → continueOrLeave
    func testBustBartenderVictoryReward() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 0
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.coins = 0
        s.tpTrack = 0
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let coinsBefore = s.coins
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.phase, .continueOrLeave)
        XCTAssertEqual(after.winner, .player)
        // reverse §2 醉意取结算后值：玩家 +1（0010 一杯）=1，梵 2+5=7 → floor(1×(1+7+5)) = 13
        XCTAssertEqual(after.coins, coinsBefore + 13)
    }

    /// TS: BustPlayer：玩家爆杯失败 gameOver + T_ENDING_010
    func testBustPlayerGameOver() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0020"), glassWith(1, asset: "DA_Drink_0010"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 10
        s.bartenderAlcohol = 0
        s.bartenderLimit = 99
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.phase, .gameOver)
        XCTAssertEqual(after.winner, .goddess)
        XCTAssertTrue(after.unlockedEndings.contains("T_ENDING_010"))
        XCTAssertTrue(after.lastBattleLost)
    }

    // MARK: - spec §6 · 灵魂系统

    private let blessSoul = "DA_Soul_Common_Blessed01"

    /// TS: 契约价扣硬币 + AcquireEffect 发放钥匙
    func testContractSoulGrantsKeyItems() {
        guard let goldSoul = data.soulByAsset["DA_Soul_Special_Gold01"] else { return XCTFail("缺金灵魂数据") }
        var s = battleAtTrick()
        s.phase = .soulBar
        s.coins = 500
        s.soulOffers = ["DA_Soul_Special_Gold01", blessSoul]
        let after = Engine2.contractSoul(data: data, state: s, soulAsset: "DA_Soul_Special_Gold01")
        XCTAssertEqual(after.coins, 500 - goldSoul.requiredCoin)
        XCTAssertTrue(after.keyItems.contains("DA_KeyItem_Gold"))
        XCTAssertTrue(after.ownedSouls.contains("DA_Soul_Special_Gold01"))
    }

    /// TS: PassiveEffect：HandLimitBonus 加法叠加（A14）
    func testHandLimitBonusAdditive() {
        var s = battleAtTrick()
        XCTAssertEqual(Engine2.handLimit(data: data, state: s), 2) // reverse §10：等级表 L1=2
        s.ownedSouls = ["DA_Soul_Special_Gold01"]
        XCTAssertEqual(Engine2.handLimit(data: data, state: s), 3)
    }

    /// TS: PassiveEffect：AlcoholMaxBonus 抬升醉意上限
    func testAlcoholMaxBonusLiftsLimit() {
        var soulAsset = "DA_Soul_Common_Drunkard01"
        for soul in data.souls where soul.passiveEffect.alcoholMaxBonus != nil {
            soulAsset = soul.asset
            break
        }
        var s = battleAtTrick()
        s.ownedSouls = [soulAsset]
        XCTAssertGreaterThan(Engine2.playerLimit(data: data, state: s), 14)
    }

    /// TS: NextRoundEffect：RequiredAlcoholOffset -3 降低用卡门槛（仅下一轮）
    func testRequiredAlcoholOffsetLowersGate() {
        var s = battleAtTrick()
        s.phase = .soulBar
        s.coins = 500
        s.soulOffers = [blessSoul]
        let contracted = Engine2.contractSoul(data: data, state: s, soulAsset: blessSoul)
        var check = contracted
        check.phase = .selectTrickCard
        check.playerAlcohol = 7
        check = withHand(check, ["DA_SkillItemV2_0004"])
        XCTAssertNil(Engine2.trickUseError(data: data, state: check, handIndex: 0))
        check.nextRoundBuffs.requiredAlcoholOffset = 0
        XCTAssertTrue(Engine2.trickUseError(data: data, state: check, handIndex: 0)?.contains("醉意不足") ?? false)
    }

    /// TS: NextRoundEffect 在 startRound 后清空
    func testNextRoundBuffsClearedAfterStartRound() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        s.proposedRules = []
        s.nextRoundBuffs.requiredAlcoholOffset = -3
        let after = Engine2.acceptRuleProposal(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.nextRoundBuffs.requiredAlcoholOffset, 0)
        XCTAssertEqual(after.phase, .playDrinkToBoard)
    }

    /// TS: 离开酒吧：进入灵魂酒吧出现 3 候选（A15）
    func testSoulBarOffersThreeCandidates() {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.playerAlcohol = 0
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.coins = 200
        s.tpTrack = 0
        s.bartenderGlassIds = [1]
        s = atPlayerPick(s)
        let won = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        // spec §6.5：默认路径下离开酒吧进入探索（见 E2SearchTests）；此处验证灵魂酒吧降级路径
        var legacyAsm = E2Assumptions()
        legacyAsm.searchModeEnabled = false
        let left = Engine2.chooseLeave(data: data, state: won, random: rng(0.5), asm: legacyAsm)
        XCTAssertEqual(left.phase, .soulBar)
        XCTAssertEqual(left.soulOffers.count, 3)
    }

    // MARK: - spec §2 · 回合循环集成

    /// TS: 完整一回合：3 杯上桌 → accept → 出卡/pass → ping-pong 选杯 → Cheer → 规则提案
    func testFullRoundIntegration() {
        var s = Engine2.newBattle(data: data, random: rng(0.99)) // 玩家先手
        XCTAssertEqual(s.phase, .playDrinkToBoard)
        XCTAssertEqual(s.glasses.count, 3)
        s = Engine2.acceptBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.phase, .selectTrickCard)
        s = Engine2.passTrick(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.phase, .selectGlass)
        var guardCount = 0
        while s.phase == .selectGlass && s.waitingOn == .player && guardCount < 5 {
            guard let target = s.glasses.first(where: {
                !$0.consumed && !s.playerGlassIds.contains($0.id) && !s.bartenderGlassIds.contains($0.id)
            }) else { break }
            s = Engine2.selectGlass(data: data, state: s, glassId: target.id, random: rng(0.5))
            guardCount += 1
        }
        XCTAssertTrue([E2Phase.ruleProposal, .discardMode, .gameOver, .continueOrLeave, .tpCardChoice].contains(s.phase))
    }

    /// TS: 双杯双饮全流程：选两杯才锁定
    func testDoubleDrinkFullFlow() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0002"])
        s = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(s.phase, .selectGlass)
        if s.waitingOn == .player, let g0 = s.glasses.first(where: { !$0.consumed && !s.bartenderGlassIds.contains($0.id) }) {
            s = Engine2.selectGlass(data: data, state: s, glassId: g0.id, random: rng(0.5))
        }
        var guardCount = 0
        while s.phase == .selectGlass && s.waitingOn == .player && guardCount < 5 {
            guard let target = s.glasses.first(where: {
                !$0.consumed && !s.playerGlassIds.contains($0.id) && !s.bartenderGlassIds.contains($0.id)
            }) else { break }
            s = Engine2.selectGlass(data: data, state: s, glassId: target.id, random: rng(0.5))
            guardCount += 1
        }
        XCTAssertEqual(s.playerGlassIds.count, 2)
        XCTAssertNotEqual(s.phase, .selectGlass)
    }

    /// TS: 通关流程：离开灵魂酒吧后推进关卡（晋级钥匙检查）
    func testLevelAdvanceKeyCheck() {
        var s = Engine2.newBattle(data: data, roundIndex: 2, random: rng(0.5))
        s.phase = .soulBar
        s.soulOffers = []
        s.keyItems = ["DA_KeyItem_Silver"]
        s.levelWinCount = 0
        let after = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.levelIndex, 0) // 金匙不足 → 重战
        var s2 = s
        s2.keyItems = ["DA_KeyItem_Silver", "DA_KeyItem_Gold"]
        let after2 = Engine2.leaveSoulBar(data: data, state: s2, random: rng(0.5))
        XCTAssertEqual(after2.levelIndex, 1)
        XCTAssertEqual(after2.roundIndex, 0)
        XCTAssertEqual(after2.glasses.count, 3)
    }

    /// 重掷后 accept 全流程不崩溃且费用递增（超出免费次数后线性扣费）
    func testRerollThenAcceptFlow() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        // reverse §3：费用按执行前 rerollCount 计 —— count=10 仍免费，count=11 费 20、count=12 费 40
        s.coins = 100
        s.rerollCount = 10
        s = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.rerollCount, 11)
        XCTAssertEqual(s.coins, 100) // count 10 免费
        s = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.coins, 100 - 20) // count 11 费 20
        s = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.coins, 100 - 20 - 40) // count 12 费 40
        s = Engine2.acceptBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(s.phase, .selectTrickCard)
    }

    // MARK: - 数据已证实 · 钥匙没收与归还（KeyItemsLostOnLevelStart / KeyItemsReturnedOnWin）

    /// 构造一场可直接爆梵获胜的选杯状态（mirror of TS winnableAtLevel）
    private func winnableAtLevel(_ levelIndex: Int, roundIndex: Int,
                                 keyItems: [String], confiscatedKeys: [String], levelWinCount: Int) -> E2EngineState {
        var s = battleAtSelect()
        s.glasses = [glassWith(0, asset: "DA_Drink_0010"), glassWith(1, asset: "DA_Drink_0020"), glassWith(2, asset: "DA_Drink_0010")]
        s.levelIndex = levelIndex
        s.roundIndex = roundIndex
        s.playerAlcohol = 0
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.tpTrack = 0
        s.bartenderGlassIds = [1]
        s.keyItems = keyItems
        s.confiscatedKeys = confiscatedKeys
        s.levelWinCount = levelWinCount
        return atPlayerPick(s)
    }

    /// TS: L3 数据已提取：没收 Silver+Gold，3 胜归还
    func testLevel3KeyItemDataExtracted() {
        let l3 = data.levels[2]
        XCTAssertEqual(l3.keyItemsLostOnLevelStart, ["DA_KeyItem_Silver", "DA_KeyItem_Gold"])
        XCTAssertEqual(l3.keyItemsReturnedOnWin.count, 1)
        XCTAssertEqual(l3.keyItemsReturnedOnWin[0].levelWinCount, 3)
        XCTAssertEqual(l3.keyItemsReturnedOnWin[0].keyItems, ["DA_KeyItem_Silver", "DA_KeyItem_Gold"])
    }

    /// TS: 晋级进 L3 首场：银金钥匙被没收并记录日志
    func testLevel3EntryConfiscatesKeys() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, roundIndex: 2, random: rng(0.5))
        s.phase = .soulBar
        s.soulOffers = []
        s.keyItems = ["DA_KeyItem_Silver", "DA_KeyItem_Gold", "DA_KeyItem_GoddessFragment"]
        s.levelWinCount = 3 // L3 晋级门槛 RequiredLevelWinCount=3
        let after = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.levelIndex, 2) // 进入 L3
        XCTAssertEqual(after.keyItems, ["DA_KeyItem_GoddessFragment"]) // 银金被没收，女神碎片保留
        XCTAssertEqual(after.confiscatedKeys, ["DA_KeyItem_Silver", "DA_KeyItem_Gold"])
        XCTAssertTrue(after.log.contains { $0.contains("钥匙被没收") })
    }

    /// TS: 晋级后 levelWinCount 归零（本关胜场门槛语义）
    func testLevelAdvanceResetsWinCount() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, roundIndex: 2, random: rng(0.5))
        s.phase = .soulBar
        s.soulOffers = []
        s.keyItems = ["DA_KeyItem_Silver", "DA_KeyItem_Gold", "DA_KeyItem_GoddessFragment"]
        s.levelWinCount = 3
        let after = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.levelIndex, 2)
        XCTAssertEqual(after.levelWinCount, 0)
    }

    /// TS: 同关下一轮不收钥匙也不清零胜场
    func testSameLevelNextRoundKeepsKeysAndWinCount() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, random: rng(0.5))
        s.phase = .soulBar
        s.soulOffers = []
        s.keyItems = ["DA_KeyItem_Gold"]
        s.levelWinCount = 2
        let after = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.levelIndex, 1)
        XCTAssertEqual(after.levelWinCount, 2)
        XCTAssertEqual(after.keyItems, ["DA_KeyItem_Gold"])
    }

    /// TS: L3 胜利 3 场后归还没收的钥匙
    func testLevel3ThirdWinReturnsKeys() {
        let s = winnableAtLevel(2, roundIndex: 0,
                                keyItems: ["DA_KeyItem_GoddessFragment"],
                                confiscatedKeys: ["DA_KeyItem_Silver", "DA_KeyItem_Gold"],
                                levelWinCount: 2) // 本场胜 → 3
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.winner, .player)
        XCTAssertEqual(after.levelWinCount, 3)
        XCTAssertTrue(after.keyItems.contains("DA_KeyItem_Silver"))
        XCTAssertTrue(after.keyItems.contains("DA_KeyItem_Gold"))
        XCTAssertEqual(after.confiscatedKeys, [])
        XCTAssertTrue(after.log.contains { $0.contains("钥匙归还") })
    }

    /// TS: 胜场未达标不归还
    func testKeysNotReturnedBelowThreshold() {
        let s = winnableAtLevel(2, roundIndex: 0,
                                keyItems: ["DA_KeyItem_GoddessFragment"],
                                confiscatedKeys: ["DA_KeyItem_Silver", "DA_KeyItem_Gold"],
                                levelWinCount: 1) // 本场胜 → 2 < 3
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.levelWinCount, 2)
        XCTAssertFalse(after.keyItems.contains("DA_KeyItem_Silver"))
        XCTAssertEqual(after.confiscatedKeys, ["DA_KeyItem_Silver", "DA_KeyItem_Gold"])
    }

    /// TS: 从未被没收（从未拥有）的钥匙不凭空发放
    func testKeysNeverConfiscatedNotGranted() {
        let s = winnableAtLevel(2, roundIndex: 0,
                                keyItems: [],
                                confiscatedKeys: [], // 没有任何没收记录
                                levelWinCount: 2)
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.99))
        XCTAssertEqual(after.levelWinCount, 3)
        XCTAssertFalse(after.keyItems.contains("DA_KeyItem_Silver"))
        XCTAssertFalse(after.keyItems.contains("DA_KeyItem_Gold"))
        XCTAssertFalse(after.log.contains { $0.contains("钥匙归还") })
    }

    /// TS: rerollCostBaseOverride 覆盖关卡级 base（L5 round11+ 为 60，round1-10 用 50）
    func testRerollCostBaseOverrideSemantics() {
        // round 10（index 9）无覆写 → 关卡 base 50
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 9, random: rng(0.5))), 50)
        // round 11（index 10）覆写 60 → 覆盖关卡级
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 10, random: rng(0.5))), 60)
        // 0 表示用默认值（不视为覆写）
        XCTAssertEqual(Engine2.rerollCostBase(data: data, state: Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 0, random: rng(0.5))), 50)
    }
    // MARK: - 2026-12-12 结局分流系统（CS 脚本实证链 —— 对照 TS engine.test.ts）

    func testHellgateDoorEndings() {
        var s = Engine2.newBattle(data: data, levelIndex: 2, roundIndex: 2, random: rng(0.5))
        s.phase = .exploring
        s.hellgateChoicePending = true
        let door = Engine2.hellgateChoice(data: data, state: s, choice: .door, random: rng(0.5))
        XCTAssertEqual(door.phase, .gameOver)
        XCTAssertTrue(door.unlockedEndings.contains("T_ENDING_020"))
        XCTAssertFalse(door.unlockedEndings.contains("T_ENDING_030"))
        // 集齐诅咒之魂Ⅰ~Ⅲ → END_030 COCYTUS 分流（END02 IF HasEscapeSpecialSoul 实证）
        var cursed = s
        cursed.ownedSouls = ["DA_Soul_Unique_Ice01", "DA_Soul_Unique_Ice02", "DA_Soul_Unique_Ice03"]
        let door2 = Engine2.hellgateChoice(data: data, state: cursed, choice: .door, random: rng(0.5))
        XCTAssertTrue(door2.unlockedEndings.contains("T_ENDING_030"))
        XCTAssertFalse(door2.unlockedEndings.contains("T_ENDING_020"))
    }

    func testHellgateCloseHellGating() {
        var s = Engine2.newBattle(data: data, levelIndex: 2, roundIndex: 2, random: rng(0.5))
        s.phase = .exploring
        s.hellgateChoicePending = true
        // 无碎片且未见 END_020 不可选（PAF-766 实证）→ 待决保持
        let denied = Engine2.hellgateChoice(data: data, state: s, choice: .closeHell, random: rng(0.5))
        XCTAssertFalse(denied.hellRecallPending)
        XCTAssertTrue(denied.hellgateChoicePending)
        var withFrag = s
        withFrag.keyItems = ["DA_KeyItem_GoddessFragment"]
        let ok = Engine2.hellgateChoice(data: data, state: withFrag, choice: .closeHell, random: rng(0.5))
        XCTAssertTrue(ok.hellRecallPending)
        XCTAssertFalse(ok.hellgateChoicePending)
    }

    func testHellRecallBranches() {
        var s = Engine2.newBattle(data: data, levelIndex: 2, roundIndex: 2, random: rng(0.5))
        s.hellRecallPending = true
        s.levelWinCount = 3
        // 无碎片 → END_070（END08 实证：灵魂没承受）
        let noFrag = Engine2.hellRecallChoice(data: data, state: s, choice: .proceed, random: rng(0.5))
        XCTAssertEqual(noFrag.phase, .gameOver)
        XCTAssertTrue(noFrag.unlockedEndings.contains("T_ENDING_070"))
        // 有碎片 + endNow → 同样 END_070（EVE_220 二择实证）
        var withFrag = s
        withFrag.keyItems = ["DA_KeyItem_GoddessFragment"]
        let endNow = Engine2.hellRecallChoice(data: data, state: withFrag, choice: .endNow, random: rng(0.5))
        XCTAssertTrue(endNow.unlockedEndings.contains("T_ENDING_070"))
        // proceed → LEVEL4
        let proceed = Engine2.hellRecallChoice(data: data, state: withFrag, choice: .proceed, random: rng(0.5))
        XCTAssertEqual(proceed.levelIndex, 3)
        XCTAssertEqual(proceed.phase, .playDrinkToBoard)
        XCTAssertFalse(proceed.hellRecallPending)
    }

    func testFateChoiceEndings() {
        var s = Engine2.newBattle(data: data, levelIndex: 3, roundIndex: 2, random: rng(0.5))
        s.fateChoicePending = true
        let seal = Engine2.fateChoice(data: data, state: s, choice: .seal)
        XCTAssertTrue(seal.unlockedEndings.contains("T_ENDING_080"))
        let cont = Engine2.fateChoice(data: data, state: s, choice: .continueHell)
        XCTAssertTrue(cont.unlockedEndings.contains("T_ENDING_090"))
        XCTAssertEqual(cont.phase, .gameOver)
        // 非待决状态无效
        var idle = s
        idle.fateChoicePending = false
        let noop = Engine2.fateChoice(data: data, state: idle, choice: .seal)
        XCTAssertFalse(noop.unlockedEndings.contains("T_ENDING_080"))
    }

    func testCooldownSelfDestruct() {
        // END06 实证：冷静 1 场 3 次 → END_050
        var s = battleAtTrick()
        s = withHand(s, ["DA_SkillItemV2_0003", "DA_SkillItemV2_0003", "DA_SkillItemV2_0003"])
        s.playerAlcohol = 40
        let p1 = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(p1.cooldownUseCount, 1)
        XCTAssertNotEqual(p1.phase, .gameOver)
        var s2 = p1
        s2.hand.append(E2HandCard(asset: "DA_SkillItemV2_0003", remainingTurns: nil, faceDown: false))
        let p2 = Engine2.playTrick(data: data, state: s2, handIndex: s2.hand.count - 1, random: rng(0.5))
        XCTAssertEqual(p2.cooldownUseCount, 2)
        var s3 = p2
        s3.hand.append(E2HandCard(asset: "DA_SkillItemV2_0003", remainingTurns: nil, faceDown: false))
        let p3 = Engine2.playTrick(data: data, state: s3, handIndex: s3.hand.count - 1, random: rng(0.5))
        XCTAssertEqual(p3.cooldownUseCount, 3)
        XCTAssertEqual(p3.phase, .gameOver)
        XCTAssertTrue(p3.unlockedEndings.contains("T_ENDING_050"))
    }

    func testCooldownCountResetsPerBattle() {
        var s = Engine2.newBattle(data: data, random: rng(0.99))
        s.cooldownUseCount = 2
        s.phase = .continueOrLeave
        let next = Engine2.chooseContinue(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(next.cooldownUseCount, 0)
    }

    func testL5NinetyNineStreakVictory() {
        // L5 第 99 胜 → END_100 A TOAST TO HELL（CS_EVENT_CHALLENGE_100 实证）
        var s = Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 98, random: rng(0.5))
        s.phase = .soulBar
        s.levelWinCount = 99
        let next = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(next.phase, .victory)
        XCTAssertTrue(next.unlockedEndings.contains("T_ENDING_100"))
    }

    func testOverkillWinCounted() {
        // L3+ 梵醉意 ≥ 上限+10 爆杯 → overkillWins +1（EVE_080 依据）
        var s = battleAtSelect()
        s.levelIndex = 2
        s.bartenderLimit = 5
        s.bartenderAlcohol = 12
        s.glasses = [glassWith(0, asset: "DA_Drink_0040"), glassWith(1, asset: "DA_Drink_0040"), glassWith(2, asset: "DA_Drink_0040")]
        s.bartenderGlassIds = [0]
        s.waitingOn = .player
        s.playerGlassIds = []
        let after = Engine2.selectGlass(data: data, state: s, glassId: 1, random: rng(0.99))
        XCTAssertEqual(after.winner, .player)
        XCTAssertEqual(after.searchMeta.overkillWins, 1)
    }

}
