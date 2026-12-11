//
//  GameEngine.swift
//  GameCore — 1:1 port of src/game.ts turn state machine.
//
//  Randomness injection mirrors the TS engine: every function takes a
//  `random` closure returning a Double in [0, 1). Tests pass constant or
//  scripted closures for deterministic parity with src/game.test.ts.
//

import Foundation

public typealias RNG = () -> Double

/// Default production randomness — the TS equivalent is `Math.random`.
public func systemRandom() -> Double {
    Double.random(in: 0..<1)
}

public enum Phase: String, Codable {
    case intro, choose, reveal, result, shop, gameOver, victory
}

public enum Difficulty: String, Codable {
    case normal, hard
}

public enum Winner: String, Codable {
    case player, goddess, draw
}

public enum Turn: String, Codable {
    case player, goddess
}

public struct TableGlass: Codable, Equatable {
    public var id: Int
    public var asset: String
    public var name: String
    public var alcohol: Int
    public var baseAlcohol: Int
    public var icon: String?
    public var revealed: Bool
    public var multiplied: Bool
    public var attachedSkill: String?

    public init(id: Int, asset: String, name: String, alcohol: Int, baseAlcohol: Int,
                icon: String?, revealed: Bool, multiplied: Bool, attachedSkill: String?) {
        self.id = id
        self.asset = asset
        self.name = name
        self.alcohol = alcohol
        self.baseAlcohol = baseAlcohol
        self.icon = icon
        self.revealed = revealed
        self.multiplied = multiplied
        self.attachedSkill = attachedSkill
    }
}

public struct GameState: Codable, Equatable {
    public var phase: Phase
    public var difficulty: Difficulty
    public var levelIndex: Int   // 0..4 (DA_GameLevel_01..05)
    public var roundIndex: Int   // 0..rounds.count-1 within current level
    public var turnCount: Int
    public var playerAlcohol: Int
    public var goddessAlcohol: Int
    public var playerLimit: Int
    public var goddessLimit: Int
    public var coins: Int
    public var toleranceShield: Int
    public var currentTurn: Turn
    public var roundStarter: Turn
    public var selectedGlass: Int?
    public var goddessGlass: Int?
    public var glasses: [TableGlass]
    public var unlockedDrinks: [String]
    public var playerHandSkills: [String]
    public var ownedSouls: [String]
    public var shopOffers: [String]
    public var unlockedEndings: [String]
    public var activeBgm: String?
    public var lastFamSkill: String?
    public var lastMessage: String
    public var winner: Winner?

    public init(phase: Phase, difficulty: Difficulty, levelIndex: Int, roundIndex: Int,
                turnCount: Int, playerAlcohol: Int, goddessAlcohol: Int, playerLimit: Int,
                goddessLimit: Int, coins: Int, toleranceShield: Int, currentTurn: Turn,
                roundStarter: Turn, selectedGlass: Int?, goddessGlass: Int?,
                glasses: [TableGlass], unlockedDrinks: [String], playerHandSkills: [String],
                ownedSouls: [String], shopOffers: [String], unlockedEndings: [String],
                activeBgm: String?, lastFamSkill: String?, lastMessage: String, winner: Winner?) {
        self.phase = phase
        self.difficulty = difficulty
        self.levelIndex = levelIndex
        self.roundIndex = roundIndex
        self.turnCount = turnCount
        self.playerAlcohol = playerAlcohol
        self.goddessAlcohol = goddessAlcohol
        self.playerLimit = playerLimit
        self.goddessLimit = goddessLimit
        self.coins = coins
        self.toleranceShield = toleranceShield
        self.currentTurn = currentTurn
        self.roundStarter = roundStarter
        self.selectedGlass = selectedGlass
        self.goddessGlass = goddessGlass
        self.glasses = glasses
        self.unlockedDrinks = unlockedDrinks
        self.playerHandSkills = playerHandSkills
        self.ownedSouls = ownedSouls
        self.shopOffers = shopOffers
        self.unlockedEndings = unlockedEndings
        self.activeBgm = activeBgm
        self.lastFamSkill = lastFamSkill
        self.lastMessage = lastMessage
        self.winner = winner
    }
}

