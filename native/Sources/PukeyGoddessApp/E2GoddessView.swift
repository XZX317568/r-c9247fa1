//
//  E2GoddessView.swift
//  梵（女神）立绘区 —— 按游戏状态播放 flipbook 帧动画。
//
//  素材接入（版权边界）：flipbook 帧序列不进 git。用户在本地把
//  转换产物放进 app 容器 Documents/media/flipbooks/PF_FAM_*/，
//  找不到素材时整组视图静默降级为 emoji 占位（🍺，与全局美术占位风格一致）。
//
//  状态映射（语义猜测级别见 docs/素材接入指南.md）：
//   standby  → PF_FAM_STANDBY_A_TYPEC_02_FRONT   确定（命名 STANDBY）
//   cheers   → PF_FAM_CHEERS_A_TYPEA             确定（命名 CHEERS = 干杯）
//   win      → PF_FAM_WIN_A_TYPEA_FRONT          确定（命名 WIN；玩家胜利结算）
//   puke     → PF_FAM_PUKE_A_02_FRONT            高置信（命名 PUKE = 呕吐；玩家醉倒败北）
//   trick    → PF_FAM_TRICK_TYPE-CARD            中置信（梵技发动时的演出）
//

import SwiftUI
import UIKit

/// 梵的演出状态
enum E2GoddessMood {
    case standby
    case cheers
    case win
    case puke
    case trick

    var flipbookName: String {
        switch self {
        case .standby: return "PF_FAM_STANDBY_A_TYPEC_02_FRONT"
        case .cheers: return "PF_FAM_CHEERS_A_TYPEA"
        case .win: return "PF_FAM_WIN_A_TYPEA_FRONT"
        case .puke: return "PF_FAM_PUKE_A_02_FRONT"
        case .trick: return "PF_FAM_TRICK_TYPE-CARD"
        }
    }

    var fallbackEmoji: String {
        switch self {
        case .standby: return "🍺"
        case .cheers: return "🍻"
        case .win: return "😏"
        case .puke: return "🤢"
        case .trick: return "🃏"
        }
    }
}

struct E2GoddessView: View {
    let mood: E2GoddessMood
    /// 立绘区高度（iPad 右栏与 iPhone 横幅用不同尺寸）
    var height: CGFloat = 150

    @StateObject private var player = E2FlipbookPlayer()

    var body: some View {
        ZStack {
            if player.hasMedia {
                if let frame = player.currentFrame {
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFit()
                        .frame(height: height)
                        .clipped()
                        .accessibilityLabel("梵的立绘")
                } else {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .onAppear { player.play(mood: mood) }
        .onChange(of: mood) { _, newMood in player.play(mood: newMood) }
    }

    /// 占位降级：emoji + 渐变底，与全局占位美术风格一致
    private var placeholder: some View {
        Text(mood.fallbackEmoji)
            .font(.system(size: height * 0.45))
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

/// flipbook 帧播放器：Timer 驱动，循环播放；素材缺失时 hasMedia=false（视图层降级）。
/// 注意：帧数 × fps 来源于原作 frames.json（24fps），解码在后台线程执行避免卡顿。
final class E2FlipbookPlayer: ObservableObject {
    @Published private(set) var currentFrame: UIImage?
    @Published private(set) var hasMedia = false

    private var timer: Timer?
    private var frames: [UIImage] = []
    private var fps: Double = 24
    private var index = 0
    private var generation = 0

    func play(mood: E2GoddessMood) {
        generation += 1
        let gen = generation
        stop()
        currentFrame = nil
        let loader = E2MediaLoader.shared
        guard loader.isAvailable, let flipbook = loader.flipbook(named: mood.flipbookName) else {
            hasMedia = false
            return
        }
        fps = flipbook.fps > 0 ? flipbook.fps : 24
        // 后台解码帧序列，完成后回主线程启动定时器
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let images = loader.flipbookImages(flipbook)
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                self.frames = images
                self.hasMedia = !images.isEmpty
                self.index = 0
                self.currentFrame = images.first
                self.startTimer()
            }
        }
    }

    private func startTimer() {
        guard !frames.isEmpty else { return }
        let interval = 1.0 / fps
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, !self.frames.isEmpty else { return }
            self.index = (self.index + 1) % self.frames.count
            self.currentFrame = self.frames[self.index]
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        frames = []
    }

    deinit {
        timer?.invalidate()
    }
}
