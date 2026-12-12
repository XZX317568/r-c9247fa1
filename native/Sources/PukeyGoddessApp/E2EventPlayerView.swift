//
//  E2EventPlayerView.swift
//  剧情事件全屏播放器 —— 黑底、中央梵 flipbook 演出、底部字幕逐句推进。
//
//  交互（与 TS 参考实现 events.ts 对齐）：
//   - 点屏 = 快进当前句进入下一句；播完自动关闭
//   - 长按 = 快进模式（字幕 0.4s/句自动连播），松开恢复手动
//   - 右上「跳过 ▶▶」= 直接结束整个事件
//   - 播完最后一句停留片刻自动落幕（无语音事件，实测 EVE 无同名音频）
//
//  降级承诺：flipbook 缺失/视频演出未转换时中央降级 emoji 占位，绝不崩溃。
//

import SwiftUI
import UIKit

struct E2EventPlayerView: View {
    @ObservedObject var controller: E2EventPlayerController

    var body: some View {
        if controller.isPresenting, let line = controller.currentLine {
            ZStack {
                Color.black.opacity(0.96)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // 顶部：事件名 + 跳过
                    HStack {
                        Text(controller.activeEventId ?? "")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.35))
                        Spacer()
                        Button {
                            controller.skipEvent()
                        } label: {
                            Text("跳过 ▶▶")
                                .font(.caption.bold())
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("btnSkipEvent")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)

                    Spacer(minLength: 8)

                    // 中央：梵的 flipbook 演出（缺素材降级 emoji）
                    // spec §6.5 + @ChangeComicImage 适配（用户决策）：
                    // 行 key 对应 comic/T_EVENT_xxn_0nn.webp 漫画帧时叠加显示
                    // （帧命名规律 EVE_<x>__<y> → T_EVENT_<x>_<y>，首个万位帧 —— 推断·中置信）；
                    // 素材缺失静默降级原有 flipbook/emoji 路径。
                    ZStack {
                        E2EventFlipbookView(flipbookName: line.flipbook, loop: line.loop)
                        if let comic = comicFrameImage(for: line.key) {
                            Image(uiImage: comic)
                                .resizable()
                                .scaledToFit()
                                .shadow(radius: 12)
                                .transition(.opacity)
                        }
                    }
                    .frame(height: 300)
                    .padding(.horizontal, 24)
                    .id(line.key) // 换句即换演出绑定（同 flipbook 不重载——view 内部按名去重）

                    Spacer(minLength: 8)

                    // 底部：字幕
                    VStack(alignment: .leading, spacing: 6) {
                        Text("梵 · 醺儿")
                            .font(.caption.bold())
                            .foregroundStyle(.purple)
                        Text(line.text)
                            .font(.body.bold())
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        HStack {
                            Text("\(controller.lineIndex + 1)/\(controller.lineCount)")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                            Spacer()
                            Text(controller.fastForward ? "快进中…" : "点击继续 ▶ · 长按快进")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.07))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.purple.opacity(0.5), lineWidth: 1))
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 26)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { controller.advanceLine() }
            .onLongPressGesture(minimumDuration: 0.45, pressing: { pressing in
                controller.fastForward = pressing
            }, perform: {})
            .accessibilityIdentifier("eventPlayerOverlay")
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.3), value: controller.isPresenting)
        }
    }
}

/// 事件演出 flipbook 视图：支持 loop（循环）与单次播放（播完定格末帧）。
/// 素材缺失时降级 emoji（与 E2GoddessView 占位风格一致）。
private struct E2EventFlipbookView: View {
    let flipbookName: String?
    let loop: Bool

    @StateObject private var player = E2EventFlipbookPlayer()