/// Pure engine mirroring `src/game.ts`. All state transitions are free
/// static functions producing a new `GameState` — same as the TS reducer style.
public enum GameEngine {

    // MARK: - RNG helpers (ports of clampRoll / pickWeighted / pickRandom)

    static func clampRoll(_ random: RNG) -> Double {
        let r = random()
        guard r.isFinite else { return 0 }
        return min(max(r, 0), 1 - Double.ulpOfOne)
    }

    static func pickWeighted<T>(_ items: [(item: T, weight: Double)], random: RNG) -> T {
        let total = items.reduce(0.0) { $0 + max(0, $1.weight) }
        if total <= 0, let first = items.first { return first.item }
        var roll = clampRoll(random) * total
        for entry in items {
            roll -= max(0, entry.weight)
            if roll < 0 { return entry.item }
        }
        return items[items.count - 1].item
    }

    static func pickRandom<T>(_ items: [T], random: RNG) -> T {
        items[Int(clampRoll(random) * Double(items.count))]
    }

    // MARK: - resolveBattleBgm / computeGoddessLimit

    public static func resolveBattleBgm(data: GameData, levelIndex: Int, maxAlcohol: Int) -> String? {
        let level = data.allLevels.indices.contains(levelIndex) ? data.allLevels[levelIndex] : data.allLevels.first
        guard let level, !level.battleBgmByAlcohol.isEmpty else { return nil }
        var chosen = level.battleBgmByAlcohol[0].sound
        for entry in level.battleBgmByAlcohol {
            if Double(maxAlcohol) >= entry.minAlcohol { chosen = entry.sound }
        }
        return chosen
    }

    public static func computeGoddessLimit(data: GameData, levelIndex: Int, roundIndex: Int, difficulty: Difficulty) -> Int {
        let level = data.allLevels.indices.contains(levelIndex) ? data.allLevels[levelIndex] : data.allLevels.first
        let round = (level?.rounds.indices.contains(roundIndex) == true ? level?.rounds[roundIndex] : level?.rounds.first)
        let base = round?.famAlcoholMax ?? 12
        return difficulty == .hard ? Int((Double(base) * data.mainRule.hardFamAlcoholMultiplier).rounded()) : base
    }

    // MARK: - dealTableGlasses

    static func applyTransformRule(data: GameData, drink: DrinkDefinition, unlockedDrinks: [String], random: RNG) -> DrinkDefinition {
        for rule in data.mainRule.transformRules {
            if rule.sourceDrink != drink.asset || rule.targetDrink == nil { continue }
            if rule.requireTargetUnlocked && !unlockedDrinks.contains(rule.targetDrink!) { continue }
            if clampRoll(random) * 100 < rule.rate {
                return data.drinkByAsset[rule.targetDrink!] ?? drink
            }
        }
        return drink
    }

