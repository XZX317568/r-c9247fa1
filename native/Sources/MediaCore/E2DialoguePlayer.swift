//
//  E2DialoguePlayer.swift
//  剧情对话播放系统 —— 队列管理 + 字幕语音同步（1:1 对照 src/engine2/dialogue.ts 的 DialogueQueue）。
//
//  同步策略（与 TS 参考实现一致）：
//   - 每句 key 即音频文件名（侦察结论：文本 key 与语音文件一一同名）。
//   - 有音频且未静音：播放 m4a，字幕时长 = 音频实际时长（钳制 [1.2, 6.0]s），
//     音频自然结束 → 自动推进下一句。
//   - 无音频 / 静音 / 解码失败：静默降级，仅显字幕，按字数估算时长（0.28s/字，钳制 [1.8, 4.5]s）。
//   - 用户点字幕 = 快进当前句（skip），进入下一句/下一组。
//   - 多事件同时触发：入队排队，不打断正在播放的组。
//
//  推断标注（触发语义字节码无直接证据，详见报告）：
//   - bartalkCue：回合开始随机播放当前醉意阶段一组闲谈（推断·中置信）
//   - battleCue：CHEERS/WIN 等家族随机单变体（推断·高置信：结构证据充分，选择策略无证据）
//   - trickCue：玩家技能资产 → BATTLE_TRICK 家族命名对照（推断·高置信）
//

import Foundation
import AVFoundation

/// 一个待播单元（对照 TS DialogueCue）
public struct E2DialogueCue {
    public let source: String
    public let keys: [String]

    public init(source: String, keys: [String]) {
        self.source = source
        self.keys = keys
    }
}

/// 当前句的呈现快照（UI 绑定）
public struct E2DialogueLine {
    public let key: String
    public let text: String
    public let source: String
    /// 本句预计显示秒数（UI 可展示进度）
    public let duration: Double
    /// 是否有语音在播（静音/缺失时为 false）
    public let voiced: Bool
}

public final class E2DialoguePlayer: NSObject, ObservableObject {

    public static let shared = E2DialoguePlayer()

    /// 当前句（nil = 空闲，UI 不显示字幕）
    @Published public private(set) var currentLine: E2DialogueLine?
    /// 队列中剩余句数（含正播；UI 进度展示）
    @Published public private(set) var remainingCount: Int = 0

    private let data: E2DialogueData
    private var pending: [E2DialogueCue] = []
    private var activeCue: E2DialogueCue?
    private var sentenceIndex = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var generation = 0

    /// 测试可注入数据与音频查找；生产用 shared
    public init(data: E2DialogueData = E2DialogueData.shared) {
        self.data = data
        super.init()
    }

    // MARK: - 触发构建（对照 TS bartalkCue / battleCue / trickCue）

    /// BarTalk 闲谈组（推断·中置信）：phase 040 映射 bartalk 030 档（推断·低置信），空 fallback 000
    public func bartalkCue(bartenderAlcohol: Double, bartenderLimit: Double, random: Double? = nil) -> E2DialogueCue? {
        let roll = random ?? Double.random(in: 0..<1)
        let phase = E2DialogueData.phaseSuffix(alcohol: bartenderAlcohol, limit: bartenderLimit)
        let bartalkPhase = phase == "040" ? "030" : phase
        var groups = data.bartalkGroups(forPhase: bartalkPhase)
        if groups.isEmpty { groups = data.bartalkGroups(forPhase: "000") }
        guard !groups.isEmpty else { return nil }
        let pick = groups[min(groups.count - 1, Int(roll * Double(groups.count)))]
        guard let keys = data.bartalkGroups[pick], !keys.isEmpty else { return nil }
        return E2DialogueCue(source: "bartalk:\(pick)", keys: keys)
    }

    /// 战斗事件家族（推断·高置信）：phase 精确匹配 → fallback 000 → 无 phase 家族直查
    public func battleCue(family: String, bartenderAlcohol: Double, bartenderLimit: Double, random: Double? = nil) -> E2DialogueCue? {
        let roll = random ?? Double.random(in: 0..<1)
        let phase = E2DialogueData.phaseSuffix(alcohol: bartenderAlcohol, limit: bartenderLimit)
        var candidates: [String] = []
        for p in [phase, "000"] {
            let keys = data.variantKeys("\(family)_PHASE\(p)")
            if !keys.isEmpty {
                candidates = keys
                break
            }
        }
        if candidates.isEmpty {
            candidates = data.variantKeys(family)
        }
        let usable = candidates.filter { data.entry($0) != nil }
        guard !usable.isEmpty else { return nil }
        let key = usable[min(usable.count - 1, Int(roll * Double(usable.count)))]
        return E2DialogueCue(source: "battle:\(family)", keys: [key])
    }

