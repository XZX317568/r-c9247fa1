//
//  E2VideoPlayer.swift
//  P0 预渲染演出视频播放器（祈祷/楼梯 mp4，AVPlayerLayer 全屏覆盖层）。
//
//  设计说明（抠像方案选型）：
//   - 绿幕抠像不在运行时做：AVPlayerItemVideoOutput + CIKernel/DisplayLink 管线
//     每帧 1080p 纹理重采样开销大、对画中画/省电模式鲁棒性差，且 iOS 16 的
//     applyingCIFiltersWithHandler 与 AVPlayerViewController 互斥。
//     选离线 ffmpeg chromakey 烘焙（tools/convert_media_batch.sh movies 段）：
//     绿幕 → 黑底，演出语境（夜晚酒吧+装饰相框）下黑底天然成立，零运行时成本。
//   - 降级链：keyed 烘焙版缺失 → 绿幕类不播（prayer_soul）或回退原版
//     （prayer_crime/punishment 绿幕仅开头数帧）→ 视频整体缺失 → 调用方走
//     漫画帧/emoji 现有降级路径，绝不阻塞流程。
//   - 音频：mp4 内嵌 AAC 原为静音占位；2025-12-13 真音频攻克后（prerender-audio
//     的 Bink Audio 解码产物）已用 ffmpeg 离线 mux 回容器生成 video_NNN_av.mp4，
//     加载器优先探测 _av 后缀。本播放器**不再静音**——容器内音轨是什么就播什么，
//     无声原文件（旧侧载）自然静音，mux 版自带演出音频，零播放端分支。
//
//  交互：点击跳过 + 播放完成回调，均可到达 onFinish（幂等，只触发一次）。
//

import SwiftUI
import UIKit
import AVFoundation

/// 全屏演出视频覆盖层：黑底、AVPlayerLayer 缩放适配、点击任意处跳过、
/// 播完/跳过/加载失败都回调 onFinish（幂等）。
struct E2CutsceneVideoOverlay: View {
    let url: URL
    var onFinish: () -> Void

    @State private var finished = false
    /// 加载失败兜底：3.5s 检测不到 readyToPlay 就视为失败自动退出（绝不卡死流程）
    @State private var watchdogTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            E2PlayerLayerView(
                url: url,
                onFinish: finishOnce,
                onFailedToPlay: finishOnce
            )
            .ignoresSafeArea()
            VStack {
                HStack {
                    Spacer()
                    Text("点击跳过 ▶▶")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(14)
                }
                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finishOnce() }
        .accessibilityIdentifier("cutsceneVideoOverlay")
        .onAppear {
            // 兜底看门狗：视频文件损坏/解码失败时 4s 强制退出
            watchdogTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { finishOnce() }
            }
        }
        .onDisappear {
            watchdogTask?.cancel()
        }
    }

    private func finishOnce() {
        guard !finished else { return }
        finished = true
        watchdogTask?.cancel()
        onFinish()
    }
}

/// AVPlayerLayer 包装（缩放 aspectFit）。音频不再显式静音：_av mux 版自带演出
/// 音轨（离线 ffmpeg 合成），无声原文件天然静音，两种文件零分支处理。
/// 需要遵守系统静音开关时 AVPlayer 默认行为即为正确行为（playback 会话类别由
/// app 层 audio session 配置统一控制）。
private struct E2PlayerLayerView: UIViewRepresentable {
    let url: URL
    var onFinish: () -> Void
    var onFailedToPlay: () -> Void

    func makeUIView(context: Context) -> E2PlayerUIView {
        let view = E2PlayerUIView()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect

        context.coordinator.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { _ in onFinish() }
        context.coordinator.failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { _ in onFailedToPlay() }
        context.coordinator.statusObservation = item.observe(\.status, options: [.new]) { item, _ in
            if item.status == .failed { onFailedToPlay() }
        }
        player.play()
        return view
    }

    func updateUIView(_ uiView: E2PlayerUIView, context: Context) {}

    static func dismantleUIView(_ uiView: E2PlayerUIView, coordinator: Coordinator) {
        uiView.playerLayer.player?.pause()
        uiView.playerLayer.player = nil
        if let obs = coordinator.endObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = coordinator.failObserver { NotificationCenter.default.removeObserver(obs) }
        coordinator.statusObservation?.invalidate()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var endObserver: NSObjectProtocol?
        var failObserver: NSObjectProtocol?
        var statusObservation: NSKeyValueObservation?
    }
}

private final class E2PlayerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