    public static func dealTableGlasses(data: GameData, unlockedDrinks: [String], random: RNG = { Double.random(in: 0..<1) }) -> [TableGlass] {
        let pattern = pickWeighted(data.mainRule.deckPatterns.map { ($0, $0.weight) }, random: random)
        let pool = unlockedDrinks.compactMap { data.drinkByAsset[$0] }.filter { !$0.drawOnlyByTransform }

        let weakPool = pool.filter { $0.alcohol <= 2 }
        let strongPool = pool.filter { $0.alcohol > 2 }
        let fallbackWeak = data.drinkByAsset["DA_Drink_0010"] ?? data.allDrinks[0]
        let fallbackStrong = data.drinkByAsset["DA_Drink_0020"] ?? (data.allDrinks.count > 1 ? data.allDrinks[1] : data.allDrinks[0])

        var chosen: [DrinkDefinition] = []
        for _ in 0..<pattern.strongCount {
            let base = strongPool.isEmpty ? fallbackStrong : pickRandom(strongPool, random: random)
            chosen.append(applyTransformRule(data: data, drink: base, unlockedDrinks: unlockedDrinks, random: random))
        }
        for _ in 0..<pattern.weakCount {
            let base = weakPool.isEmpty ? fallbackWeak : pickRandom(weakPool, random: random)
            chosen.append(applyTransformRule(data: data, drink: base, unlockedDrinks: unlockedDrinks, random: random))
        }

        // Fisher-Yates shuffle
        if chosen.count > 1 {
            for i in stride(from: chosen.count - 1, through: 1, by: -1) {
                let j = Int(clampRoll(random) * Double(i + 1))
                chosen.swapAt(i, j)
            }
        }

        return chosen.enumerated().map { (id, drink) in
            let skillEntry = drink.additionalSkills.isEmpty
                ? nil
                : pickWeighted(drink.additionalSkills.map { ($0, $0.weight) }, random: random)
            return TableGlass(
                id: id,
                asset: drink.asset,
                name: drink.name,
                alcohol: drink.alcohol,
                baseAlcohol: drink.alcohol,
                icon: drink.icon,
                revealed: false,
                multiplied: false,
                attachedSkill: skillEntry?.skill
            )
        }
    }

    static func drawShopOffers(data: GameData, ownedSouls: [String], random: RNG) -> [String] {
        var pool = data.allSouls.filter { !ownedSouls.contains($0.asset) && $0.drawWeight > 0 }
        var offers: [String] = []
        while offers.count < 3 && !pool.isEmpty {
            let picked = pickWeighted(pool.map { ($0, $0.drawWeight) }, random: random)
            offers.append(picked.asset)
            if let idx = pool.firstIndex(where: { $0.asset == picked.asset }) {
                pool.remove(at: idx)
            }
        }
        return offers
    }

    // MARK: - newGame / startGame

    public static func newGame(data: GameData, difficulty: Difficulty = .normal,
                               unlockedEndings: [String] = [], random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        let unlockedDrinks = data.mainRule.initialUnlockedDrinks
        let goddessLimit = computeGoddessLimit(data: data, levelIndex: 0, roundIndex: 0, difficulty: difficulty)
        return GameState(
            phase: .intro,
            difficulty: difficulty,
            levelIndex: 0,
            roundIndex: 0,
            turnCount: 1,
            playerAlcohol: 0,
            goddessAlcohol: 0,
            playerLimit: data.mainRule.initialAlcoholMax,
            goddessLimit: goddessLimit,
            coins: 0,
            toleranceShield: 0,
            currentTurn: .player,
            roundStarter: .player,
            selectedGlass: nil,
            goddessGlass: nil,
            glasses: dealTableGlasses(data: data, unlockedDrinks: unlockedDrinks, random: random),
            unlockedDrinks: unlockedDrinks,
            playerHandSkills: ["DA_SkillItemV2_0001", "DA_SkillItemV2_0002"],
            ownedSouls: [],
            shopOffers: [],
            unlockedEndings: unlockedEndings,
            activeBgm: resolveBattleBgm(data: data, levelIndex: 0, maxAlcohol: 0),
            lastFamSkill: nil,
            lastMessage: "欢迎来到地狱酒馆（第 1 关 · \(difficulty == .hard ? "困难" : "普通")）。掷硬币决定先手。",
            winner: nil
        )
    }

    public static func startGame(data: GameData, state: GameState, coin: Int, random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        let firstTurn: Turn = coin % 2 != 0 ? .player : .goddess
        let glasses = dealTableGlasses(data: data, unlockedDrinks: state.unlockedDrinks, random: random)
        let goddessGlass: Int? = firstTurn == .goddess ? pickRandom(glasses, random: random).id : nil
        var next = state
        next.phase = .choose
        next.currentTurn = firstTurn
        next.roundStarter = firstTurn
        next.selectedGlass = nil
        next.goddessGlass = goddessGlass
        next.glasses = glasses
        next.lastMessage = firstTurn == .player
            ? "硬币落定：你先手。可先发动技能，或直接挑一杯酒。"
            : "硬币落定：女神先手落杯。按下下方按钮后轮到你。"
        return next
    }

