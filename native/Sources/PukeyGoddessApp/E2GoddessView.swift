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
    /// 一次性表情演出指令（nil = 无；ViewModel 队列驱动）。
    /// 播完/素材缺失立刻回调 finishEmotionCue 让队列推进。
    var emotionCue: E2GameViewModel.E2EmotionCue?
    var onEmotionFinished: (() -> Void)?
    /// 立绘区高度（iPad 右栏与 iPhone 横幅用不同尺寸）
    var height: CGFloat = 150
    /// 梵醉意占上限比例（0~1，VM 注入）。puke_warning 前兆循环接入条件：
    /// ≥0.6 阈值档（任务决策·推断 —— 原作无 CS/字节码证据，fam-emotion-mapping video_044
    /// 「捂嘴强忍循环」bestUse=呕吐前兆插入/高醉意警戒 为素材语义级证据，触发频率为移植推断）。
    var bartenderDrunkRatio: Double = 0

    @StateObject private var player = E2FlipbookPlayer()
    /// 待机循环池（首次进入 standby 且素材已烘焙时随机抽取乱序；进入后固定轮换）。
    /// 低电量模式不使用视频（AVPlayer 硬解持续耗电，退回 flipbook 降级链）。
    @State private var idleVideoURLs: [URL] = []
    /// puke_warning 前兆循环展示中（video_044 捂嘴强忍，1s 循环段 —— 叠在待机层上短暂展示）
    @State private var pukeWarningActive = false
    /// 前兆抽查计时器（5s 一档 · 25% 概率 —— 推断：原作无证据，取「偶发可见不喧宾夺主」节奏）
    @State private var pukeWarningTimer: Timer?
    /// 醉意比例的引用盒（Timer 闭包捕获 struct 快照会冻结 var 值 —— 盒内读最新值）。
    /// 用 @StateObject 保持跨 render 同一实例（@State 持有 class 亦可，但语义上状态对象更明确）。
    @StateObject private var drunkRatioBox = E2DrunkRatioBox()

    /// 低电量模式：视频路径整体关闭（性能约束——省电模式降级 flipbook/emoji）
    private var lowPowerMode: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// 当前待播一次性演出 URL（素材缺失 = nil → 立刻走降级并完成队列项）
    private var activeEmotionURL: URL? {
        guard let cue = emotionCue else { return nil }
        return E2MediaLoader.shared.famEmotionMovieURL(semantic: cue.semantic)
    }

    var body: some View {
        ZStack {
            // 底层：flipbook/emoji（现有行为原样保留，表情视频在其上层叠加/替换）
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

            // 一次性表情演出（优先级最高，黑底视频覆盖立绘区——素材缺失不创建即降级）
            if let cue = emotionCue, let url = activeEmotionURL, !lowPowerMode {
                E2EmotionLayerView(urls: [url], mode: .once) {
                    onEmotionFinished?()
                }
                .id(cue.generation) // generation 变化强制重建重播
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .accessibilityLabel("梵的表情演出")
            } else if emotionCue == nil, mood == .standby, !idleVideoURLs.isEmpty, !lowPowerMode {
                // 待机活立绘：STANDBY 循环池轮换（video_014~028+030 乱序循环；
                // 首尾帧连续性实测近似无缝——手绘 idle 轻微摆动被循环衔接掩盖，
                // 且池轮换天然分散注意力，见 docs/表情视频接入报告）
                ZStack {
                    E2EmotionLayerView(urls: idleVideoURLs, mode: .loop)
                    // puke_warning 呕吐前兆（video_044 捂嘴强忍循环，fam-emotion-mapping 中置信语义；
                    // 触发条件为移植推断：醉意 ≥0.6 时每 5s 25% 偶发，展示 2.4s 后回待机——
                    // 原作触发节奏无 CS/字节码证据，标注推断）
                    if pukeWarningActive,
                       let warnURL = E2MediaLoader.shared.famEmotionMovieURL(semantic: "puke_warning") {
                        E2EmotionLayerView(urls: [warnURL], mode: .loop)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .accessibilityLabel("梵的待机动画")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .onAppear {
            player.play(mood: mood)
            prepareIdlePool()
            finishEmotionIfMissing()
            drunkRatioBox.value = bartenderDrunkRatio
            startPukeWarningTimer()
        }
        .onDisappear {
            pukeWarningTimer?.invalidate()
            pukeWarningTimer = nil
        }
        .onChange(of: mood) { _, newMood in player.play(mood: newMood) }
        .onChange(of: bartenderDrunkRatio) { _, newRatio in drunkRatioBox.value = newRatio }
        .onChange(of: emotionCue) { _, _ in finishEmotionIfMissing() }
    }

    /// puke_warning 前兆抽查（条件/频率均为移植推断 —— 原作无证据）：
    /// 醉意 ≥0.6 且待机展示中，每 5s 25% 概率展示 2.4s 捂嘴强忍循环。
    /// 素材缺失时静默不触发（famEmotionMovieURL 返回 nil —— 降级约束）。
    private func startPukeWarningTimer() {
        pukeWarningTimer?.invalidate()
        pukeWarningTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { _ in
            Task { @MainActor in
                // 醉意/状态经引用盒读最新值（闭包捕获的 struct 快照内 var 是冻结副本）
                guard drunkRatioBox.value >= 0.6, mood == .standby, emotionCue == nil,
                      !lowPowerMode, !pukeWarningActive,
                      E2MediaLoader.shared.famEmotionMovieURL(semantic: "puke_warning") != nil else { return }
                guard Double.random(in: 0..<1) < 0.25 else { return }
                withAnimation(.easeInOut(duration: 0.25)) { pukeWarningActive = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                    withAnimation(.easeInOut(duration: 0.25)) { pukeWarningActive = false }
                }
            }
        }
    }

    /// 待机池准备：只取已烘焙 keyed 的（loader 已过滤）；乱序一次固定（每次进入 standby 不重洗，
    /// 避免 onAppear 抖动——乱序新鲜感靠重启 app 自然获得，战斗中 loop 轮换已足够多样）。
    private func prepareIdlePool() {
        guard idleVideoURLs.isEmpty else { return }
        idleVideoURLs = E2MediaLoader.shared.famIdleMovieURLs().shuffled()
    }

    /// 素材缺失的表情演出立即完成（不创建视频层，队列不阻塞——降级约束）
    private func finishEmotionIfMissing() {
        guard emotionCue != nil, activeEmotionURL == nil || lowPowerMode else { return }
        // 延迟到下一 runloop 避免在 view update 周期内修改 @Published
        DispatchQueue.main.async { onEmotionFinished?() }
    }

    /// 占位降级：emoji + 渐变底，与全局占位美术风格一致
    private var placeholder: some View {
        Text(mood.fallbackEmoji)
            .font(.system(size: height * 0.45))
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

/// 醉意比例引用盒（puke_warning 抽查计时器读最新值 —— 闭包冻结副本问题规避）
final class E2DrunkRatioBox: ObservableObject {
    @Published var value = 0.0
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