    var body: some View {
        ZStack {
            if player.hasMedia, let frame = player.currentFrame {
                Image(uiImage: frame)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("梵的演出")
            } else {
                Text(player.hasMedia ? "" : "🍺")
                    .font(.system(size: 110))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { player.play(name: flipbookName, loop: loop) }
        .onChange(of: flipbookName) { _, newName in player.play(name: newName, loop: loop) }
    }
}

/// 事件用 flipbook 播放器：loop=false 时播完一轮定格末帧（原作事件动画非循环）。
final class E2EventFlipbookPlayer: ObservableObject {
    @Published private(set) var currentFrame: UIImage?
    @Published private(set) var hasMedia = false

    private var timer: Timer?
    private var frames: [UIImage] = []
    private var fps: Double = 24
    private var index = 0
    private var loop = true
    private var generation = 0
    private var loadedName: String?

    func play(name: String?, loop: Bool) {
        guard let name, !name.isEmpty else {
            generation += 1
            stop()
            hasMedia = false
            currentFrame = nil
            loadedName = nil
            return
        }
        if name == loadedName, self.loop == loop, hasMedia { return }
        loadedName = name
        self.loop = loop
        generation += 1
        let gen = generation
        stop()
        currentFrame = nil
        let loader = E2MediaLoader.shared
        guard loader.isAvailable, let flipbook = loader.flipbook(named: name) else {
            hasMedia = false
            return
        }
        fps = flipbook.fps > 0 ? flipbook.fps : 24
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
            if self.index + 1 >= self.frames.count {
                if self.loop {
                    self.index = 0
                }
                // 非循环：定格末帧
            } else {
                self.index += 1
            }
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

/// 事件播放协调器：驱动 E2EventPlayback 状态机 + 字幕自动落幕计时。
/// 手动推进为主（原作 @Dialogue 须确认），自动落幕仅末句兜底。
final class E2EventPlayerController: ObservableObject {
    @Published private(set) var isPresenting = false
    @Published private(set) var currentLine: E2EventLine?
    @Published private(set) var activeEventId: String?
    @Published private(set) var lineIndex = 0
    @Published private(set) var lineCount = 0
    @Published var fastForward = false {
        didSet { rescheduleTimer() }
    }

    private(set) var playback: E2EventPlayback?
    private var timer: Timer?
    private var generation = 0
    /// 播完回调（VM 落存档标记 + 出队下一个）
    var onFinished: (() -> Void)?

    func start(event: E2StoryEvent) {
        var pb = E2EventPlayback(event: event)
        pb.fastForward = fastForward
        playback = pb
        activeEventId = event.id
        lineCount = event.lines.count
        lineIndex = 0
        isPresenting = true
        publishLine()
    }

    /// 点屏推进（对照 TS advance）；末句再点 = 落幕
    func advanceLine() {
        guard var pb = playback else { return }
        let hasNext = pb.advance()
        playback = pb
        if hasNext {
            publishLine()
        } else {
            finish()
        }
    }

    func skipEvent() {
        finish()
    }

    private func finish() {
        generation += 1
        timer?.invalidate()
        timer = nil
        isPresenting = false
        currentLine = nil
        playback = nil
        activeEventId = nil
        onFinished?()
    }

    private func publishLine() {
        guard let pb = playback, let line = pb.currentLine() else {
            finish()
            return
        }
        currentLine = line
        lineIndex = pb.index
        rescheduleTimer()
    }

    /// 字幕自动落幕计时：快进模式连播；正常模式末句停留后自动关事件。
    /// 中间句不自动推进（原作 @Dialogue 需玩家确认，实测 CS 脚本无 Auto 标记的行占多数）。
    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard let pb = playback, pb.currentLine() != nil else { return }
        generation += 1
        let gen = generation
        let isLast = pb.index >= pb.event.lines.count - 1
        let autoAdvance = fastForward || isLast
        guard autoAdvance else { return }
        var copy = pb
        copy.fastForward = fastForward
        let delay = copy.currentDuration()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.generation == gen else { return }
            self.advanceLine()
        }
    }
}


// MARK: - 漫画帧解析（@ChangeComicImage 适配 —— 用户决策 spec §6.5）

/// 行 key → comic/T_EVENT_xxn_0nn.webp 漫画帧。
/// 命名规律（推断·中置信）：EVE_000_000 → 无帧 / EVE_000_020 → T_EVENT_000_020 直接对应；
/// 行序号与帧序号一致时精确命中，未命中回退同族首个帧（该事件族的任意漫画帧 —— 近似@ChangeComicImage 起始帧）。
/// 素材缺失返回 nil，播放器静默降级 flipbook/emoji。
private func comicFrameImage(for lineKey: String) -> UIImage? {
    let loader = E2MediaLoader.shared
    // 1. 精确命中：T_EVENT_<族>_<序号>（EVE_000_020 → T_EVENT_000_020）
    let direct = "T_EVENT_" + lineKey.replacingOccurrences(of: "EVE_", with: "")
    if let img = loader.comicFrame(named: direct) { return img }
    // 2. 事件族首帧：000/010/020/030/040/050/060 族的首个 3 位序号帧
    let parts = lineKey.split(separator: "_")
    guard parts.count == 3 else { return nil }
    let family = String(parts[1])
    for seq in ["001", "000", "010", "005"] {
        if let img = loader.comicFrame(named: "T_EVENT_\(family)_\(seq)") { return img }
    }
    return nil
}