    public static func giveTurnToPlayer(state: GameState) -> GameState {
        guard state.phase == .choose, state.currentTurn == .goddess, state.goddessGlass != nil else { return state }
        var next = state
        next.currentTurn = .player
        next.lastMessage = "女神已先手锁定一杯。挑一杯不同的酒，或发动你的技能。"
        return next
    }

    public static func selectGlass(state: GameState, id: Int) -> GameState {
        guard state.phase == .choose,
              state.currentTurn == .player,
              id != state.goddessGlass,
              state.glasses.contains(where: { $0.id == id })
        else { return state }
        if state.selectedGlass == id {
            var next = state
            next.selectedGlass = nil
            next.lastMessage = "已取消选择。挑好后再确认碰杯。"
            return next
        }
        guard let glass = state.glasses.first(where: { $0.id == id }) else { return state }
        let label = glass.revealed
            ? "\(glass.name)（酒精度 \(glass.alcohol >= 0 ? "+" : "")\(glass.alcohol)）"
            : "第 \(id + 1) 号酒杯"
        var next = state
        next.selectedGlass = id
        next.lastMessage = "已选中 \(label)。点击「确认并揭晓」干杯。"
        return next
    }

    // MARK: - usePlayerSkill

    public static func usePlayerSkill(data: GameData, state: GameState, skillAsset: String,
                                      targetGlassId: Int? = nil, random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        guard state.phase == .choose, state.currentTurn == .player else { return state }
        guard let handIdx = state.playerHandSkills.firstIndex(of: skillAsset) else { return state }
        guard let skill = data.playerSkillByAsset[skillAsset]
                ?? data.allPlayerSkills.first(where: { $0.asset == skillAsset }) else { return state }

        var nextHand = state.playerHandSkills
        nextHand.remove(at: handIdx)

        let effectStr = skill.effects.joined(separator: " ")
        let targetId = targetGlassId
            ?? state.selectedGlass
            ?? state.glasses.first(where: { $0.id != state.goddessGlass })?.id

        func finish(_ mutate: (inout GameState) -> Void, message: String) -> GameState {
            var next = state
            next.playerHandSkills = nextHand
            mutate(&next)
            next.lastMessage = message
            return next
        }

        // 1. 查杯 (CheckGlassAlcohol)
        if effectStr.contains("CheckGlassAlcohol") || skill.asset == "DA_SkillItemV2_0001" {
            guard let target = state.glasses.first(where: { $0.id == targetId && !$0.revealed })
                    ?? state.glasses.first(where: { !$0.revealed }) else { return state }
            let sign = target.alcohol >= 0 ? "+" : ""
            return finish({
                if let i = $0.glasses.firstIndex(where: { $0.id == target.id }) {
                    $0.glasses[i].revealed = true
                }
            }, message: "发动「\(skill.name)」：看穿了第 \(target.id + 1) 号酒杯是「\(target.name)」（酒精度 \(sign)\(target.alcohol)）！")
        }

        // 2. 酒精度翻倍 (MultiplyAlcohol)
        if effectStr.contains("MultiplyAlcohol") || skill.asset == "DA_SkillItemV2_0002" {
            let target = state.glasses.first(where: { $0.id == targetId }) ?? state.glasses[0]
            return finish({
                if let i = $0.glasses.firstIndex(where: { $0.id == target.id }) {
                    $0.glasses[i].alcohol *= 2
                    $0.glasses[i].multiplied = true
                }
            }, message: "发动「\(skill.name)」：第 \(target.id + 1) 号酒杯的酒精效果已翻倍！")
        }

        // 3. 提升酒量上限 (AddAlcoholMax)
        if effectStr.contains("AddAlcoholMax") {
            return finish({
                $0.playerLimit += 2
            }, message: "发动「\(skill.name)」：你的酒量上限提升了 2 点（当前上限 \(state.playerLimit + 2)）！")
        }

        // 4. 耐受护盾 (Tolerance)
        if effectStr.contains("Tolerance") {
            return finish({
                $0.toleranceShield += 2
            }, message: "发动「\(skill.name)」：获得 2 点酒精耐受护盾，抵消下一次醉意。")
        }

        // 5. 硬币恢复 (RecoverByCoinFlip)
        if effectStr.contains("RecoverByCoinFlip") {
            let heads = clampRoll(random) < 0.5
            let recovered = heads ? min(state.playerAlcohol, 3) : 0
            return finish({
                $0.playerAlcohol -= recovered
            }, message: heads
                ? "发动「\(skill.name)」：硬币正面！醒酒恢复了 \(recovered) 点醉意。"
                : "发动「\(skill.name)」：硬币反面，未能醒酒。")
        }

        // 默认技能效果：醒酒 1 点并揭示一杯
        let hidden = state.glasses.first(where: { !$0.revealed })
        return finish({
            if let hidden, let i = $0.glasses.firstIndex(where: { $0.id == hidden.id }) {
                $0.glasses[i].revealed = true
            }
            $0.playerAlcohol = max(0, $0.playerAlcohol - 1)
        }, message: "发动「\(skill.name)」：醉意 -1\(hidden.map { "，并看穿了第 \($0.id + 1) 号酒杯" } ?? "")。")
    }

