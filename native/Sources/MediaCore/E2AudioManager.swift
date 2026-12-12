//
//  E2AudioManager.swift
//  原作音频播放（版权边界：音频文件不进 git，运行时从 Documents/media/audio 加载）。
//
//  播放策略：
//   - BGM：按关卡 battleBgmByAlcohol 分档（minAlcohol 升序取最后一个 ≤ 梵醉意的条目），
//     灵魂酒吧阶段切 searchBgm。循环播放。切歌先停旧曲。
//   - 事件音：干杯（BATTLE_CHEERS_*）/ 玩家出牌（BATTLE_TRICK_*，泛匹配首条）/
//     胜利（BATTLE_WIN_*）。命名推断的语义映射见 docs/素材接入指南.md。
//   - 找不到素材/解码失败全部静默降级（不崩溃、不弹错）。
//
//  PHASE 尾号：000=清醒 / 020=微醺 / 040=大醉（高置信推断）——按梵醉意占上限比例映射。
//

import Foundation
import AVFoundation

final class E2AudioManager: ObservableObject {

    static let shared = E2AudioManager()

    /// 用户静音开关（持久化到 UserDefaults；默认不静音）
    @Published var muted: Bool {
        didSet {
            UserDefaults.standard.set(muted, forKey: Self.mutedKey)
            if muted {
                stopAll()
                E2DialoguePlayer.shared.handleMuted() // 静音：停语音，字幕继续（静默降级）
            }
        }
    }

    private static let mutedKey = "pg.audio.muted"

    private var bgmPlayer: AVAudioPlayer?
    private var currentBgm: String?
    private var eventPlayers: [AVAudioPlayer] = []

    private init() {
        muted = UserDefaults.standard.bool(forKey: Self.mutedKey)
        configureSession()
    }

    private func configureSession() {
        do {
            // ambient：尊重硬件静音键，不抢占其他 app 音频（游戏为离线单机，无需混音策略）
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // 音频会话配置失败不致命：静默降级为无声
        }
    }

    // MARK: - BGM

    /// 战斗 BGM：按 level 分档规则与梵醉意选曲
    func updateBattleBgm(level: E2LevelDef?, bartenderAlcohol: Double) {
        guard let level, !level.battleBgmByAlcohol.isEmpty else { return }
        let sorted = level.battleBgmByAlcohol.sorted { $0.minAlcohol < $1.minAlcohol }
        var pick = sorted[0]
        for rule in sorted where bartenderAlcohol >= rule.minAlcohol {
            pick = rule
        }
        playBgm(named: pick.sound)
    }

    /// 灵魂酒吧 BGM
    func updateSoulBarBgm(level: E2LevelDef?) {
        guard let name = level?.searchBgm else { return }
        playBgm(named: name)
    }

    func playBgm(named name: String) {
        guard !muted else { return }
        guard name != currentBgm else { return } // 已在播同一首
        guard let url = E2MediaLoader.shared.audioURL(name: name, category: "bgm") else {
            // 素材缺失：保持安静（不重复尝试下一档，避免日志噪音）
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.prepareToPlay()
            player.play()
            bgmPlayer?.stop()
            bgmPlayer = player
            currentBgm = name
        } catch {
            // 解码失败静默降级
        }
    }

    func stopBgm() {
        bgmPlayer?.stop()
        bgmPlayer = nil
        currentBgm = nil
    }

    // MARK: - 事件音

    /// 梵醉意分档后缀：清醒 000 / 微醺 020 / 大醉 040（醉意占上限比例）
    private func phaseSuffix(bartenderAlcohol: Double, bartenderLimit: Double) -> String {
        guard bartenderLimit > 0 else { return "000" }
        let ratio = bartenderAlcohol / bartenderLimit
        if ratio >= 0.7 { return "040" }
        if ratio >= 0.35 { return "020" }
        return "000"
    }

    /// 干杯（梵先饮/玩家后饮的结算瞬间）
    func playCheers(bartenderAlcohol: Double, bartenderLimit: Double) {
        playEvent(family: "BATTLE_CHEERS_PHASE", phaseSuffix: phaseSuffix(bartenderAlcohol: bartenderAlcohol, bartenderLimit: bartenderLimit), fallbackSuffix: "000")
    }

    /// 玩家出牌（trick 卡名家族很多——泛匹配首个可用文件；素材缺失静默）
    func playTrickSound() {
        playFirstAvailableEvent(prefixes: ["BATTLE_TRICK_"])
    }

    /// 结算音：胜利/败北
    func playWinSound(bartenderAlcohol: Double, bartenderLimit: Double) {
        playEvent(family: "BATTLE_WIN_PHASE", phaseSuffix: phaseSuffix(bartenderAlcohol: bartenderAlcohol, bartenderLimit: bartenderLimit), fallbackSuffix: "000")
    }

    func playLoseSound() {
        playFirstAvailableEvent(prefixes: ["BATTLE_B-CONFIRM_PHASE040", "BATTLE_DRAW"])
    }

    /// 通用：家族 + phase 后缀，fallback 到 000
    private func playEvent(family: String, phaseSuffix: String, fallbackSuffix: String) {
        guard !muted else { return }
        let primary = family + phaseSuffix
        let fallback = family + fallbackSuffix
        playFirstAvailableEvent(prefixes: [primary, fallback])
    }

    /// battle 目录下按前缀找第一个存在的 m4a（变体 _000/_010… 随意取首个），播放一次
    private func playFirstAvailableEvent(prefixes: [String]) {
        guard !muted else { return }
        guard E2MediaLoader.shared.isAvailable else { return }
        let dir = E2MediaLoader.shared.mediaRoot
            .appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent("battle", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for prefix in prefixes {
            if let file = files.first(where: { $0.hasPrefix(prefix) && $0.hasSuffix(".m4a") }) {
                let url = dir.appendingPathComponent(file)
                do {
                    let player = try AVAudioPlayer(contentsOf: url)
                    player.prepareToPlay()
                    player.play()
                    eventPlayers.append(player)
                    eventPlayers.removeAll { !$0.isPlaying }
                    return
                } catch {
                    // 尝试下一前缀
                }
            }
        }
        // 全部缺失：静默
    }

    func stopAll() {
        stopBgm()
        eventPlayers.forEach { $0.stop() }
        eventPlayers.removeAll()
    }
}
