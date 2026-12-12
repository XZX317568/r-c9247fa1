//
//  E2EmotionPlayer.swift
//  表情视频播放器（立绘区内嵌，非全屏 cutscene）。
//
//  与 E2CutsceneVideoOverlay 的区别：
//   - 内嵌在立绘区（aspectFill 填满立绘框，黑底与深色 UI 背景融合）
//   - 支持循环（AVPlayerLooper，待机 idle 轮换池）与单次（one-shot 触发演出）两种模式
//   - AVPlayer 实例复用：队列播放器+looper 常驻，切换素材只换 item 不新建 player
//   - 抠像在离线烘焙完成（tools/bake_emotion_videos.sh），运行时零成本
//   - 音频：表情源视频内嵌静音占位 AAC 轨，保留无害；若日后离线 mux 真音频，
//     探测链自动命中 _keyed_av，播放端零分支
//
//  性能/降级：
//   - 低电量模式（ProcessInfo.isLowPowerModeEnabled）由 E2GoddessView 判定，
//     整体不走视频路径（退回 flipbook/emoji）——视频硬解持续耗电不值得在
//     省电模式下维持「活」效果
//

import SwiftUI
import UIKit
import AVFoundation

/// 表情视频播放模式
enum E2EmotionPlayMode: Equatable {
    /// 循环轮换播放一个 URL 池（待机 idle）。池内素材顺序轮换、单个无缝循环。
    case loop
    /// 单次播放，结束回调。
    case once
}

/// 内嵌表情视频层。urls 非空才显示；外部负责素材探测（缺失勿创建本视图）。
/// urls 变化时平滑切换：loop 模式重建队列，once 模式重播。
struct E2EmotionLayerView: UIViewRepresentable {
    let urls: [URL]
    let mode: E2EmotionPlayMode
    var onFinish: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> E2EmotionUIView {
        let view = E2EmotionUIView()
        view.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.attach(to: view)
        context.coordinator.play(urls: urls, mode: mode, onFinish: onFinish)
        return view
    }

    func updateUIView(_ uiView: E2EmotionUIView, context: Context) {
        // urls/mode 变化才重建播放（URL 数组逐值比较，避免每次 body 重建触发重启）
        if context.coordinator.currentURLs != urls || context.coordinator.currentMode != mode {
            context.coordinator.play(urls: urls, mode: mode, onFinish: onFinish)
        } else {
            context.coordinator.onFinish = onFinish
        }
    }

    static func dismantleUIView(_ uiView: E2EmotionUIView, coordinator: Coordinator) {
        coordinator.stop()
    }

    // MARK: - 协调器（持有 player 生命周期；泛型 API 引用要求 class+无参 init）

    final class Coordinator {
        private weak var view: E2EmotionUIView?
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var endObserver: NSObjectProtocol?
        fileprivate var currentURLs: [URL] = []
        fileprivate var currentMode: E2EmotionPlayMode = .loop
        fileprivate var onFinish: (() -> Void)?
        private var finished = false

        func attach(to view: E2EmotionUIView) {
            self.view = view
        }

        func play(urls: [URL], mode: E2EmotionPlayMode, onFinish: (() -> Void)?) {
            stop()
            finished = false
            currentURLs = urls
            currentMode = mode
            self.onFinish = onFinish
            guard !urls.isEmpty else { return }

            let items = urls.map { AVPlayerItem(url: $0) }
            let queue = AVQueuePlayer(items: mode == .loop ? items : [items[0]])
            queue.actionAtItemEnd = .advance
            view?.playerLayer.player = queue
            player = queue

            switch mode {
            case .loop:
                if items.count > 1 {
                    // 池轮换：每播完一个 item 立刻把同 URL 新副本追加队尾 → 无限循环轮换，
                    // player 常驻复用不重建（性能要求）。AVQueuePlayer 自动 advance 无间隙衔接。
                    endObserver = NotificationCenter.default.addObserver(
                        forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
                    ) { [weak self] note in
                        guard let self, let queue = self.player,
                              let ended = note.object as? AVPlayerItem,
                              let url = (ended.asset as? AVURLAsset)?.url,
                              // 防串台：只对本队列素材集合内的事件重排（全屏 cutscene 等
                              // 其他 AVPlayer 的结束通知不能误触发本池轮换）
                              urls.contains(url) else { return }
                        queue.insert(AVPlayerItem(url: url), after: nil)
                    }
                } else {
                    // 单素材：AVPlayerLooper 原生无缝循环
                    looper = AVPlayerLooper(player: queue, templateItem: items[0])
                }
            case .once:
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: items[0], queue: .main
                ) { [weak self] _ in
                    guard let self, !self.finished else { return }
                    self.finished = true
                    // 停在最后一帧（不移除 player），由外部回调决定切换回 flipbook
                    self.onFinish?()
                }
            }
            queue.play()
        }

        func stop() {
            if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
            endObserver = nil
            looper = nil
            player?.pause()
            view?.playerLayer.player = nil
            player = nil
            currentURLs = []
        }
    }
}

final class E2EmotionUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
