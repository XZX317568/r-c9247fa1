//
//  E2RootView.swift
//  引擎 v2.1（字节码裁决版）的原生 SwiftUI 游戏界面。严格按 Engine2 的 E2Phase 驱动：
//  引擎每一步都是纯函数转移，UI 不发明额外流转，只做呈现与输入转发。
//
//  v2.1 阶段映射（spec docs/engine-v2-spec.md）：
//   playDrinkToBoard（3 杯+重掷递增费用+骰子展示）→ selectTrickCard（可连出多张）
//   → selectGlass（ping-pong，waitingOn 驱动）→（Cheer 先梵后玩家顺序结算，日志呈现）
//   → discardMode?（超限强制弃牌）→ ruleProposal（Accept/付费 Change 两键）
//   → tpCardChoice?（TP 满 3 免费 3 选 1）→ continueOrLeave → soulBar → 下一轮
//
//  布局适配：
//   - iPad / regular width：内容垂直居中分布（修复顶天留底），左牌桌+操作区、
//     右手牌与日志，最大内容宽度 ~980pt 居中，醉意条限宽 560pt
//   - iPhone 竖屏：3 杯一行，上下堆叠
//   - iPhone 横屏（vertical compact）：3 杯一行紧凑排
//

import SwiftUI

struct E2RootView: View {
    @EnvironmentObject private var vm: E2GameViewModel
    @ObservedObject private var audio = E2AudioManager.shared
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    /// 醉意条/牌桌主内容限宽（iPad 不顶天留底的关键约束之一）
    private let meterMaxWidth: CGFloat = 560
    private let contentMaxWidth: CGFloat = 900

