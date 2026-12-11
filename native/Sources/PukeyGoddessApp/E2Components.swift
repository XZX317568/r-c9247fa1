//
//  E2Components.swift
//  v2 UI shared components: 暗黑酒馆风格的醉意条、酒杯卡片、手牌卡片、
//  消息区、规则修饰图标。沿用 v1 的暗红紫渐变语言，提升密度与质感。
//

import SwiftUI

// MARK: - 颜色与样式

enum E2Theme {
    static let backgroundTop = Color(red: 0.11, green: 0.04, blue: 0.07)
    static let backgroundBottom = Color(red: 0.03, green: 0.01, blue: 0.03)
    static let accent = Color.orange
    static let goddess = Color.purple
    static let cardFill = Color.white.opacity(0.07)
    static let cardStroke = Color.white.opacity(0.14)
    static let gold = Color(red: 0.95, green: 0.75, blue: 0.25)

    static var background: some View {
        LinearGradient(colors: [backgroundTop, backgroundBottom], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

// MARK: - 醉意条（渐变色）

struct E2AlcoholMeter: View {
    let label: String
    let value: Double
    let limit: Double
    let color: Color
    var note: String? = nil

    private var fraction: Double {
        min(1.2, value / max(limit, 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(.caption.bold())
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.teal)
                }
                Spacer()
                Text("\(E2GameViewModel.formatNumber(value))/\(E2GameViewModel.formatNumber(limit))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(value >= limit ? .red : .primary)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: fraction >= 1 ? [.red, Color(red: 0.9, green: 0.1, blue: 0.2)] : [color.opacity(0.7), color],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * min(1, fraction)))
                        .animation(.spring(duration: 0.45), value: fraction)
                }
            }
            .frame(height: 10)
        }
    }
}

// MARK: - 酒杯卡片

struct E2GlassCard: View {
    let glass: E2Glass
    let drink: E2DrinkDef?
    /// 是否展示内容（揭晓/喝掉后）
    let faceUp: Bool
    var isPlayerPicked: Bool = false
    var isBartenderPicked: Bool = false
    var isStaged: Bool = false
    var isTargetable: Bool = false
    var magnified: Bool = false
    /// iPad 等宽屏用大杯：emoji/行高放大一档，compact 布局保持默认 nil
    var large: Bool = false

    private var alcoholRatio: Double {
        min(1.0, (glass.alcohol) / 10.0)
    }

    private var liquidColor: Color {
        Color(hue: max(0, 0.09 - alcoholRatio * 0.09), saturation: 0.75, brightness: 0.55 + alcoholRatio * 0.25)
    }

    var body: some View {
        VStack(spacing: large ? 8 : 3) {
            ZStack {
                Text(glass.revealed || faceUp ? "🍷" : "🥃")
                    .font(.system(size: large ? 72 : 34))
                if faceUp, let drink {
                    // 酒液色晕：度数越高越红
                    Circle()
                        .fill(liquidColor.opacity(0.45))
                        .frame(width: 40, height: 40)
                        .offset(y: 2)
                        .blendMode(.plusLighter)
                }
            }

            if glass.consumed {
                Text("已喝掉")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if faceUp, let drink {
                Text(drink.name)
                    .font(.caption2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(E2GameViewModel.formatNumber(glass.alcohol)) 度\(magnified ? " ×" : "")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.orange)
            } else {
                Text("\(glass.id + 1) 号杯")
                    .font(.caption2)
                Text("未知")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 2) {
                if isBartenderPicked {
                    Text("梵")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.purple.opacity(0.4), in: Capsule())
                }
                if isPlayerPicked || isStaged {
                    Text("你")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.4), in: Capsule())
                }
                if !faceUp, !glass.consumed, glass.specialSkill != nil {
                    Text("✦")
                        .font(.system(size: 9))
                        .foregroundStyle(.teal)
                }
            }
            .frame(height: 14)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: large ? 210 : 96)
        .padding(.vertical, large ? 16 : 8)
        .padding(.horizontal, 2)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isStaged || isPlayerPicked ? Color.orange.opacity(0.18) : E2Theme.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(glassStrokeColor, lineWidth: isStaged || isPlayerPicked ? 2 : 1)
                )
        )
        .opacity(glass.consumed ? 0.35 : 1)
    }

    private var glassStrokeColor: Color {
        if isStaged || isPlayerPicked { return Color.orange }
        if isTargetable { return Color.teal.opacity(0.7) }
        return E2Theme.cardStroke
    }
}