    // MARK: - confirmSelection / resolveRound

    public static func confirmSelection(state: GameState) -> GameState {
        guard state.phase == .choose, state.currentTurn == .player, state.selectedGlass != nil else { return state }
        var next = state
        next.phase = .reveal
        next.lastMessage = "酒杯已锁定，准备干杯揭晓！"
        return next
    }

    public static func resolveRound(data: GameData, state: GameState, random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        guard state.phase == .reveal, let selectedId = state.selectedGlass else { return state }
        guard let chosen = state.glasses.first(where: { $0.id == selectedId }) else { return state }
        let opponentPool = state.glasses.filter { $0.id != selectedId }
        guard !opponentPool.isEmpty else { return state }

        let preselected = state.goddessGlass != nil
            ? opponentPool.first(where: { $0.id == state.goddessGlass })
            : nil
        let goddessDrink = preselected ?? pickRandom(opponentPool, random: random)

        // 女神技能触发（30% 概率）
        let level = data.allLevels.indices.contains(state.levelIndex) ? data.allLevels[state.levelIndex] : data.allLevels.first
        var famSkillNotice = ""
        var lastFamSkill: String? = nil
        var extraPlayerAlcohol = 0
        if let level, !level.famSkillItems.isEmpty, clampRoll(random) < 0.3 {
            let pickedFam = pickWeighted(level.famSkillItems.map { ($0, $0.weight) }, random: random)
            if let skillAsset = pickedFam.skill, let famDef = data.famSkillByAsset[skillAsset] {
                lastFamSkill = famDef.name
                extraPlayerAlcohol = 1
                famSkillNotice = " 女神发动「\(famDef.name)」（额外 +1 醉意）！"
            }
        }

        var playerDelta = chosen.alcohol + extraPlayerAlcohol
        var nextShield = state.toleranceShield
        if playerDelta > 0 && nextShield > 0 {
            let absorbed = min(playerDelta, nextShield)
            playerDelta -= absorbed
            nextShield -= absorbed
        }

        let playerAlcohol = max(0, state.playerAlcohol + playerDelta)
        let goddessAlcohol = max(0, state.goddessAlcohol + goddessDrink.alcohol)
        let playerOver = playerAlcohol >= state.playerLimit
        let goddessOver = goddessAlcohol >= state.goddessLimit

        var revealedGlasses = state.glasses
        for i in revealedGlasses.indices where revealedGlasses[i].id == chosen.id || revealedGlasses[i].id == goddessDrink.id {
            revealedGlasses[i].revealed = true
        }

        // 喝下酒杯后获得附带技能（手牌上限 4 张）
        var nextHand = state.playerHandSkills
        if let attached = chosen.attachedSkill, nextHand.count < 4 {
            nextHand.append(attached)
        }

        let nextStarter: Turn = state.roundStarter == .player ? .goddess : .player
        let activeBgm = resolveBattleBgm(data: data, levelIndex: state.levelIndex, maxAlcohol: max(playerAlcohol, goddessAlcohol))

        func endingUnlocked(_ endings: [String], _ endingId: String) -> [String] {
            endings.contains(endingId) ? endings : endings + [endingId]
        }

        func baseState(phase: Phase) -> GameState {
            var next = state
            next.phase = phase
            next.playerAlcohol = playerAlcohol
            next.goddessAlcohol = goddessAlcohol
            next.toleranceShield = nextShield
            next.glasses = revealedGlasses
            next.playerHandSkills = nextHand
            next.activeBgm = activeBgm
            next.lastFamSkill = lastFamSkill
            return next
        }

        if playerOver && goddessOver {
            var next = baseState(phase: .gameOver)
            next.unlockedEndings = endingUnlocked(state.unlockedEndings, "T_ENDING_000")
            next.winner = .draw
            next.lastMessage = "你喝了「\(chosen.name)」，女神喝了「\(goddessDrink.name)」。\(famSkillNotice)双双醉倒，本局平手！"
            return next
        }

        if playerOver {
            var next = baseState(phase: .gameOver)
            next.unlockedEndings = endingUnlocked(state.unlockedEndings, "T_ENDING_010")
            next.winner = .goddess
            next.lastMessage = "「\(chosen.name)」后劲太强（+\(playerDelta)），\(famSkillNotice)你先醉倒了！"
            return next
        }

        if goddessOver {
            let rewardCoins = 40 + state.levelIndex * 15 + state.roundIndex * 10
            let isFinalRoundOfFinalLevel = state.levelIndex >= data.allLevels.count - 1
                && state.roundIndex >= (level?.rounds.count ?? 1) - 1

            if isFinalRoundOfFinalLevel {
                let endingId = state.difficulty == .hard ? "T_ENDING_100" : "T_ENDING_020"
                var next = baseState(phase: .victory)
                next.coins = state.coins + rewardCoins
                next.unlockedEndings = endingUnlocked(state.unlockedEndings, endingId)
                next.winner = .player
                next.lastMessage = "女神喝下「\(goddessDrink.name)」彻底醉倒！恭喜通关全部 5 关，解锁结局！"
                return next
            }

            var next = baseState(phase: .shop)
            next.playerAlcohol = max(0, playerAlcohol - 4)
            next.coins = state.coins + rewardCoins
            next.shopOffers = drawShopOffers(data: data, ownedSouls: state.ownedSouls, random: random)
            next.activeBgm = level?.searchBgm ?? activeBgm
            next.winner = .player
            next.lastMessage = "女神喝下「\(goddessDrink.name)」醉倒了！获得 \(rewardCoins) 硬币，进入灵魂酒吧补给。"
            return next
        }

        var next = baseState(phase: .result)
        next.currentTurn = nextStarter
        next.roundStarter = nextStarter
        next.selectedGlass = nil
        next.goddessGlass = state.goddessGlass ?? goddessDrink.id
        next.winner = nil
        let pdSign = playerDelta >= 0 ? "+" : ""
        let gdSign = goddessDrink.alcohol >= 0 ? "+" : ""
        next.lastMessage = "你喝了「\(chosen.name)」（\(pdSign)\(playerDelta)），女神喝了「\(goddessDrink.name)」（\(gdSign)\(goddessDrink.alcohol)）。\(famSkillNotice)"
        return next
    }