    var body: some View {
        ZStack {
            E2Theme.background

            if hSize == .regular {
                // iPad / regular width：桌面牌局构图 ——
                // 顶部 HUD，中央「左牌桌（毛毡盘+3杯大卡） / 右操作区+手牌+日志」，
                // Spacer 上下弹性配重，视觉重心居中饱满。
                VStack(spacing: 0) {
                    hud
                        .frame(maxWidth: contentMaxWidth)
                        .padding(.top, 10)
                    Spacer(minLength: 8)
                    HStack(alignment: .top, spacing: 22) {
                        tableSection
                            .frame(maxWidth: .infinity)
                            .frame(maxHeight: 760)
                        sidePanel
                            .frame(width: 350)
                    }
                    .frame(maxWidth: contentMaxWidth)
                    .frame(maxHeight: .infinity)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            } else {
                // iPhone：上下堆叠；竖屏内容沿主轴分布，避免顶部挤压底部空白
                ScrollView {
                    VStack(spacing: 12) {
                        if vm.state.phase == .exploring {
                            // spec §6.5：探索期只保留 HUD（醉意/硬币可参考）+ 探索面板
                            hud
                            actionPanel
                        } else {
                            hud
                            goddessBanner
                            E2DialogueOverlay()
                            diceBanner
                            glassesGrid(columns: 3)
                            actionPanel
                            handPanel()
                            logPanel
                        }
                    }
                    .frame(maxWidth: vSize == .compact ? .infinity : meterMaxWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            // spec §6.5 探索模式演出浮层（item-get / TIPS / 回想 / 兔子 / 灵魂契约）
            // 按 presentation 状态而非阶段渲染：END05 楼梯摔死视频在 phase 已切 gameOver 后仍须播放；
            // 灵魂酒吧契约的祈祷视频在 soulBar 阶段也走同一浮层。
            if vm.searchPresentation != .none {
                E2SearchPresentationOverlay(vm: vm)
            }

            // 梵爆杯胜利演出（T_PRERENDER_PUKEY_CORRIDO 合成场景 mp4，audio 已 mux 为 _av）。
            // 素材缺失静默降级：立即 dismiss 不阻塞 continueOrLeave 面板。
            if vm.pendingBustCutscene {
                if let url = E2MediaLoader.shared.prerenderedMovieURL(semantic: "bartender_bust") {
                    E2CutsceneVideoOverlay(url: url) {
                        vm.dismissBustCutscene()
                        // 爆杯场景版播完 → 立绘区接 surprise 特写延续（表情视频接入；
                        // 素材缺失静默降级，绝不阻塞）
                        vm.enqueueBustAftermathEmotion()
                    }
                } else {
                    Color.black.opacity(0.001)
                        .onAppear { vm.dismissBustCutscene() }
                }
            }

            // 剧情事件全屏播放层（开场/首胜/结局等一次性事件；缺失素材静默降级）
            E2EventPlayerView(controller: vm.eventController)

            // END_090 职员表视频优先层（video_068 —— CS_EVENT_END10_00 @PlayStaffRoll 实证）。
            // 当事件队列激活的是 EVE_STAFFROLL 且素材可用时，全屏视频替代文本播放层；
            // 素材缺失静默降级（文本职员表已在播放层中呈现）。
            if vm.eventController.activeEventId == "EVE_STAFFROLL",
               let url = E2MediaLoader.shared.prerenderedMovieURL(semantic: "staffroll_ending") {
                E2CutsceneVideoOverlay(url: url) {
                    vm.eventController.skipEvent() // 视频播完即关闭职员表事件（接续 EPILOGUE）
                }
                .zIndex(3)
            }

            // 结局分流分支点浮层（地狱之门四键 / 回想二择 / 命运两键 —— CS 实证链，
            // 见 docs/剧情事件侦察.md；事件播完且队列空闲后由 VM.updateBranchOverlay 出现）
            if let overlay = vm.pendingBranchOverlay {
                E2BranchChoiceOverlay(overlay: overlay)
                    .zIndex(4)
            }

            // reverse §28（✅ 触发门已破解）：NegaPulse 负脉冲演出 —— 纯视觉，
            // 无任何玩法数值产出（TP 加倍不存在，§28 裁决证伪）。
            // 原作是材质后期效果 M_PP_NegaPulse 三轨道涟漪；2D 适配 = 屏幕暗脉冲泛红涟漪 overlay
            // （视觉近似非精确还原，标注）。fireCount 递增触发，包络 attack/hold/release
            // = DA_NegaPulse uexp 直读值（0.435/0.07/0.835，层相位 0.677，几何衰减 0.3）。
            // 不拦截输入（allowsHitTesting(false)）——演出层绝不影响出牌流程。
            if vm.state.negaPulse.fireCount > 0 {
                E2NegaPulseOverlay(fireCount: vm.state.negaPulse.fireCount,
                                   magnitude: vm.state.negaPulse.lastMagnitude)
                    .id(vm.state.negaPulse.fireCount) // 每次触发重建动画
                    .zIndex(6)
                    .allowsHitTesting(false)
            }

            // 胜利成长画面（reverse §20.4 GetLevelUpParamDiff 数据源；CS 注释实证「勝利後は必ず成長画面」）
            if vm.pendingGrowthOverlay {
                E2GrowthOverlay()
                    .zIndex(5)
            }

            // 标题画面（261207_Bacchus_fr1/fr2/fr3_loop 原作标题循环视频 —— 素材名直证）。
            // 无存档冷启动（且非截图测试）时覆盖全屏；点入触发 EVE_000 开场流。
            // 素材缺失静默降级为纯文字标题（E2TitleScreenView 内部处理）。
            if vm.showsTitleScreen {
                E2TitleScreenView {
                    vm.dismissTitleScreen()
                }
                .zIndex(10)
            }
        }
        .onAppear { vm.syncMediaPresentationOnce() }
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
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .foregroundStyle(.teal)
                    Text("TP \(E2GameViewModel.formatNumber(vm.state.tpTrack))/3")
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(.teal)
                }
                muteButton
            }

            // 醉意条限宽居中（iPad 不铺满整行的关键约束）
            HStack(spacing: 14) {
                E2AlcoholMeter(label: "你的醉意", value: vm.state.playerAlcohol, limit: vm.playerLimit,
                               color: .red, note: alcoholNote)
                E2AlcoholMeter(label: "梵的醉意", value: vm.state.bartenderAlcohol, limit: vm.state.bartenderLimit,
                               color: .purple, note: nil)
            }
            .frame(maxWidth: meterMaxWidth)
            .frame(maxWidth: .infinity)

            E2ActiveRulesRow(rules: vm.state.modifiers.activeRules) { asset in
                vm.rule(asset)?.name ?? asset
            }
        }
    }

    /// 静音开关（原作音频接入；素材缺失时静音与否无差别，按钮仍然可用）
    private var muteButton: some View {
        Button {
            audio.muted.toggle()
        } label: {
            Image(systemName: audio.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(audio.muted ? "取消静音" : "静音")
        .accessibilityIdentifier("btnMute")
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

    // MARK: - 骰子横幅（spec §2.1：开局掷一次，1stCheers 玩家先选）

    @ViewBuilder
    private var diceBanner: some View {
        // 仅在上酒/出牌阶段展示战斗开局信息；进入选杯后焦点转移给等待提示
        if vm.state.phase == .playDrinkToBoard || vm.state.phase == .selectTrickCard {
            HStack(spacing: 6) {
                Text("🎲")
                Text(vm.diceCaption)
                    .font(.caption.bold())
                if vm.state.isFirstCheer {
                    Text("揭幕战：你先选")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.teal.opacity(0.25), in: Capsule())
                }
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.white.opacity(0.06), in: Capsule())
        }
    }

    // MARK: - 牌桌（3 杯制，spec §2.2/§2.5）

    private func glassesGrid(columns: Int, large: Bool = false) -> some View {
        let spacing: CGFloat = large ? 14 : 10
        let cols = Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns)
        return LazyVGrid(columns: cols, spacing: spacing) {
            ForEach(vm.state.glasses, id: \.id) { glass in
                glassButton(glass, large: large)
            }
        }
        .animation(.spring(duration: 0.3), value: vm.state.glasses)
    }

    /// iPad 牌桌盘里的 3 杯横排：HStack 等比分配宽度，确保铺满盘宽
    private func glassesRow(large: Bool) -> some View {
        HStack(spacing: 14) {
            ForEach(vm.state.glasses, id: \.id) { glass in
                glassButton(glass, large: large)
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(.spring(duration: 0.3), value: vm.state.glasses)
    }

    /// 单杯按钮（compact 网格与 iPad 横排共用）
    private func glassButton(_ glass: E2Glass, large: Bool) -> some View {
        let targeting = vm.pendingTrickIndex != nil
        let selecting = vm.isPlayerPickTurn
        let tappable = (selecting && !glass.consumed && !vm.state.bartenderGlassIds.contains(glass.id))
            || (targeting && !glass.consumed)
        return Button {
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
                magnified: glass.alcohol != glass.baseAlcohol,
                large: large
            )
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
        .accessibilityLabel("\(glass.id + 1) 号杯")
        .accessibilityIdentifier("glass\(glass.id)")
    }

    // MARK: - 阶段操作面板

    @ViewBuilder
    private var actionPanel: some View {
        switch vm.state.phase {
        case .playDrinkToBoard:
            boardPhasePanel
        case .selectTrickCard:
            trickPhasePanel
        case .selectGlass:
            selectGlassPanel
        case .discardMode:
            discardModePanel
        case .ruleProposal:
            ruleProposalPanel
        case .tpCardChoice:
            tpCardChoicePanel
        case .continueOrLeave:
            continueOrLeavePanel
        case .exploring:
            E2SearchView(vm: vm)
        case .soulBar:
            soulBarPanel
        case .gameOver:
            endPanel(victory: false)
        case .victory:
            endPanel(victory: true)
        }
    }

    // spec §2.2 上酒
    private var boardPhasePanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.teal)
                Text("审视桌面，可付费重掷一杯（费用递增）；接受后开始对决。酒杯内容被盖住，用「查验」或喝掉揭晓。")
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

    // spec §2.3 出卡（一回合可连出多张，pass 才进选杯）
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
                    Text("打出酒诡卡（可连出多张），或不出直接选杯")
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

    // spec §2.1 ping-pong 选杯（waitingOn 驱动）
    private var selectGlassPanel: some View {
        VStack(spacing: 8) {
            if vm.state.waitingOn == .bartender {
                // 引擎内部自动推进梵，此分支仅防御性兜底（正常转瞬即逝）
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("梵在挑选…")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                .accessibilityIdentifier("bartenderPicking")
            } else if vm.isPlayerPickTurn {
                let needed = vm.playerPicksNeeded
                HStack {
                    Text(needed == 2 ? "双杯双饮：选择 2 杯（已选 \(vm.stagedGlassIds.count)/2，可再点取消）" : "轮到你 —— 选择要喝的一杯")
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
            } else {
                Text("选杯结算中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // spec §2.6 超限强制弃牌
    private var discardModePanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text("手牌超限（\(vm.state.hand.count)/\(vm.handLimit)）—— 选择弃掉 \(vm.discardNeededCount) 张")
                    .font(.subheadline.bold())
                    .foregroundStyle(.yellow)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("已选 \(vm.discardSelection.count)/\(vm.discardNeededCount) 张（点手牌选择）")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                vm.confirmDiscard()
            } label: {
                Text("确认弃牌")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(vm.discardSelection.isEmpty)
            .accessibilityIdentifier("btnConfirmDiscard")
        }
        .padding(10)
        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    // spec §2.7 规则提案（A5 证伪：只有 Accept / 付费 Change 两键）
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
                    vm.changeRuleProposal()
                } label: {
                    VStack(spacing: 2) {
                        Text("换一条")
                            .font(.subheadline.bold())
                        Text("-\(vm.famRuleChangeCost)🪙\(vm.canAffordRuleChange ? "" : "（硬币不足）")")
                            .font(.caption2)
                            .foregroundStyle(vm.canAffordRuleChange ? E2Theme.gold : .red)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(!vm.canAffordRuleChange)
                .accessibilityIdentifier("btnChangeRule")

                E2PrimaryButton(title: "接受规则", systemImage: "checkmark.seal.fill", tint: .purple,
                                accessibilityId: "btnAcceptRules") {
                    vm.acceptRuleProposal()
                }
            }
        }
    }

    // spec §2.8 TP 满 3 免费 3 选 1
    private var tpCardChoicePanel: some View {
        VStack(spacing: 10) {
            Text("⚡ 梵诡共鸣 —— 免费选一张技能卡")
                .font(.headline)
                .foregroundStyle(.teal)
            HStack(spacing: 10) {
                ForEach(Array(vm.state.tpCardOptions.enumerated()), id: \.offset) { pair in
                    let index = pair.offset
                    let asset = pair.element
                    Button {
                        vm.chooseTpCard(index)
                    } label: {
                        VStack(spacing: 5) {
                            Text("🃏")
                                .font(.title2)
                            Text(vm.skill(asset)?.name ?? asset)
                                .font(.caption.bold())
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                            Text(vm.skill(asset)?.ranks.first?.description ?? "")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(3)
                                .minimumScaleFactor(0.8)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .top)
                        .background(
                            RoundedRectangle(cornerRadius: 11)
                                .fill(Color(red: 0.16, green: 0.09, blue: 0.12))
                                .overlay(RoundedRectangle(cornerRadius: 11).stroke(.teal.opacity(0.6), lineWidth: 1.2))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tpCard\(index)")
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
                        Text("双方醒酒，重掷骰子")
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
            Text("硬币 \(vm.state.coins)🪙")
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
            HStack(spacing: 8) {
                soulIcon(soul)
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

    /// 灵魂卡绘：menuIconFlipbook（酒吧菜单头像）首帧；素材缺失降级 emoji
    private func soulIcon(_ soul: E2SoulDef) -> some View {
        let loader = E2MediaLoader.shared
        var uiImage: UIImage?
        if let menuName = soul.menuIconFlipbook {
            uiImage = loader.ghostIcon(flipbookName: menuName)
        }
        if uiImage == nil, let iconName = soul.iconFlipbook {
            uiImage = loader.ghostIcon(flipbookName: iconName)
        }
        return Group {
            if let image = uiImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            } else {
                Text("👻")
                    .font(.system(size: 22))
                    .frame(width: 34, height: 34)
            }
        }
        .accessibilityHidden(true)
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

    /// 拆出的结算标题（嵌套三目会让类型检查器超时）
    private func endTitle(victory: Bool) -> String {
        if victory { return "通关胜利！" }
        return vm.state.winner == .draw ? "双双醉倒 · 平手" : "你醉倒了"
    }

    // spec §8 结算（失败再战 vs 重开：spec §2.9）
    private func endPanel(victory: Bool) -> some View {
        VStack(spacing: 12) {
            Text(victory ? "🏆" : "🤢")
                .font(.system(size: 60))
            Text(endTitle(victory: victory))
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

            VStack(spacing: 8) {
                // spec §2.9：失败再战 —— 梵保留 trunc(×0.1) 醉意；「重开」才是全新一局
                if vm.state.winner == .goddess {
                    Button {
                        vm.retryAfterDefeat()
                    } label: {
                        VStack(spacing: 2) {
                            Text("再战（梵保留 10% 醉意）")
                                .font(.subheadline.bold())
                            Text("乘胜追击，醉意延续")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .accessibilityIdentifier("btnRetry")
                }

                HStack(spacing: 12) {
                    Button("重开") { vm.restartSameDifficulty() }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("btnRestart")
                    Button("清除存档") { vm.wipeSave() }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("btnWipeSave")
                }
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

    // MARK: - 手牌面板（compact 布局在底部横滑；iPad 在右栏纵排大卡；弃牌模式可点选）

    private func handPanel(vertical: Bool = false) -> some View {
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
                if vm.state.phase == .discardMode {
                    Text("点选要弃掉的卡")
                        .font(.caption2.bold())
                        .foregroundStyle(.red)
                }
            }
            if vm.state.hand.isEmpty {
                Text("（空手牌 —— 喝带卡的酒可被动收集）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if vertical {
                // iPad 右栏：纵排大卡，横向填满列宽，一次可全览手牌
                VStack(spacing: 8) {
                    ForEach(Array(vm.state.hand.enumerated()), id: \.offset) { pair in
                        handCardButton(index: pair.offset, card: pair.element, fullWidth: true)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(vm.state.hand.enumerated()), id: \.offset) { pair in
                            handCardButton(index: pair.offset, card: pair.element, fullWidth: false)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    /// 单张手牌的可点按钮（出卡/弃牌两种交互，横排竖排共用）
    private func handCardButton(index: Int, card: E2HandCard, fullWidth: Bool) -> some View {
        let inTrickPhase = vm.state.phase == .selectTrickCard
        let inDiscardMode = vm.state.phase == .discardMode
        let error = inTrickPhase ? vm.trickUseError(handIndex: index) : nil
        return Button {
            if inDiscardMode {
                vm.toggleDiscardSelection(index)
            } else if inTrickPhase {
                vm.playTrick(handIndex: index)
            }
        } label: {
            E2HandCardView(
                card: card,
                skill: vm.skill(card.asset),
                rank: vm.skillRank(for: card.asset),
                error: error,
                taxCost: vm.trickTaxPerCard,
                isLockedType: vm.state.modifiers.lockedTrickType == card.asset,
                isDiscardSelected: vm.discardSelection.contains(index),
                fullWidth: fullWidth
            )
        }
        .buttonStyle(.plain)
        .disabled(inDiscardMode ? false : (!inTrickPhase || error != nil))
        .frame(minHeight: 44)
    }

    // MARK: - 日志面板（Cheer 先梵后玩家的顺序结算在日志中按序呈现）

    private var logPanel: some View {
        E2MessageLog(messages: vm.recentLog(3))
    }

    // MARK: - iPad 牌桌区（毛毡盘容器：骰子横幅 + 3 杯大卡，垂直居中）

    private var tableSection: some View {
        VStack(spacing: 0) {
            diceBanner
                .padding(.top, 14)
            Spacer(minLength: 8)
            glassesRow(large: true)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.14, green: 0.05, blue: 0.10),
                                 Color(red: 0.08, green: 0.03, blue: 0.06)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(.purple.opacity(0.35), lineWidth: 1.5)
                )
        )
    }

    // MARK: - iPad 右栏（操作区 + 手牌 + 日志，上下弹性分布填满列高）

    private var sidePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            E2GoddessView(mood: vm.goddessMood, emotionCue: vm.goddessEmotionCue, onEmotionFinished: { vm.finishEmotionCue() }, height: 170, bartenderDrunkRatio: vm.state.bartenderLimit > 0 ? vm.state.bartenderAlcohol / vm.state.bartenderLimit : 0)
                .background(E2Theme.cardFill, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("goddessPanel")
            E2DialogueOverlay()
            actionPanel
            Spacer(minLength: 4)
            handPanel(vertical: true)
            Spacer(minLength: 4)
            logPanel
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// iPhone 顶部横幅立绘区（素材缺失时降级为矮 emoji 行，不占太多纵向空间）
    private var goddessBanner: some View {
        E2GoddessView(mood: vm.goddessMood, emotionCue: vm.goddessEmotionCue, onEmotionFinished: { vm.finishEmotionCue() }, height: 110, bartenderDrunkRatio: vm.state.bartenderLimit > 0 ? vm.state.bartenderAlcohol / vm.state.bartenderLimit : 0)
            .background(E2Theme.cardFill, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("goddessBanner")
    }
}

// MARK: - 结局分流分支点选择浮层（2026-12-12 结局分流 —— CS 实证链）

/// 分支点选择浮层：黑底全屏 + 分支键。
/// 文案按 CS 脚本选择支键名语义直译（EVE_120_CHOICE_* / EVE_220 / EVE_240 实证）。
private struct E2BranchChoiceOverlay: View {
    @EnvironmentObject private var vm: E2GameViewModel
    let overlay: E2BranchOverlay

    var body: some View {
        ZStack {
            Color.black.opacity(0.88).ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                switch overlay {
                case .hellgateChoice:
                    Text("「你要怎么选呢，达令？」")
                        .font(.headline.bold())
                        .foregroundStyle(.purple)
                        .padding(.bottom, 6)
                    branchButton(title: "让我们继续吧", subtitle: "继续下一场胜负（続きがしたい）", id: "btnHellgateContinue", prominent: true) {
                        vm.chooseHellgateContinue()
                    }
                    branchButton(title: "我想打开门", subtitle: "离开地狱，重返繁星之下（扉を開けたい）", id: "btnHellgateDoor") {
                        vm.chooseHellgateDoor()
                    }
                    if vm.hellgateCanCloseHell {
                        branchButton(title: "我想关闭地狱", subtitle: "直面过往，终结这一切（地獄を閉じたい）", id: "btnHellgateCloseHell") {
                            vm.chooseHellgateCloseHell()
                        }
                    }
                    branchButton(title: "再想想吧", subtitle: "继续探索酒吧（探索を続ける）", id: "btnHellgateExplore") {
                        vm.chooseHellgateExplore()
                    }
                case .hellRecallChoice:
                    Text("灵魂承受住了回想。但门后还有答案。")
                        .font(.headline.bold())
                        .foregroundStyle(.purple)
                        .padding(.bottom, 6)
                    branchButton(title: "继续前进", subtitle: "走向更深的地方 —— LEVEL4（原作：@StartMainGame LevelAdvanced）", id: "btnRecallProceed", prominent: true) {
                        vm.chooseHellRecallProceed()
                    }
                    branchButton(title: "就在此终结", subtitle: "直面内心的地狱 —— END_070（原作 CASE ResultIndex == 2 实证）", id: "btnRecallEndNow") {
                        vm.chooseHellRecallEndNow()
                    }
                case .fateChoice:
                    Text("「用这杯酒，选择命运吧。」")
                        .font(.headline.bold())
                        .foregroundStyle(.purple)
                        .padding(.bottom, 6)
                    branchButton(title: "封闭地狱", subtitle: "女神重临 —— END_080 GODDESS REGAINED", id: "btnFateSeal", prominent: true) {
                        vm.chooseFateSeal()
                    }
                    branchButton(title: "继续地狱", subtitle: "失乐园 —— END_090 PARADISE LOST（职员表与尾声）", id: "btnFateContinue") {
                        vm.chooseFateContinueHell()
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 40)
        }
        .accessibilityIdentifier("branchChoiceOverlay")
    }

    private func branchButton(title: String, subtitle: String, id: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        // 修复（2026-12-13 CI）：.buttonStyle(prominent ? .borderedProminent : .bordered) 不可编译 ——
        // Swift implicit member 在 ternary 中无公共具体类型。用 Group + if/else 分支（Group 闭包是 @ViewBuilder）。
        let label = VStack(spacing: 3) {
            Text(title)
                .font(.subheadline.bold())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(prominent ? .white.opacity(0.75) : .secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 52)
        return Group {
            if prominent {
                Button(action: action) { label }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .accessibilityIdentifier(id)
            } else {
                Button(action: action) { label }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(id)
            }
        }
    }
}



// MARK: - 胜利成长画面（reverse §20.4 —— 勝利後は必ず成長画面 CS 注释实证）

/// 成长画面：展示 LevelUpParamDiff 六项参数差分（升级前 → 升级后），
/// 与现有分支浮层同风格（黑底 + 紫色点缀 + bordered 按钮）。
/// 数据源：state.growthReport（reverse §20.4 GetLevelUpParamDiff 实证语义）。
private struct E2GrowthOverlay: View {
    @EnvironmentObject private var vm: E2GameViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.9).ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer()
                if let diff = vm.state.growthReport {
                    Text("成长")
                        .font(.title2.bold())
                        .foregroundStyle(.orange)
                    Text("LEVEL \(diff.fromLevel) → \(diff.toLevel)")
                        .font(.headline.bold())
                        .foregroundStyle(.purple)
                    VStack(spacing: 8) {
                        growthRow(label: "醉意上限", range: diff.alcoholMax)
                        growthRow(label: "手牌上限", range: diff.handLimit)
                        growthRow(label: "初始诡卡", range: diff.trickCount)
                        growthRow(label: "残机（LP）", range: diff.lp)
                        growthRow(label: "灵魂容量", range: diff.soulCapacity)
                        growthRow(label: "灵魂种类", range: diff.soulVariety)
                    }
                    .padding(.horizontal, 48)
                    Text("经验累计 \(vm.state.totalXP)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    vm.dismissGrowth()
                } label: {
                    Text("继续")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .padding(.horizontal, 48)
                .padding(.bottom, 24)
                .accessibilityIdentifier("btnGrowthDismiss")
            }
        }
        .accessibilityIdentifier("growthOverlay")
    }

    @ViewBuilder
    private func growthRow(label: String, range: E2LevelUpParamDiff.ParamRange) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            if range.to != range.from {
                Text("\(range.from) → \(range.to)")
                    .font(.subheadline.bold())
                    .foregroundStyle(.green)
                Text("+\(range.to - range.from)")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
            } else {
                Text("\(range.to)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 标题画面（261207_Bacchus_fr1/fr2/fr3_loop 原作标题循环 —— 素材名直证）

/// 全屏标题：loop 视频池循环轮换（E2EmotionLayerView loop 模式复用——AVQueuePlayer 池轮换）；
/// 素材缺失（未放入 Documents/media/movies）时纯文字+渐变降级。点按任意处进入游戏。
private struct E2TitleScreenView: View {
    let onEnter: () -> Void
    @State private var loopURLs: [URL] = []

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !loopURLs.isEmpty {
                E2EmotionLayerView(urls: loopURLs, mode: .loop)
                    .ignoresSafeArea()
            } else {
                // 素材缺失降级：暗紫渐变底（标注 —— fr3 未转换时池内仅 fr1/fr2/color，不阻塞）
                LinearGradient(colors: [Color(red: 0.16, green: 0.06, blue: 0.14), .black],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            VStack(spacing: 18) {
                Spacer()
                Text("PUKEY GODDESS")
                    .font(.system(size: 34, weight: .black, design: .serif))
                    .foregroundStyle(.white.opacity(0.95))
                    .shadow(color: .purple.opacity(0.8), radius: 12)
                Text("SHOT TRICK")
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .foregroundStyle(.purple.opacity(0.9))
                    .shadow(color: .black, radius: 6)
                Spacer()
                Text("— 轻触进入酒吧 —")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.bottom, 60)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onEnter() }
        .accessibilityIdentifier("titleScreen")
        .onAppear {
            loopURLs = E2MediaLoader.shared.titleLoopMovieURLs()
        }
    }
}