// MARK: - 手牌卡片

struct E2HandCardView: View {
    let card: E2HandCard
    let skill: E2PlayerSkillDef?
    let rank: Int
    let error: String?
    let taxCost: Int
    var isLockedType: Bool = false
    /// spec §2.6 弃牌模式：玩家已点选待弃
    var isDiscardSelected: Bool = false
    /// iPad 侧栏纵排模式：卡片横向填满列宽、不限定高宽比
    var fullWidth: Bool = false

    private var isPassive: Bool { skill?.passive == true }

    /// 拆出的标题计算（Swift 类型检查器对嵌套三目+插值大表达式会超时）
    private var cardTitle: String {
        if card.faceDown { return "背面朝上" }
        return skill?.name ?? card.asset
    }

    private var cardIcon: String {
        if card.faceDown { return "🂠" }
        return isPassive ? "🫀" : "🃏"
    }

    private var rankDescription: String {
        guard let skill, skill.ranks.indices.contains(rank) else { return skill?.ranks.first?.description ?? "" }
        return skill.ranks[rank].description
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(cardIcon)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(cardTitle)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    if isPassive, let remaining = card.remainingTurns {
                        Text("被动 · 剩 \(remaining) 回合")
                            .font(.caption2)
                            .foregroundStyle(.pink)
                    } else if !card.faceDown, let skill, skill.ranks.count > 1 {
                        Text("Rank \(rank + 1)/\(skill.ranks.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                }
                Spacer(minLength: 0)
            }

            if card.faceDown {
                Text("障眼洗牌：不可用")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(rankDescription)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if taxCost > 0 && !isPassive {
                Text("诡计税 -\(taxCost)🪙")
                    .font(.caption2.bold())
                    .foregroundStyle(E2Theme.gold)
            }

            if let error {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else if isLockedType {
                Text("限制：本回合指定卡种")
                    .font(.caption2)
                    .foregroundStyle(.teal)
            }
        }
        .padding(9)
        .frame(width: fullWidth ? nil : 148, height: fullWidth ? nil : 128, alignment: .topLeading)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .background(
            RoundedRectangle(cornerRadius: 11)
                .fill(cardFillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 11)
                        .stroke(cardStrokeColor, lineWidth: isDiscardSelected ? 2 : 1.2)
                )
        )
        .opacity(error != nil || card.faceDown ? 0.55 : 1)
    }

    /// 填充色（拆出的计算属性：嵌套三目在 ViewBuilder 闭包里会让类型检查器超时）
    private var cardFillColor: Color {
        if isDiscardSelected { return Color.red.opacity(0.25) }
        if error == nil && !card.faceDown { return Color(red: 0.16, green: 0.09, blue: 0.12) }
        return Color.white.opacity(0.04)
    }

    private var cardStrokeColor: Color {
        if isDiscardSelected { return Color.red }
        if error != nil || card.faceDown { return Color.white.opacity(0.1) }
        return isPassive ? Color.pink.opacity(0.4) : Color.orange.opacity(0.5)
    }
}

// MARK: - 消息区

struct E2MessageLog: View {
    let messages: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(messages.enumerated()), id: \.offset) { pair in
                Text(pair.element)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(pair.offset == messages.count - 1 ? 0.95 : 0.55))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - 规则修饰图标条

struct E2ActiveRulesRow: View {
    let rules: [String]
    let nameOf: (String) -> String

    var body: some View {
        if rules.isEmpty {
            EmptyView()
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(rules, id: \.self) { asset in
                        Text("⚜ \(nameOf(asset))")
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.purple.opacity(0.28), in: Capsule())
                            .overlay(Capsule().stroke(.purple.opacity(0.5), lineWidth: 1))
                    }
                }
            }
        }
    }
}

// MARK: - 通用大按钮

struct E2PrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .orange
    /// XCUITest 截图管线用：稳定的无障碍标识，默认 nil 不改变任何现有行为
    var accessibilityId: String? = nil
    let action: () -> Void

    init(title: String, systemImage: String? = nil, tint: Color = .orange,
         accessibilityId: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.accessibilityId = accessibilityId
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        .accessibilityIdentifier(accessibilityId ?? "")
    }
}
