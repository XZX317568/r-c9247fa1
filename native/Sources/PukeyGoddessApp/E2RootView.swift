//
//  E2RootView.swift
//  引擎 v2 的原生 SwiftUI 游戏界面。严格按 Engine2 的 E2Phase 驱动：
//  引擎每一步都是纯函数转移（acceptBoard 直接进入 selectTrickCard，
//  shuffleDrinks/selectedGlassBoth/cheer 为引擎内瞬时演出态），
//  UI 不发明额外流转，只做呈现与输入转发。
//
//  布局适配：
//   - iPad / regular width：牌桌一行 × 操作区在左，手牌与日志在右，最大宽度 ~900pt 居中
//   - iPhone 竖屏：6 杯 2行×3列，上下堆叠
//   - iPhone 横屏（vertical compact）：6 杯 1行×6列紧凑排
//

import SwiftUI

struct E2RootView: View {
    @EnvironmentObject private var vm: E2GameViewModel
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        ZStack {
            E2Theme.background

            if hSize == .regular {
                // iPad / 横屏宽布局：左右分栏
                VStack(spacing: 10) {
                    hud
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 12) {
                            glassesGrid(columns: 6)
                            actionPanel
                        }
                        .frame(maxWidth: .infinity)
                        sidePanel
                            .frame(width: 320)
                    }
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        hud
                        glassesGrid(columns: vSize == .compact ? 6 : 3)
                        actionPanel
                        handPanel
                        logPanel
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - 顶部 HUD

    private var hud: some View {
        VStack(spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("地狱酒馆 · 酒诡对决")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(levelLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "bitcoinsign.circle.fill")
                        .foregroundStyle(E2Theme.gold)
                    Text("\(vm.state.coins)")
                        .font(.subheadline.monospacedDigit().bold())
                        .contentTransition(.numericText())
                }
            }

            HStack(spacing: 14) {
                E2AlcoholMeter(label: "你的醉意", value: vm.state.playerAlcohol, limit: vm.playerLimit,
                               color: .red, note: alcoholNote)
                E2AlcoholMeter(label: "梵的醉意", value: vm.state.bartenderAlcohol, limit: vm.state.bartenderLimit,
                               color: .purple, note: nil)
            }

            E2ActiveRulesRow(rules: vm.state.modifiers.activeRules) { asset in
                vm.rule(asset)?.name ?? asset
            }
        }
    }

    private var levelLabel: String {
        let state = vm.state
        let roundsInLevel = vm.data.levels.indices.contains(state.levelIndex)
            ? vm.data.levels[state.levelIndex].rounds.count : 1
        let endless = roundsInLevel > 10
        let roundText = endless
            ? "无尽 第 \(state.roundIndex + 1) 层"
            : "第 \(state.roundIndex + 1)/\(roundsInLevel) 轮"
        return "第 \(state.levelIndex + 1) 关 · \(roundText) · 回合 \(state.turnCount)\(state.difficulty == .hard ? " · 困难" : "")"
    }

    private var alcoholNote: String? {
        var notes: [String] = []
        if vm.state.ownedSouls.count > 0 { notes.append("灵魂×\(vm.state.ownedSouls.count)") }
        if vm.freeRerollsRemaining > 0 { notes.append("免费重掷×\(vm.freeRerollsRemaining)") }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    // MARK: - 牌桌

    private func glassesGrid(columns: Int) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)
        let targeting = vm.pendingTrickIndex != nil
        let selecting = vm.state.phase == .selectGlassPlayer && !vm.state.pendingTrick.skipPlayerSelect
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(vm.state.glasses, id: \.id) { glass in
                let tappable = (selecting && !glass.consumed && !vm.state.bartenderGlassIds.contains(glass.id))
                    || (targeting && !glass.consumed)
                Button {
                    if targeting {
                        vm.tapGlassForTrickTarget(glass.id)
                    } else if selecting {
                        vm.tapGlassForSelection(glass.id)
                    }
                } label: {
                    E2GlassCard(
                        glass: glass,
                        drink: vm.drink(glass.drinkAsset),
                        faceUp: glass.revealed || glass.consumed,
                        isPlayerPicked: vm.state.playerGlassIds.contains(glass.id),
                        isBartenderPicked: vm.state.bartenderGlassIds.contains(glass.id),
                        isStaged: vm.stagedGlassIds.contains(glass.id),
                        isTargetable: targeting && !glass.consumed,
                        magnified: glass.alcohol != glass.baseAlcohol
                    )
                }
                .buttonStyle(.plain)
                .disabled(!tappable)
                .accessibilityLabel("\(glass.id + 1) 号杯")
                .accessibilityIdentifier("glass\(glass.id)")
            }
        }
        .animation(.spring(duration: 0.3), value: vm.state.glasses)
    }

    // MARK: - 阶段操作面板

    @ViewBuilder
    private var actionPanel: some View {
        switch vm.state.phase {
        case .playDrinkToBoard:
            boardPhasePanel
        case .shuffleDrinks:
            // 引擎内瞬时态：acceptBoard 直接到 selectTrickCard，正常不会停留。
            // 防御性兜底展示。
            Text("洗牌中…").font(.subheadline).foregroundStyle(.secondary)
        case .selectTrickCard:
            trickPhasePanel
        case .selectGlassPlayer:
            selectGlassPanel
        case .selectedGlassBoth, .cheer:
            // 引擎一次性结算，正常落点不在此；防御性兜底为揭晓面板
            revealPanel
        case .drawCard:
            drawCardPanel
        case .ruleProposal:
            ruleProposalPanel
        case .continueOrLeave:
            continueOrLeavePanel
        case .soulBar:
            soulBarPanel
        case .gameOver:
            endPanel(victory: false)
        case .victory:
            endPanel(victory: true)
        }
    }

    // spec §2.1 上酒
    private var boardPhasePanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.teal)
                Text("审视桌面，可付费重掷酒杯；接受后开始对决。酒杯内容被盖住，用「查验」或喝掉揭晓。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button {
                    vm.rerollBoard()
                } label: {
                    Label(vm.rerollCost == 0 ? "重掷（免费）" : "重掷 -\(vm.rerollCost)🪙",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(vm.state.coins < vm.rerollCost)
                .accessibilityIdentifier("btnReroll")

                E2PrimaryButton(title: "接受牌桌", systemImage: "checkmark.circle.fill",
                                accessibilityId: "btnAcceptBoard") {
                    vm.acceptBoard()
                }
            }

            if vm.state.turnCount == 1 && vm.state.roundIndex == 0 && vm.state.levelIndex == 0 && vm.state.coins == 0 {
                HStack(spacing: 10) {
                    Text("难度：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("普通") { vm.newGame(difficulty: .normal) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(vm.state.difficulty == .normal)
                    Button("困难") { vm.newGame(difficulty: .hard) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(.red)
                        .disabled(vm.state.difficulty == .hard)
                }
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // spec §2.3 出卡
    private var trickPhasePanel: some View {
        VStack(spacing: 8) {
            if let pending = vm.pendingTrickIndex {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.fill")
                        .foregroundStyle(.teal)
                    Text("「\(vm.skill(vm.state.hand.indices.contains(pending) ? vm.state.hand[pending].asset : "")?.name ?? "")」需要目标杯 —— 点一杯")
                        .font(.caption)
                    Spacer()
                    Button("取消") { vm.cancelPendingTrick() }
                        .font(.caption.bold())
                }
                .padding(8)
                .background(.teal.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            } else {
                HStack {
                    Text(vm.state.roundStarter == .bartender && !vm.state.bartenderGlassIds.isEmpty ? "梵已先手锁定一杯（紫标）" : "打出酒诡卡，或不出直接选杯")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        vm.passTrick()
                    } label: {
                        Text("不出卡 ▶")
                            .font(.subheadline.bold())
                            .frame(minHeight: 36)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .accessibilityIdentifier("btnPassTrick")
                }
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // spec §2.4 选杯
    private var selectGlassPanel: some View {
        VStack(spacing: 8) {
            if vm.state.pendingTrick.skipPlayerSelect {
                Text("碎杯破局生效：本回合跳过选杯")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                E2PrimaryButton(title: "跳过选杯", systemImage: "forward.fill", tint: .teal,
                                accessibilityId: "btnSkipSelect") {
                    vm.confirmSkipSelect()
                }
            } else {
                let needed = vm.playerPicksNeeded
                HStack {
                    Text(needed == 2 ? "双杯双饮：选择 2 杯（已选 \(vm.stagedGlassIds.count)/2，可再点取消）" : "选择你要喝的一杯")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if needed == 2 {
                        if !vm.stagedGlassIds.isEmpty {
                            Button("重选") { vm.clearStagedGlasses() }
                                .font(.caption.bold())
                        }
                        Button {
                            vm.confirmStagedGlasses()
                        } label: {
                            Text("确认 2 杯 🍻")
                                .font(.subheadline.bold())
                                .frame(minHeight: 36)
                                .padding(.horizontal, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(vm.stagedGlassIds.count < 2)
                        .accessibilityIdentifier("btnConfirmGlasses")
                    }
                }
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // 揭晓演出（drawCard/continueOrLeave 共用的结算回顾）
    private var revealPanel: some View {
        VStack(spacing: 8) {
            Text("🍻 Cheer！")
                .font(.title3.bold())
            E2MessageLog(messages: vm.recentLog(4))
        }
    }

    // spec §2.8 抽卡
    private var drawCardPanel: some View {
        VStack(spacing: 10) {
            revealPanel
            if !vm.state.hand.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.stack.fill")
                        .foregroundStyle(.yellow)
                    Text("当前手牌 \(vm.state.hand.count)/\(vm.handLimit)：" +
                         vm.state.hand.compactMap { vm.skill($0.asset)?.name }.joined(separator: "、"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            E2PrimaryButton(title: "继续 ▶", accessibilityId: "btnNext") {
                vm.advanceAfterDraw()
            }
        }
    }

    // spec §2.9 规则提案
    private var ruleProposalPanel: some View {
        VStack(spacing: 10) {
            Text("⚜ 女神的规则提案")
                .font(.headline)
                .foregroundStyle(.purple)
            if vm.state.proposedRules.isEmpty {
                Text("本轮女神心情平静，没有附加规则。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(vm.state.proposedRules, id: \.self) { asset in
                    if let rule = vm.rule(asset) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rule.name)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.purple)
                                if vm.state.proposedChangeCost > 0 {
                                    Text("变更代价 \(E2GameViewModel.formatNumber(vm.state.proposedChangeCost))🪙")
                                        .font(.caption2)
                                        .foregroundStyle(E2Theme.gold)
                                }
                            }
                            Text(rule.description)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.purple.opacity(0.4), lineWidth: 1))
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    vm.rejectRuleProposal()
                } label: {
                    Text("拒绝")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("btnRejectRules")

                E2PrimaryButton(title: "接受规则", systemImage: "checkmark.seal.fill", tint: .purple,
                                accessibilityId: "btnAcceptRules") {
                    vm.acceptRuleProposal()
                }
            }
        }
    }

    // spec §8 继续/离开
    private var continueOrLeavePanel: some View {
        VStack(spacing: 10) {
            Text("🏆 梵醉倒了！")
                .font(.title3.bold())
                .foregroundStyle(.yellow)
            E2MessageLog(messages: vm.recentLog(3))
            HStack(spacing: 10) {
                Button {
                    vm.chooseLeave()
                } label: {
                    VStack(spacing: 2) {
                        Text("收兵离开")
                            .font(.subheadline.bold())
                        Text("前往灵魂酒吧")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("btnLeave")

                Button {
                    vm.chooseContinue()
                } label: {
                    VStack(spacing: 2) {
                        Text("继续连战")
                            .font(.subheadline.bold())
                        Text("梵醒酒重来，你保持醉意")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .accessibilityIdentifier("btnContinueBattle")
            }
        }
    }

    // spec §6 灵魂酒吧
    private var soulBarPanel: some View {
        VStack(spacing: 10) {
            Text("💀 灵魂酒吧")
                .font(.title3.bold())
                .foregroundStyle(.pink)
            Text("休息醒酒 -4 · 硬币 \(vm.state.coins)🪙")
                .font(.caption)
                .foregroundStyle(.secondary)

            if vm.state.soulOffers.isEmpty {
                Text("（今夜没有灵魂现身）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(vm.state.soulOffers, id: \.self) { asset in
                if let soul = vm.soul(asset) {
                    soulCard(soul)
                }
            }

            E2PrimaryButton(title: "离开酒吧 ▶", systemImage: "door.right.hand.open", tint: .orange,
                            accessibilityId: "btnLeaveSoulBar") {
                vm.leaveSoulBar()
            }
        }
    }

    private func soulCard(_ soul: E2SoulDef) -> some View {
        let affordable = vm.state.coins >= soul.requiredCoin
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(soul.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(.pink)
                Spacer()
                Button {
                    vm.contractSoul(soul.asset)
                } label: {
                    Text("契约 \(soul.requiredCoin)🪙")
                        .font(.caption.bold())
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .disabled(!affordable)
            }
            Text(soulSummary(soul))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            if !affordable {
                Text("硬币不足")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.pink.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.pink.opacity(0.3), lineWidth: 1))
    }

    private func soulSummary(_ soul: E2SoulDef) -> String {
        var parts: [String] = []
        if let bonus = soul.passiveEffect.alcoholMaxBonus, bonus != 0 {
            parts.append("常驻：醉意上限 \(bonus > 0 ? "+" : "")\(E2GameViewModel.formatNumber(bonus))")
        }
        if let bonus = soul.passiveEffect.handLimitBonus, bonus != 0 {
            parts.append("常驻：手牌上限 +\(bonus)")
        }
        if let bonus = soul.passiveEffect.freeChangeCountBonus, bonus != 0 {
            parts.append("常驻：每轮免费重掷 +\(bonus)")
        }
        if !soul.acquireEffect.unlockDrinks.isEmpty {
            let names = soul.acquireEffect.unlockDrinks.compactMap { vm.drink($0)?.name }
            parts.append("契约即得：解锁 \(names.joined(separator: "、"))")
        }
        if !soul.acquireEffect.rankUpSkillItems.isEmpty {
            let names = soul.acquireEffect.rankUpSkillItems.compactMap { vm.skill($0)?.name }
            parts.append("契约即得：\(names.joined(separator: "、")) Rank 提升")
        }
        if !soul.acquireEffect.grantKeyItems.isEmpty {
            parts.append("契约即得：关键道具 ×\(soul.acquireEffect.grantKeyItems.count)")
        }
        if let bonus = soul.nextRoundEffect.alcoholMaxBonus, bonus != 0 {
            parts.append("下一轮：醉意上限 +\(E2GameViewModel.formatNumber(bonus))")
        }
        if let offset = soul.nextRoundEffect.requiredAlcoholOffset, offset != 0 {
            parts.append("下一轮：用卡醉意需求 \(offset > 0 ? "+" : "")\(E2GameViewModel.formatNumber(offset))")
        }
        if let mult = soul.nextRoundEffect.coinGainedMultiplier, mult != 1 {
            parts.append("下一轮：硬币收益 ×\(E2GameViewModel.formatNumber(mult))")
        }
        if soul.nextRoundEffect.drawSkillItemCount != nil {
            parts.append("下一轮：额外抽卡")
        }
        return parts.isEmpty ? "效果未知（原作词条未还原项）" : parts.joined(separator: "\n")
    }

    // spec §8 结算
    private func endPanel(victory: Bool) -> some View {
        VStack(spacing: 12) {
            Text(victory ? "🏆" : "🤢")
                .font(.system(size: 60))
            Text(victory ? "通关胜利！" : (vm.state.winner == .draw ? "双双醉倒 · 平手" : "你醉倒了"))
                .font(.title2.bold())
                .foregroundStyle(victory ? .yellow : .red)

            if let latest = vm.state.unlockedEndings.last {
                Text("🏅 \(E2GameViewModel.endingTitle(latest))")
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
            }
            Text("已解锁结局 \(vm.state.unlockedEndings.count)/\(GameData.endingThumbnails.count)")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 3) {
                statRow("关卡进度", "第 \(vm.state.levelIndex + 1) 关 · 第 \(vm.state.roundIndex + 1) 轮")
                statRow("本局胜场", "\(vm.state.levelWinCount)")
                statRow("硬币", "\(vm.state.coins)🪙")
                statRow("契约灵魂", "\(vm.state.ownedSouls.count)")
            }
            .padding(10)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 12) {
                Button("再来一局") { vm.restartSameDifficulty() }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("btnRestart")
                Button("清除存档") { vm.wipeSave() }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("btnWipeSave")
            }
        }
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit().bold())
        }
    }

    // MARK: - 手牌面板（compact 布局在底部；iPad 在右栏）

    private var handPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("酒诡手牌（\(vm.state.hand.count)/\(vm.handLimit)）")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if vm.state.modifiers.trickTax {
                    Text("诡计税生效中：用卡 -\(vm.trickTaxPerCard)🪙")
                        .font(.caption2)
                        .foregroundStyle(E2Theme.gold)
                }
            }
            if vm.state.hand.isEmpty {
                Text("（空手牌 —— 抽卡阶段或喝带 ✦ 的杯可获得）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(vm.state.hand.enumerated()), id: \.offset) { pair in
                            let index = pair.offset
                            let card = pair.element
                            let inTrickPhase = vm.state.phase == .selectTrickCard
                            let error = inTrickPhase ? vm.trickUseError(handIndex: index) : nil
                            Button {
                                vm.playTrick(handIndex: index)
                            } label: {
                                E2HandCardView(
                                    card: card,
                                    skill: vm.skill(card.asset),
                                    rank: vm.skillRank(for: card.asset),
                                    error: error,
                                    taxCost: vm.trickTaxPerCard,
                                    isLockedType: vm.state.modifiers.lockedTrickType == card.asset
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!inTrickPhase || error != nil)
                            .frame(minHeight: 44)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - 日志面板

    private var logPanel: some View {
        E2MessageLog(messages: vm.recentLog(3))
    }

    // MARK: - iPad 右栏

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                handPanel
                logPanel
            }
        }
    }
}