    /// Bar_Femme 台词（战斗间歇/胜败后的梵低语；原作 CS_Search_FamTalk_Normal 用
    /// RANDOM+WEIGHT 随机一句 —— 实测证据，随机选择策略与原作一致）。
    /// group 如 "BAR_F_NEXTBATTLE_PHASE000" / "BAR_F_START000_PHASE000"。
    public func barFemmeCue(group: String, random: Double? = nil) -> E2DialogueCue? {
        let keys = data.variantKeys(group).filter { data.entry($0) != nil }
        guard !keys.isEmpty else { return nil }
        let roll = random ?? Double.random(in: 0..<1)
        return E2DialogueCue(source: "barfemme:\(group)", keys: [keys[min(keys.count - 1, Int(roll * Double(keys.count)))]] )
    }

    /// 玩家出牌语音（推断·高置信：卡名与家族语义对照）
    public func trickCue(skillAsset: String, random: Double? = nil) -> E2DialogueCue? {
        guard let family = data.trickVoiceBySkillAsset[skillAsset] else { return nil }
        let keys = data.variantKeys(family)
        guard !keys.isEmpty else { return nil }
        let roll = random ?? Double.random(in: 0..<1)
        return E2DialogueCue(source: "trick:\(family)", keys: [keys[min(keys.count - 1, Int(roll * Double(keys.count)))]])
    }

    // MARK: - 队列（对照 TS DialogueQueue）

    /// 入队（不打断正播组）
    public func enqueue(_ cue: E2DialogueCue?) {
        guard let cue, !cue.keys.isEmpty else { return }
        pending.append(cue)
        updateCount()
        if activeCue == nil { startNextCue() }
    }

    /// 用户点字幕快进（对照 TS skip）
    public func skip() {
        advance()
    }

    /// 静音开启：停掉正在播的语音，当前句改为纯字幕继续（不清队列——静音时只显字幕）。
    /// 保险计时仍在跑，句子会按字幕时长自然推进。
    public func handleMuted() {
        player?.stop()
        player = nil
        if let line = currentLine {
            currentLine = E2DialogueLine(key: line.key, text: line.text, source: line.source,
                                         duration: line.duration, voiced: false)
        }
    }

    /// 清空（新战斗开始时）
    public func clear() {
        pending.removeAll()
        activeCue = nil
        stopPlayback()
        currentLine = nil
        updateCount()
    }

    // MARK: - 播放内部

    private func startNextCue() {
        guard activeCue == nil, !pending.isEmpty else { return }
        activeCue = pending.removeFirst()
        sentenceIndex = 0
        startSentence()
    }

    private func startSentence() {
        guard let cue = activeCue, cue.keys.indices.contains(sentenceIndex) else {
            finishCue()
            return
        }
        generation += 1
        let gen = generation
        stopPlayback()

        let key = cue.keys[sentenceIndex]
        let text = data.entry(key)?.zh ?? ""
        // 音频定位：目录与文本表同名（bartalk/battle/bar_femme；其余表无语音目录）
        let table = data.entry(key)?.table ?? "bartalk"
        let category = ["bartalk", "battle", "bar_femme"].contains(table) ? table : "bartalk"
        let muted = E2AudioManager.shared.muted
        var voiced = false
        var duration = E2DialogueData.subtitleDuration(text)

        if !muted, let url = E2MediaLoader.shared.audioURL(name: key, category: category) {
            if let p = try? AVAudioPlayer(contentsOf: url) {
                p.delegate = self
                p.prepareToPlay()
                if p.duration > 0 {
                    duration = E2DialogueData.clampVoiceDuration(p.duration)
                }
                player = p
                voiced = true
                p.play()
            }
        }
        // 无语音时启动字幕计时（有语音时由 didFinishPlaying 推进；
        // 极端情况下音频结束回调丢失由保险计时兜底：duration + 0.5s）
        let failsafe = voiced ? duration + 0.5 : duration
        timer = Timer.scheduledTimer(withTimeInterval: failsafe, repeats: false) { [weak self] _ in
            guard let self, self.generation == gen else { return }
            self.advance()
        }
        currentLine = E2DialogueLine(key: key, text: text, source: cue.source, duration: duration, voiced: voiced)
        updateCount()
    }

    private func advance() {
        guard activeCue != nil else { return }
        sentenceIndex += 1
        if let cue = activeCue, sentenceIndex < cue.keys.count {
            startSentence()
        } else {
            finishCue()
        }
    }

    private func finishCue() {
        activeCue = nil
        stopPlayback()
        if pending.isEmpty {
            currentLine = nil
        } else {
            startNextCue()
        }
        updateCount()
    }

    private func stopPlayback() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
    }

    private func updateCount() {
        var n = pending.reduce(0) { $0 + $1.keys.count }
        if let cue = activeCue {
            n += cue.keys.count - sentenceIndex
        }
        remainingCount = n
    }
}

extension E2DialoguePlayer: AVAudioPlayerDelegate {
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        // 音频自然结束 → 推进下一句（保险计时随后会被 startSentence 重置）
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.player else { return }
            self.advance()
        }
    }
}
