//
//  E2DialogueOverlay.swift
//  剧情字幕覆盖层 —— 暗底白字描边（参考原作字幕风格），显示在立绘区下方/屏幕底部。
//
//  交互：点字幕快进当前句（E2DialoguePlayer.skip）。静音/素材缺失时
//  播放器静默降级为纯字幕（voiced=false，喇叭图标消失），绝不崩溃。
//

import SwiftUI

struct E2DialogueOverlay: View {
    @ObservedObject private var player = E2DialoguePlayer.shared

    var body: some View {
        if let line = player.currentLine {
            Button {
                player.skip()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Text("🍻")
                        .font(.system(size: 16))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.text)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.9), radius: 1, x: 0, y: 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 5) {
                            if line.voiced {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.purple)
                            }
                            if player.remainingCount > 1 {
                                Text("还有 \(player.remainingCount - 1) 句")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            Spacer()
                            Text("点击快进 ▶")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.black.opacity(0.72))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.purple.opacity(0.45), lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("梵的台词：\(line.text)")
            .accessibilityHint("点击快进")
            .accessibilityIdentifier("dialogueOverlay")
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.spring(duration: 0.25), value: player.currentLine?.key)
        }
    }
}
