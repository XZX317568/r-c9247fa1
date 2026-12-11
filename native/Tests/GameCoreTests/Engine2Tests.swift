//
//  Engine2Tests.swift
//  GameCore2 — 1:1 parity port of key scenarios from src/engine2/engine.test.ts.
//
//  RNG injection mirrors the TS tests: constant-value closures play the role
//  of `rng(v)` and `seq` cycles through scripted values.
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

    // MARK: - Test fixtures（mirror of TS glassWith / battleAtTrick / withHand）

    /// 生成一杯指定酒
    private func glassWith(_ id: Int, asset: String, extraAlcohol: Double? = nil) -> E2Glass {
        let def = data.drinkByAsset[asset]!
        return E2Glass(
            id: id,
            drinkAsset: asset,
            alcohol: extraAlcohol ?? def.alcohol,
            baseAlcohol: def.alcohol,
            revealed: false,
            consumed: false,
            attachedSkill: nil,
            specialSkill: def.additionalSpecialSkill
        )
    }

    /// 进入 selectTrickCard 阶段的对局（玩家先手：random 高位 → 非梵先手）
    private func battleAtTrick(_ rnd: E2Random? = nil) -> E2EngineState {
        let base = Engine2.newBattle(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal, random: rng(0.5))
        return Engine2.acceptBoard(data: data, state: base, random: rnd ?? rng(0.9))
    }

    /// 给手牌塞卡（替换全部手牌）
    private func withHand(_ state: E2EngineState, _ assets: [String]) -> E2EngineState {
        var next = state
        next.hand = assets.map { E2HandCard(asset: $0, remainingTurns: nil, faceDown: false) }
        return next
    }

    // MARK: - 数据加载与宏观结构（spec §1）

    // TS: '语义目录数据齐全：18 技能 / 12 酒 / 19+ 规则 / 54 灵魂'
    func testCatalogDataComplete() {
        XCTAssertEqual(data.playerSkillByAsset.count, 18)
        XCTAssertEqual(data.drinkByAsset.count, 12)
        XCTAssertEqual(data.soulByAsset.count, 54)
    }

    // TS: '困难模式女神上限 ×1.5（数据已证实）'
    func testHardModeBartenderLimit() {
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal), 6)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 0, difficulty: .hard), 9)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 0, roundIndex: 2, difficulty: .normal), 18)
        XCTAssertEqual(Engine2.computeBartenderLimit(data: data, levelIndex: 3, roundIndex: 2, difficulty: .normal), 168)
    }

    // MARK: - spec §3 发杯构成、模板权重与转换规则

    // TS: '发杯恰好 6 杯（6 杯制桌面）'
    func testDealTableSixGlasses() {
        let glasses = Engine2.dealTable(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                        mods: .empty(), random: rng(0.5))
        XCTAssertEqual(glasses.count, 6)
        XCTAssertTrue(glasses.allSatisfy { !$0.consumed })
    }

    // TS: '模板加权：高随机值倾向强杯多的模板（A7）'
    func testTemplateWeightingHighRoll() {
        let glasses = Engine2.dealTable(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                        mods: .empty(), random: rng(0.999))
        let strongCount = glasses.filter {
            (data.drinkByAsset[$0.drinkAsset]?.alcohol ?? 0) > E2Assumptions.standard.weakAlcoholThreshold
        }.count
        XCTAssertGreaterThanOrEqual(strongCount, 4)
    }

    // TS: '转换规则：目标未解锁时地狱生命之水 100% 转换不生效（requireTargetUnlocked）'
    func testTransformRequiresUnlockedTarget() {
        let glasses = Engine2.dealTable(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"],
                                        mods: .empty(), random: rng(0.5))
        XCTAssertTrue(glasses.allSatisfy {
            $0.drinkAsset != E2GameData.drinkWater && $0.drinkAsset != E2GameData.drinkHellSpiritus
        })
    }

    // TS: '转换规则：解锁水后低随机触发 30% 转换（Rate30）'
    func testTransformToWaterWhenUnlocked() {
        let glasses = Engine2.dealTable(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020", E2GameData.drinkWater],
                                        mods: .empty(), random: rng(0.1))
        XCTAssertTrue(glasses.contains { $0.drinkAsset == E2GameData.drinkWater })
    }

    // TS: '阿斯塔龙舌兰 drawOnlyByTransform 不进普通候选池'
    func testAstaquilaNotInNormalPool() {
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020", "DA_Drink_0120"], mods: .empty())
        XCTAssertFalse(pool.contains { $0.asset == "DA_Drink_0120" })
    }

    // MARK: - spec §4 (A9) rank 阈值判定

    // TS: '双杯双饮阈值 [2,14,26,38]：醉意跨阈值升 rank'
    func testDoubleDrinkRankThresholds() {
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 0, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 2, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 14, playerLimit: 40), 1)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 26, playerLimit: 40), 2)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0002", playerAlcohol: 38, playerLimit: 60), 3)
    }

    // TS: '呕吐之舌 OffsetFromAlcoholMax 模式：醉意 ≥ 上限+负偏移'
    func testPukeyKissOffsetFromAlcoholMax() {
        // 阈值 [-4,-3,-2,-1] → 上限14时 [10,11,12,13]
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 9, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 10, playerLimit: 14), 0)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 11, playerLimit: 14), 1)
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0009", playerAlcohol: 13, playerLimit: 14), 3)
    }

    // TS: '灵魂 RankUpTo 抬升 rank 下限'
    func testSoulRankUpRaisesFloor() {
        XCTAssertEqual(Engine2.skillRank(data: data, skillAsset: "DA_SkillItemV2_0001", playerAlcohol: 0,
                                         playerLimit: 14, rankUps: ["DA_SkillItemV2_0001": 2]), 2)
    }

    // MARK: - spec §4 主动卡真实语义

    // TS: '查验：揭示目标杯，rank0 无额外揭示'
    func testCheckRevealsTargetOnlyAtRank0() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" })
        XCTAssertNotNil(idx)
        let targetId = s.glasses.first(where: { !$0.consumed })!.id
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx!, targetGlassId: targetId, random: rng(0.99))
        XCTAssertTrue(after.glasses.first(where: { $0.id == targetId })?.revealed == true)
        // rank0（醉意2 < 13）：无额外揭示
        XCTAssertEqual(after.glasses.filter { $0.revealed }.count, 1)
    }

    // TS: '查验 rank3：90% 概率额外随机揭示一杯'
    func testCheckRank3ExtraReveal() {
        var s = battleAtTrick()
        s.playerAlcohol = 40
        s.playerLimitBase = 60
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" })!
        let targetId = s.glasses[0].id
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx, targetGlassId: targetId, random: seq([0.5, 0.5]))
        XCTAssertGreaterThanOrEqual(after.glasses.filter { $0.revealed }.count, 2)
    }

    // TS: '双杯双饮：标记选两杯 + 强制进入选杯（bForceMoveToSelectGlass）'
    func testDoubleDrinkFlagsAndPhase() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0002" })!
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx, random: rng(0.5))
        XCTAssertTrue(after.pendingTrick.doubleDrink)
        XCTAssertEqual(after.phase, .selectGlassPlayer)
    }

    // TS: '冷静：醉意 -8、上限 -3（rank0）'
    func testCalmDownEffect() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0003"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(after.playerAlcohol, 2)
        XCTAssertEqual(after.playerLimitBase, 14 - 3)
    }

    // TS: '恶魔的祝福 rank0：选杯度数 ×2；rank3 ×5'
    func testDevilBlessingMultiply() {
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

    // TS: '错乱之钟 rank3（100% 成功）：梵被迫喝两杯'
    func testMadnessBellRank3Success() {
        var s = battleAtTrick()
        s.playerAlcohol = 50
        s.playerLimitBase = 60
        s = withHand(s, ["DA_SkillItemV2_0005"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertTrue(after.pendingTrick.madnessBell)
        XCTAssertEqual(after.bartenderGlassIds.count, 2)
    }

    // TS: '错乱之钟 rank0（50%）：random 高位时失败'
    func testMadnessBellRank0FailsOnHighRoll() {
        var s = battleAtTrick()
        s.playerAlcohol = 10
        s = withHand(s, ["DA_SkillItemV2_0005"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.9))
        XCTAssertFalse(after.pendingTrick.madnessBell)
    }

    // TS: '碎杯破局：砸碎一杯并跳过玩家选杯，Cheer 时玩家不喝'
    func testShatterSkipsPlayerDrink() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0006"])
        let targetId = s.glasses[0].id
        let before = s.playerAlcohol
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: targetId, random: rng(0.5))
        XCTAssertTrue(after.glasses.first(where: { $0.id == targetId })?.consumed == true)
        XCTAssertTrue(after.pendingTrick.skipPlayerSelect)
        // 直接确认跳过 → Cheer 后玩家醉意不变
        let nextId = after.glasses.first(where: { !$0.consumed })!.id
        let settled = Engine2.selectGlass(data: data, state: after, glassId: nextId, random: rng(0.9))
        XCTAssertEqual(settled.playerAlcohol, before)
    }

    // TS: '兴奋剂：获得恶魔之肝被动卡（2 回合消失标记）'
    func testStimulantGrantsLiver() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0007"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        let liver = after.hand.first(where: { $0.asset == "DA_SkillItemV2_0101" })
        XCTAssertNotNil(liver)
        XCTAssertEqual(liver?.remainingTurns, 2)
    }

    // TS: '天堂地狱：正面变水 / 反面变地狱生命之水'
    func testHeavenHellCoinFlip() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0008"])
        let targetId = s.glasses[0].id
        let heads = Engine2.playTrick(data: data, state: s, handIndex: 0, targetGlassId: targetId, random: rng(0.1)) // <0.5 正面
        XCTAssertEqual(heads.glasses.first(where: { $0.id == targetId })?.drinkAsset, E2GameData.drinkWater)

        var s2 = battleAtTrick()
        s2.playerAlcohol = 2
        s2 = withHand(s2, ["DA_SkillItemV2_0008"])
        let targetId2 = s2.glasses[0].id
        let tails = Engine2.playTrick(data: data, state: s2, handIndex: 0, targetGlassId: targetId2, random: rng(0.9))
        XCTAssertEqual(tails.glasses.first(where: { $0.id == targetId2 })?.drinkAsset, E2GameData.drinkHellSpiritus)
    }

    // TS: '呕吐之吻：本回合醉意增量转移给梵，抽牌后手牌清空（rank0）'
    func testPukeyKissTransfersAlcohol() {
        var s = battleAtTrick()
        // 桌面第一杯换成强酒确保正增量
        let glasses = s.glasses.enumerated().map { (i, g) in i == 0 ? glassWith(0, asset: "DA_Drink_0020") : g }
        s.glasses = glasses
        s.playerAlcohol = 0
        s = withHand(s, ["DA_SkillItemV2_0009"])
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertTrue(after.pendingTrick.pukeyKiss)
        let picked = Engine2.selectGlass(data: data, state: after, glassId: 0, random: rng(0.9))
        // Cheer 已结算：玩家醉意不增，梵吃了自己的 + 玩家转移的
        XCTAssertEqual(picked.playerAlcohol, 0)
        XCTAssertGreaterThanOrEqual(picked.bartenderAlcohol, 5)
    }

    // TS: '重置一饮：其余手牌被随机重铸'
    func testResetRecastsHand() {
        var s = battleAtTrick()
        s.playerAlcohol = 2
        s = withHand(s, ["DA_SkillItemV2_0010", "DA_SkillItemV2_0001", "DA_SkillItemV2_0001"])
        let before = s.hand.dropFirst().count
        let after = Engine2.playTrick(data: data, state: s, handIndex: 0, random: rng(0.5))
        XCTAssertEqual(after.hand.count, before) // 重置一饮自身消耗，剩余卡数不变
        XCTAssertTrue(after.hand.allSatisfy { data.playerSkillByAsset[$0.asset]?.passive != true })
    }

    // MARK: - spec §4 被动卡 offset 与过期

    // TS: '恶魔之肝饮酒 offset -2 且水免疫单杯效果时不生效'
    func testLiverOffsetApplied() {
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, g) in i == 0 ? glassWith(0, asset: "DA_Drink_0020") : g }
        s.glasses = glasses
        s.playerAlcohol = 0
        s.phase = .selectGlassPlayer
        s.hand = [E2HandCard(asset: "DA_SkillItemV2_0102", remainingTurns: 2, faceDown: false)]
        let picked = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        // 地狱龙舌兰 +5，肝 Lv2 offset -2 → 净 +3
        XCTAssertEqual(picked.playerAlcohol, 3)
    }

    // TS: '被动卡 2 回合后消失（AutoRemoveRemainTurn=2 数据）'
    func testPassiveCardDecay() {
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, g) in i == 0 ? glassWith(0, asset: "DA_Drink_0020") : g }
        s.glasses = glasses
        s.phase = .selectGlassPlayer
        s.hand = [E2HandCard(asset: "DA_SkillItemV2_0101", remainingTurns: 2, faceDown: false)]
        let once = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        let card1 = once.hand.first(where: { $0.asset == "DA_SkillItemV2_0101" })
        XCTAssertEqual(card1?.remainingTurns, 1) // 第一次饮酒后衰减为 1
    }

    // TS: '烂醉 Lv.2 饮酒 offset +2'
    func testDrunkardOffsetPlus() {
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, g) in i == 0 ? glassWith(0, asset: "DA_Drink_0020") : g }
        s.glasses = glasses
        s.playerAlcohol = 0
        s.phase = .selectGlassPlayer
        s.hand = [E2HandCard(asset: "DA_SkillItemV2_0202", remainingTurns: 2, faceDown: false)]
        let picked = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(picked.playerAlcohol, 7) // 5+2
    }

    // MARK: - spec §4 用卡门槛与规则交互

    // TS: 'requiredAlcohol：醉意不足不可用卡'
    func testRequiredAlcoholBlocksUse() {
        var s = battleAtTrick()
        s.playerAlcohol = 0
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" })! // 查验 reqAlc=1
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("醉意不足") == true)
    }

    // TS: '脑雾规则：用卡醉意需求 +20'
    func testBrainFogRaisesRequirement() {
        var s = battleAtTrick()
        s.playerAlcohol = 15
        var mods = E2RoundModifiers.empty()
        mods.brainFog = true
        mods.activeRules = ["DA_FamSkillItem_0009"]
        s.modifiers = mods
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" })!
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("醉意不足") == true) // 需 1+20=21 > 15
        s.playerAlcohol = 21
        XCTAssertNil(Engine2.trickUseError(data: data, state: s, handIndex: idx))
    }

    // TS: '诡计税：硬币不足不可用卡，够则扣税（A17 占位 10/卡）'
    func testTrickTax() {
        var s = battleAtTrick()
        s.playerAlcohol = 5
        s.coins = 5
        var mods = E2RoundModifiers.empty()
        mods.trickTax = true
        mods.activeRules = ["DA_FamSkillItem_0019"]
        s.modifiers = mods
        let idx = s.hand.firstIndex(where: { $0.asset == "DA_SkillItemV2_0001" })!
        XCTAssertTrue(Engine2.trickUseError(data: data, state: s, handIndex: idx)?.contains("诡计税") == true)
        s.coins = 20
        let targetId = s.glasses[0].id
        let after = Engine2.playTrick(data: data, state: s, handIndex: idx, targetGlassId: targetId, random: rng(0.5))
        XCTAssertEqual(after.coins, 10) // 20 - 10
    }

    // MARK: - spec §5 女神规则修饰系统

    // TS: '双倍：度数与奖励 ×2（compileModifiers + 结算）'
    func testDoubleMagnitude() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0001"])
        XCTAssertEqual(mods.magnitude, 2)
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, g) in i == 0 ? glassWith(0, asset: "DA_Drink_0020") : g }
        s.glasses = glasses
        s.playerAlcohol = 0
        s.phase = .selectGlassPlayer
        s.modifiers = mods
        let picked = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(picked.playerAlcohol, 10) // 5 × 2
    }

    // TS: '三倍：度数 ×3'
    func testTripleMagnitude() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0002"])
        XCTAssertEqual(mods.magnitude, 3)
    }

    // TS: '恶魔谕令：梵喝酒降醉意'
    func testFamDrinkReducesAlcohol() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0013"])
        XCTAssertTrue(mods.famDrinkReducesAlcohol)
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, _) in
            i == 0 ? glassWith(0, asset: "DA_Drink_0010") : glassWith(i, asset: "DA_Drink_0020")
        }
        s.glasses = glasses
        s.bartenderAlcohol = 10
        s.phase = .selectGlassPlayer
        s.modifiers = mods
        s.bartenderGlassIds = [1] // 梵锁定 +5 的杯
        let picked = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(picked.bartenderAlcohol, 5) // 10 - 5
    }

    // TS: '末日决战：候选池只剩水/地狱生命之水'
    func testArmageddonPool() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0011"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertEqual(pool.map { $0.asset }.sorted(), [E2GameData.drinkWater, E2GameData.drinkHellSpiritus].sorted())
    }

    // TS: '殊死一搏：候选池只留 ≥5 度'
    func testSuddenDeathPool() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0008"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertTrue(pool.allSatisfy { $0.alcohol >= 5 })
        XCTAssertFalse(pool.contains { $0.asset == "DA_Drink_0010" }) // 度 1 被滤掉
    }

    // TS: '终杯宣告：未超醉（上限+10）则恢复上限-6，超醉才倒'
    func testOverkillOnlyFinish() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0014"])
        XCTAssertTrue(mods.overkillOnlyFinish)
        // 梵上限 6，给他 8 醉意再喝 +5 → 13 ≥ 6 但 < 16 → 恢复到 0（6-6）
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, _) in glassWith(i, asset: i == 1 ? "DA_Drink_0020" : "DA_Drink_0010") }
        s.glasses = glasses
        s.bartenderAlcohol = 8
        s.bartenderLimit = 6
        s.phase = .selectGlassPlayer
        s.modifiers = mods
        s.bartenderGlassIds = [1]
        let picked = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertNotEqual(picked.phase, .continueOrLeave) // 梵没倒
        XCTAssertEqual(picked.bartenderAlcohol, 0) // 6 - 6 = 0

        // 超醉场景：直接 12+5=17 醉意（≥16）→ 倒
        var s2 = s
        s2.bartenderAlcohol = 12
        s2.phase = .selectGlassPlayer
        s2.bartenderGlassIds = [1]
        s2.playerGlassIds = []
        let picked2 = Engine2.selectGlass(data: data, state: s2, glassId: 0, random: rng(0.9))
        XCTAssertEqual(picked2.phase, .continueOrLeave)
        XCTAssertEqual(picked2.winner, .player)
    }

    // TS: '酒后水规则：候选池混入水'
    func testChaserPoolMixesWater() {
        let mods = Engine2.compileModifiers(data: data, rules: ["DA_FamSkillItem_0003"])
        let pool = Engine2.candidatePool(data: data, unlockedDrinks: ["DA_Drink_0010", "DA_Drink_0020"], mods: mods)
        XCTAssertTrue(pool.contains { $0.asset == E2GameData.drinkWater })
    }

    // TS: '规则提案来自关卡权重表；拒绝则无修饰（A5）'
    func testRuleProposal() {
        var s = battleAtTrick()
        s.phase = .drawCard
        let proposed = Engine2.proposeRules(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(proposed.phase, .ruleProposal)
        XCTAssertGreaterThanOrEqual(proposed.proposedRules.count, 1)
    }

    // MARK: - spec §7 经济：重掷与奖励

    // TS: '重掷费用按关卡数据：L1 免费（A1）/ L2=20 / L3=30 / L4=40'
    func testRerollCostByLevel() {
        let l1 = Engine2.newBattle(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal, random: rng(0.5))
        XCTAssertEqual(Engine2.rerollCost(data: data, state: l1), 0)
        var l2 = l1
        l2.levelIndex = 1
        XCTAssertEqual(Engine2.rerollCost(data: data, state: l2), 20)
        var l3 = l1
        l3.levelIndex = 2
        XCTAssertEqual(Engine2.rerollCost(data: data, state: l3), 30)
        var l4 = l1
        l4.levelIndex = 3
        XCTAssertEqual(Engine2.rerollCost(data: data, state: l4), 40)
    }

    // TS: '重掷扣费并重新发杯'
    func testRerollChargesAndRedeals() {
        var s = Engine2.newBattle(data: data, levelIndex: 1, roundIndex: 0, difficulty: .normal, random: rng(0.5))
        s.coins = 100
        let after = Engine2.rerollBoard(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.coins, 80)
        XCTAssertEqual(after.glasses.count, 6)
    }

    // TS: 'L5 round11+ 重掷覆写为 60（数据已证实）'
    func testRerollOverrideL5() {
        let s = Engine2.newBattle(data: data, levelIndex: 4, roundIndex: 10, difficulty: .normal, random: rng(0.5))
        XCTAssertEqual(Engine2.rerollCost(data: data, state: s), 60)
    }

    // TS: '胜利奖励占位公式 40+level×15+round×10（A16）'
    func testVictoryRewardFormula() {
        let s = Engine2.newBattle(data: data, levelIndex: 2, roundIndex: 1, difficulty: .normal, random: rng(0.5))
        XCTAssertEqual(Engine2.victoryReward(state: s), 40 + 30 + 10)
    }

    // MARK: - spec §8 爆杯三分支与继续/离开

    /// TS makeBustSetup：玩家杯 id0 / 梵杯 id1 / 其余弱酒
    private func makeBustSetup(_ playerG: String, _ bartenderG: String, bartenderLimit: Double = 6) -> E2EngineState {
        var s = battleAtTrick()
        let glasses = s.glasses.enumerated().map { (i, _) in
            glassWith(i, asset: i == 0 ? playerG : (i == 1 ? bartenderG : "DA_Drink_0010"))
        }
        s.glasses = glasses
        s.phase = .selectGlassPlayer
        s.bartenderLimit = bartenderLimit
        s.bartenderGlassIds = [1]
        return s
    }

    // TS: 'BustPlayer：玩家爆杯失败 gameOver + T_ENDING_010'
    func testBustPlayerGameOver() {
        var s = makeBustSetup("DA_Drink_0020", "DA_Drink_0010")
        s.playerAlcohol = 10
        s.bartenderAlcohol = 0
        s.bartenderLimit = 99
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(after.phase, .gameOver)
        XCTAssertEqual(after.winner, .goddess)
        XCTAssertTrue(after.unlockedEndings.contains("T_ENDING_010"))
    }

    // TS: 'BustBartender：梵爆杯胜利 → 继续/离开选择'
    func testBustBartenderVictory() {
        var s = makeBustSetup("DA_Drink_0010", "DA_Drink_0020")
        s.playerAlcohol = 0
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.coins = 0
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(after.phase, .continueOrLeave)
        XCTAssertEqual(after.winner, .player)
        XCTAssertEqual(after.coins, Int(Engine2.victoryReward(state: s))) // 奖励入账
    }

    // TS: 'BustBoth：双倒平手 + T_ENDING_000'
    func testBustBothDraw() {
        var s = makeBustSetup("DA_Drink_0020", "DA_Drink_0020")
        s.playerAlcohol = 10
        s.bartenderAlcohol = 3
        s.bartenderLimit = 6
        let after = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        XCTAssertEqual(after.phase, .gameOver)
        XCTAssertEqual(after.winner, .draw)
        XCTAssertTrue(after.unlockedEndings.contains("T_ENDING_000"))
    }

    // TS: '继续喝：梵醉意清零重开（OnSelectDrinkCoutinue）'
    func testChooseContinueResetsBartender() {
        var s = makeBustSetup("DA_Drink_0010", "DA_Drink_0020")
        s.playerAlcohol = 3
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        let won = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        let cont = Engine2.chooseContinue(data: data, state: won, random: rng(0.5))
        XCTAssertEqual(cont.phase, .playDrinkToBoard)
        XCTAssertEqual(cont.bartenderAlcohol, 0)
        XCTAssertEqual(cont.playerAlcohol, won.playerAlcohol) // 玩家醉意保留
    }

    // TS: '离开酒吧：进入灵魂酒吧出现 3 候选（A15）'
    func testChooseLeaveSoulBarOffers() {
        var s = makeBustSetup("DA_Drink_0010", "DA_Drink_0020")
        s.playerAlcohol = 0
        s.bartenderAlcohol = 2
        s.bartenderLimit = 6
        s.coins = 200
        let won = Engine2.selectGlass(data: data, state: s, glassId: 0, random: rng(0.9))
        let left = Engine2.chooseLeave(data: data, state: won, random: rng(0.5))
        XCTAssertEqual(left.phase, .soulBar)
        XCTAssertEqual(left.soulOffers.count, 3)
    }

    // MARK: - spec §6 灵魂三层效果

    private let blessSoul = "DA_Soul_Common_Blessed01" // NextRoundEffect: RequiredAlcoholOffset-3 + DrawSkillItem

    // TS: '契约价扣硬币 + AcquireEffect 发放钥匙'
    func testContractSoulAcquireEffect() {
        var s = battleAtTrick()
        s.phase = .soulBar
        s.coins = 500
        s.soulOffers = ["DA_Soul_Special_Gold01", blessSoul]
        let gold = data.soulByAsset["DA_Soul_Special_Gold01"]!
        let after = Engine2.contractSoul(data: data, state: s, soulAsset: "DA_Soul_Special_Gold01")
        XCTAssertEqual(after.coins, 500 - gold.requiredCoin)
        XCTAssertTrue(after.keyItems.contains("DA_KeyItem_Gold"))
        XCTAssertTrue(after.ownedSouls.contains("DA_Soul_Special_Gold01"))
    }

    // TS: 'PassiveEffect：HandLimitBonus 加法叠加（A14）'
    func testPassiveHandLimitBonus() {
        var s = battleAtTrick()
        XCTAssertEqual(Engine2.handLimit(data: data, state: s), E2Assumptions.standard.a10_handLimitBase)
        s.ownedSouls = ["DA_Soul_Special_Gold01"]
        XCTAssertEqual(Engine2.handLimit(data: data, state: s), E2Assumptions.standard.a10_handLimitBase + 1)
    }

    // TS: 'PassiveEffect：AlcoholMaxBonus 抬升醉意上限'
    func testPassiveAlcoholMaxBonus() {
        // DA_Soul_Unique_Charity01 为目录中首个带 AlcoholMaxBonus 的灵魂
        let soul = data.souls.first(where: { $0.passiveEffect.alcoholMaxBonus != nil })!.asset
        var s = battleAtTrick()
        s.ownedSouls = [soul]
        XCTAssertGreaterThan(Engine2.playerLimit(data: data, state: s), 14)
    }

    // TS: 'NextRoundEffect：RequiredAlcoholOffset -3 降低用卡门槛（仅下一轮）'
    func testNextRoundRequiredAlcoholOffset() {
        var s = battleAtTrick()
        s.phase = .soulBar
        s.coins = 500
        s.soulOffers = [blessSoul]
        let contracted = Engine2.contractSoul(data: data, state: s, soulAsset: blessSoul)
        // 恶魔的祝福 reqAlc=10，醉意 7 + offset-3 → 等效门槛 7 可用
        var check = contracted
        check.phase = .selectTrickCard
        check.playerAlcohol = 7
        check = withHand(check, ["DA_SkillItemV2_0004"])
        XCTAssertNil(Engine2.trickUseError(data: data, state: check, handIndex: 0))
        // 无 buff 时不可用
        check.nextRoundBuffs.requiredAlcoholOffset = 0
        XCTAssertTrue(Engine2.trickUseError(data: data, state: check, handIndex: 0)?.contains("醉意不足") == true)
    }

    // TS: 'NextRoundEffect 在 startRound 后清空'
    func testNextRoundBuffsClearedAfterStartRound() {
        var s = battleAtTrick()
        s.phase = .ruleProposal
        s.proposedRules = []
        s.nextRoundBuffs.requiredAlcoholOffset = -3
        let after = Engine2.acceptRuleProposal(data: data, state: s, random: rng(0.5))
        XCTAssertEqual(after.nextRoundBuffs.requiredAlcoholOffset, 0)
        XCTAssertEqual(after.phase, .playDrinkToBoard)
    }

    // MARK: - spec §2 (A4) 抽卡加权与衰减

    // TS: '权重 = RandomDrawRate × decay^手牌中该卡数量'
    func testDrawWeightsWithDecay() {
        let weights0 = Engine2.drawSkillCardWeights(data: data, hand: [])
        let check0 = weights0.first(where: { $0.asset == "DA_SkillItemV2_0001" })
        XCTAssertEqual(check0?.weight, 70)
        // 双杯双饮 decay 0.7：手牌有 2 张 → 20 × 0.49 = 9.8
        let weights = Engine2.drawSkillCardWeights(data: data, hand: ["DA_SkillItemV2_0002", "DA_SkillItemV2_0002"])
        let two = weights.first(where: { $0.asset == "DA_SkillItemV2_0002" })
        XCTAssertEqual(two?.weight ?? 0, 20 * 0.7 * 0.7, accuracy: 1e-5)
        // 查验 decay nil → 不衰减
        let check = weights.first(where: { $0.asset == "DA_SkillItemV2_0001" })
        XCTAssertEqual(check?.weight, 70)
    }

    // TS: '被动卡（恶魔之肝/烂醉）不在抽卡池'
    func testPassivesNotInDrawPool() {
        let weights = Engine2.drawSkillCardWeights(data: data, hand: [])
        XCTAssertTrue(weights.allSatisfy { data.playerSkillByAsset[$0.asset]?.passive != true })
    }

    // MARK: - spec §2 回合循环集成

    // TS: '完整一回合：上酒→掷硬币→出卡/跳过→选杯→Cheer→抽卡'
    func testFullTurnLoop() {
        var s = Engine2.newBattle(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal, random: rng(0.5))
        XCTAssertEqual(s.phase, .playDrinkToBoard)
        s = Engine2.acceptBoard(data: data, state: s, random: rng(0.9)) // 高位 → 玩家先手
        XCTAssertEqual(s.phase, .selectTrickCard)
        s = Engine2.passTrick(data: data, state: s, random: rng(0.9))
        XCTAssertEqual(s.phase, .selectGlassPlayer)
        let targetId = s.glasses.first(where: { !$0.consumed && !s.bartenderGlassIds.contains($0.id) })!.id
        s = Engine2.selectGlass(data: data, state: s, glassId: targetId, random: rng(0.9))
        XCTAssertTrue([E2Phase.drawCard, .gameOver, .continueOrLeave, .cheer].contains(s.phase))
    }

    // TS: '掷硬币：低位随机 → 梵先手并预选杯（A6/A2）'
    func testCoinFlipBartenderFirst() {
        let base = Engine2.newBattle(data: data, levelIndex: 0, roundIndex: 0, difficulty: .normal, random: rng(0.5))
        let s = Engine2.acceptBoard(data: data, state: base, random: rng(0.1))
        XCTAssertEqual(s.roundStarter, .bartender)
        XCTAssertEqual(s.bartenderGlassIds.count, 1)
    }

    // TS: '通关流程：离开灵魂酒吧后推进关卡（晋级钥匙检查）'
    func testLevelAdvanceKeyCheck() {
        var s = Engine2.newBattle(data: data, levelIndex: 0, roundIndex: 2, difficulty: .normal, random: rng(0.5)) // L1 最后一轮
        s.phase = .soulBar
        s.soulOffers = []
        s.keyItems = ["DA_KeyItem_Silver"]
        s.levelWinCount = 0
        let after = Engine2.leaveSoulBar(data: data, state: s, random: rng(0.5))
        // L2 advanceCondition 要求金匙 —— 银匙不足 → 重战本轮
        XCTAssertEqual(after.levelIndex, 0)
        // 有金匙可晋级
        var s2 = s
        s2.keyItems = ["DA_KeyItem_Silver", "DA_KeyItem_Gold"]
        let after2 = Engine2.leaveSoulBar(data: data, state: s2, random: rng(0.5))
        XCTAssertEqual(after2.levelIndex, 1)
        XCTAssertEqual(after2.roundIndex, 0)
    }
}
