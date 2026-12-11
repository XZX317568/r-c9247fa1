//
//  RootView.swift
//  Minimal playable SwiftUI table UI. Art is placeholder emoji/gradients —
//  phase 1 is about the playable core loop, not visuals.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var vm: GameViewModel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.04, blue: 0.05), Color(red: 0.02, green: 0.01, blue: 0.02)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    header
                    meters
                    messageBox
                    content
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("地狱酒馆 · PUKEY GODDESS")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text("第 \(vm.state.levelIndex + 1) 关 · 第 \(vm.state.roundIndex + 1) 轮 · 回合 \(vm.state.turnCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "bitcoinsign.circle.fill")
                    .foregroundStyle(.yellow)
                Text("\(vm.state.coins)")
                    .font(.subheadline.monospacedDigit())
            }
        }
    }

    private var meters: some View {
        VStack(spacing: 6) {
            AlcoholMeter(label: "你的醉意", value: vm.state.playerAlcohol, limit: vm.state.playerLimit,
                         color: .red, extra: vm.state.toleranceShield > 0 ? "护盾 \(vm.state.toleranceShield)" : nil)
            AlcoholMeter(label: "女神醉意", value: vm.state.goddessAlcohol, limit: vm.state.goddessLimit,
                         color: .purple, extra: nil)
        }
    }

    private var messageBox: some View {
        Text(vm.state.lastMessage)
            .font(.callout)
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var content: some View {
        switch vm.state.phase {
        case .intro:
            introView
        case .choose, .reveal, .result:
            tableView
        case .shop:
            shopView
        case .gameOver:
            endView(title: "你醉倒了", icon: "🤢", tint: .red)
        case .victory:
            endView(title: "通关胜利！", icon: "🏆", tint: .yellow)
        }
    }

    // MARK: - intro

    private var introView: some View {
        VStack(spacing: 16) {
            Text("🍸")
                .font(.system(size: 72))
            Text("与地狱女神的酒杯对决")
                .font(.title3.bold())
            Text("挑选酒杯、操控酒精、别先醉倒。赢下全部关卡即可解锁结局。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(action: vm.flipCoinAndStart) {
                Label("掷硬币开局", systemImage: "circle.hexagongrid.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)

            HStack(spacing: 12) {
                Button("普通模式") { vm.newGame(difficulty: .normal) }
                    .buttonStyle(.bordered)
                Button("困难模式") { vm.newGame(difficulty: .hard) }
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
        }
        .padding(.top, 24)
    }

    // MARK: - table

    private var tableView: some View {
        VStack(spacing: 14) {
            if let flip = vm.coinFlip, vm.state.turnCount == 1 {
                Text("🪙 硬币：\(flip.firstTurn == .player ? "你先手" : "女神先手")")
                    .font(.caption.bold())
                    .padding(6)
                    .background(.yellow.opacity(0.15), in: Capsule())
            }

            glassRow
            skillRow
            actionArea
        }
    }

    private var glassRow: some View {
        HStack(spacing: 12) {
            ForEach(vm.state.glasses, id: \.id) { glass in
                glassCard(glass)
            }
        }
    }

    private func glassCard(_ glass: TableGlass) -> some View {
        let isGoddess = glass.id == vm.state.goddessGlass
        let isSelected = glass.id == vm.state.selectedGlass
        return Button {
            vm.selectGlass(glass.id)
        } label: {
            VStack(spacing: 4) {
                Text(glass.revealed ? "🍷" : "🥃")
                    .font(.system(size: 40))
                if glass.revealed {
                    Text(glass.name)
                        .font(.caption2.bold())
                    Text("酒精 \(glass.alcohol >= 0 ? "+" : "")\(glass.alcohol)\(glass.multiplied ? " ×2" : "")")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("第 \(glass.id + 1) 号杯")
                        .font(.caption2)
                    Text("未知")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if isGoddess {
                    Text("🔒 女神锁定")
                        .font(.caption2)
                        .foregroundStyle(.purple)
                } else if glass.attachedSkill != nil {
                    Text("✦ 附技能")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? Color.orange.opacity(0.25) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isSelected ? Color.orange : Color.white.opacity(0.12), lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(vm.state.phase != .choose || vm.state.currentTurn != .player || isGoddess)
    }

    private var skillRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("技能手牌（\(vm.state.playerHandSkills.count)/4）")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(vm.state.playerHandSkills.enumerated()), id: \.offset) { pair in
                        Button {
                            vm.useSkill(pair.element)
                        } label: {
                            Text("🃏 \(vm.skillName(pair.element))")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(.teal.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.state.phase != .choose || vm.state.currentTurn != .player)
                    }
                    if vm.state.playerHandSkills.isEmpty {
                        Text("（空手牌 — 喝下带 ✦ 的酒杯可获得新技能）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionArea: some View {
        switch vm.state.phase {
        case .choose:
            if vm.state.currentTurn == .goddess {
                Button(action: vm.giveTurnToPlayer) {
                    Text("女神落杯完毕，轮到你 ▶")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
            } else {
                Button(action: vm.confirm) {
                    Text("确认并揭晓 🍻")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(vm.state.selectedGlass == nil)
            }
        case .reveal:
            Button(action: vm.reveal) {
                Text("干杯！揭晓结果")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        case .result:
            Button(action: vm.nextRound) {
                Text("进入下一回合 ▶")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        default:
            EmptyView()
        }
    }

    // MARK: - shop

    private var shopView: some View {
        VStack(spacing: 14) {
            Text("💀 灵魂酒吧补给")
                .font(.title3.bold())
            Text("硬币 \(vm.state.coins) · 契约灵魂可解锁新酒或提升酒量上限")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(vm.state.shopOffers, id: \.self) { asset in
                if let soul = vm.soul(asset) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(soul.name).font(.subheadline.bold())
                            Text(soul.unlockDrinks.isEmpty ? "酒量上限 +1" : "解锁 \(soul.unlockDrinks.count) 种新酒")
                                .font(.caption2)
                                .foregroundStyle(.teal)
                        }
                        Spacer()
                        Button {
                            vm.buySoul(asset)
                        } label: {
                            Text("契约 \(soul.requiredCoin)🪙")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.yellow)
                        .disabled(vm.state.coins < soul.requiredCoin)
                    }
                    .padding(10)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if vm.state.shopOffers.isEmpty {
                Text("（本店暂无新的灵魂可契约）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button(action: vm.leaveShop) {
                Text("补给完成，进入下一关 ▶")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
    }

    // MARK: - endings

    private func endView(title: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 14) {
            Text(icon).font(.system(size: 64))
            Text(title).font(.title2.bold()).foregroundStyle(tint)

            let endings = vm.state.unlockedEndings
            if let latest = endings.last,
               let info = GameData.endingThumbnails.first(where: { $0.id == latest }) {
                Text("🏅 解锁结局：\(info.title)")
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
            }
            Text("已解锁结局 \(endings.count)/\(GameData.endingThumbnails.count)")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("再来一局") { vm.newGame(difficulty: vm.state.difficulty) }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                Button("清除存档") { vm.wipeSave() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(.top, 20)
    }
}

struct AlcoholMeter: View {
    let label: String
    let value: Int
    let limit: Int
    let color: Color
    let extra: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption)
                if let extra {
                    Text(extra).font(.caption2).foregroundStyle(.teal)
                }
                Spacer()
                Text("\(value)/\(limit)").font(.caption.monospacedDigit())
            }
            ProgressView(value: Double(value), total: Double(max(limit, 1)))
                .tint(color)
        }
    }
}