    // MARK: - shop / stage progression

    public static func buySoul(data: GameData, state: GameState, soulAsset: String) -> GameState {
        guard state.phase == .shop, state.shopOffers.contains(soulAsset) else { return state }
        guard let soul = data.soulByAsset[soulAsset],
              state.coins >= soul.requiredCoin,
              !state.ownedSouls.contains(soulAsset) else { return state }

        var unlockedDrinks = state.unlockedDrinks
        for drinkAsset in soul.unlockDrinks where !unlockedDrinks.contains(drinkAsset) {
            unlockedDrinks.append(drinkAsset)
        }

        let nextLimit = soul.unlockDrinks.isEmpty ? state.playerLimit + 1 : state.playerLimit
        var next = state
        next.coins = state.coins - soul.requiredCoin
        next.playerLimit = nextLimit
        next.unlockedDrinks = unlockedDrinks
        next.ownedSouls = state.ownedSouls + [soulAsset]
        next.shopOffers = state.shopOffers.filter { $0 != soulAsset }
        next.lastMessage = "已契约灵魂「\(soul.name)」！\(soul.unlockDrinks.isEmpty ? "酒量上限 +1！" : "解锁了新酒杯！")"
        return next
    }

    public static func leaveShopToNextStage(data: GameData, state: GameState, random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        guard state.phase == .shop else { return state }
        let currentLevel = data.allLevels.indices.contains(state.levelIndex) ? data.allLevels[state.levelIndex] : data.allLevels.first
        var nextLevelIndex = state.levelIndex
        var nextRoundIndex = state.roundIndex + 1
        if nextRoundIndex >= (currentLevel?.rounds.count ?? 1) {
            nextLevelIndex = min(data.allLevels.count - 1, state.levelIndex + 1)
            nextRoundIndex = 0
        }

        let goddessLimit = computeGoddessLimit(data: data, levelIndex: nextLevelIndex, roundIndex: nextRoundIndex, difficulty: state.difficulty)
        let glasses = dealTableGlasses(data: data, unlockedDrinks: state.unlockedDrinks, random: random)
        var next = state
        next.phase = .choose
        next.levelIndex = nextLevelIndex
        next.roundIndex = nextRoundIndex
        next.turnCount = 1
        next.goddessAlcohol = 0
        next.goddessLimit = goddessLimit
        next.currentTurn = .player
        next.roundStarter = .player
        next.selectedGlass = nil
        next.goddessGlass = nil
        next.glasses = glasses
        next.winner = nil
        next.activeBgm = resolveBattleBgm(data: data, levelIndex: nextLevelIndex, maxAlcohol: state.playerAlcohol)
        next.lastMessage = "进入第 \(nextLevelIndex + 1) 关 · 第 \(nextRoundIndex + 1) 轮（女神酒量上限 \(goddessLimit)），你先手！"
        return next
    }

    public static func nextRound(data: GameData, state: GameState, random: RNG = { Double.random(in: 0..<1) }) -> GameState {
        guard state.phase == .result else { return state }
        let glasses = dealTableGlasses(data: data, unlockedDrinks: state.unlockedDrinks, random: random)
        let goddessGlass: Int? = state.roundStarter == .goddess ? pickRandom(glasses, random: random).id : nil
        var next = state
        next.phase = .choose
        next.turnCount = state.turnCount + 1
        next.currentTurn = state.roundStarter
        next.selectedGlass = nil
        next.goddessGlass = goddessGlass
        next.glasses = glasses
        next.lastMessage = state.roundStarter == .player
            ? "第 \(state.turnCount + 1) 回合：你先手，请选杯或发动技能。"
            : "第 \(state.turnCount + 1) 回合：女神先手落杯，按下按钮后轮到你。"
        return next
    }
}
