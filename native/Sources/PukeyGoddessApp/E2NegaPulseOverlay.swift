//
//  E2NegaPulseOverlay.swift
//  reverse §28（第四轮逆向 ✅🟡）：NegaPulse 负脉冲演出的 2D 适配。
//
//  原作实现（✅ 数学完整，reverse §28）：
//   - 材质后期效果 M_PP_NegaPulse 的三条标量轨道（涟漪扭曲）；
//   - 包络求值：每层相位递减 ×0.677，attack=0.435/hold=0.07/release=0.835 三段缓动，
//     层权重几何衰减 ×0.3，结果 = max(各层) × 轨道幅度；
//   - tick 叠层：累计强度超过档位公式值时收尾 Reset。
//
//  2D 适配近似（标注：视觉近似非精确还原 —— 原作涟漪是屏幕空间材质扭曲，
//  SwiftUI 无等价后处理通道，用泛红暗脉冲 + 扩散涟漪环近似表达）：
//   - 屏幕边缘泛红 vignette 随包络脉冲（attack/hold/release 时间直读值）；
//   - 3 层涟漪环（negaPulseMaxLayers）按 layerDelay 相位递减扩散、不透明度按
//     layerDecay 几何衰减 —— 对应原作层叠 spawn；
//   - magnitude 映射脉冲强度（clamp01(magnitude/10)，推断·低置信缩放）。
//
//  纯视觉：不读写任何玩法状态，不拦截输入（调用方 allowsHitTesting(false)）。
//

import SwiftUI

struct E2NegaPulseOverlay: View {
    /// 第几次触发（仅作标识，动画由 .id(fireCount) 重建驱动）
    let fireCount: Int
    /// 触发时的 alcoholSum（=演出幅度输入，reverse §28 [+0x78]=max(0,magnitude) 直读）
    let magnitude: Double

    // reverse §28 包络参数（DA_NegaPulse uexp ✅ 直读）
    private let attack: Double = 0.435
    private let hold: Double = 0.07
    private let release: Double = 0.835
    private let layerDelay: Double = 0.677
    private let layerDecay: Double = 0.3
    private let maxLayers: Int = 3

    /// 包络相位 0→1（attack+hold 段），release 段 1→0 —— 简化两相动画
    @State private var phase: CGFloat = 0
    @State private var rippleProgress: CGFloat = 0

    /// 脉冲强度：magnitude 映射（推断·低置信缩放 —— native 直接乘进材质参数，无 clamp 证据）
    private var intensity: CGFloat {
        CGFloat(min(1, max(0.3, magnitude / 10)))
    }

    var body: some View {
        let totalDuration = attack + hold + release
        GeometryReader { geo in
            ZStack {
                // 层 1：泛红 vignette 暗脉冲（攻击-保持-释放包络）
                RadialGradient(
                    gradient: Gradient(colors: [
                        Color.clear,
                        Color.red.opacity(0.35 * Double(intensity) * Double(phase)),
                        Color(red: 0.45, green: 0, blue: 0).opacity(0.55 * Double(intensity) * Double(phase)),
                    ]),
                    center: .center,
                    startRadius: min(geo.size.width, geo.size.height) * 0.28,
                    endRadius: max(geo.size.width, geo.size.height) * 0.72
                )
                .ignoresSafeArea()

                // 层 2-4：扩散涟漪环（层相位递减 + 几何衰减 —— reverse §28 层叠语义近似）
                ForEach(0..<maxLayers, id: \.self) { layer in
                    let layerProgress = max(0, min(1, (rippleProgress - CGFloat(layer) * 0.25) / (1 - CGFloat(layer) * 0.25)))
                    let weight = pow(layerDecay * 2.5, Double(layer)) // 0.75/0.3 系数的视觉映射（近似标注）
                    Circle()
                        .stroke(
                            Color.red.opacity(0.5 * weight * Double(intensity) * Double(phase) * Double(1 - layerProgress)),
                            lineWidth: 3 + CGFloat(layer) * 2
                        )
                        .frame(
                            width: geo.size.width * 0.2 + geo.size.width * 0.9 * layerProgress,
                            height: geo.size.width * 0.2 + geo.size.width * 0.9 * layerProgress
                        )
                        .opacity(layerProgress > 0 && layerProgress < 1 ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .onAppear {
            // attack+hold：相位升到 1（ease-out 近似原作 pow 缓动 🟡 ease 类型字段未逐值还原）
            withAnimation(.easeOut(duration: attack + hold)) {
                phase = 1
            }
            // release：相位降回 0
            withAnimation(.easeIn(duration: release).delay(attack + hold)) {
                phase = 0
            }
            // 涟漪扩散（略快于包络总长，层叠感由 layer 内相位偏移表达）
            withAnimation(.linear(duration: totalDuration * min(1, layerDelay / totalDuration + 0.55))) {
                rippleProgress = 1
            }
        }
    }
}
