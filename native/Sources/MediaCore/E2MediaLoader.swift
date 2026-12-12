//
//  E2MediaLoader.swift
//  原作素材加载器（版权边界：素材文件不进 git，不进 app bundle）。
//
//  素材来源：用户按 docs/素材接入指南.md 把本地转换产物放进 app 容器
//  Documents/media/ 目录。加载器在运行时探测该目录：
//   - 存在则按 flipbooks/textures/audio 结构加载并渲染
//   - 不存在（或单个文件缺失）则返回 nil，UI 走 emoji/占位静默降级
//
//  关键设计：探测结果与解码图像按路径缓存；所有 API 幂等无副作用，
//  目录缺失时零开销（一次目录扫描即可确定 isAvailable=false）。
//

import Foundation
import UIKit
import ImageIO

struct E2Flipbook {
    let name: String
    let fps: Double
    /// 每帧引用的文件名（去重后多个帧可共享同一文件）
    let frameFiles: [String]
    let directory: URL
}

final class E2MediaLoader {

    static let shared = E2MediaLoader()

    /// media 根目录（默认 Documents/media；测试可注入临时目录）
    private let rootOverride: URL?

    /// 探测缓存：nil=未探测，true/false=media 根目录是否存在
    private var availabilityCache: Bool?
    /// flipbook 元数据缓存（key 为 flipbook 名）
    private var flipbookCache: [String: E2Flipbook?] = [:]
    /// 图像缓存（key 为文件绝对路径）
    private var imageCache = NSCache<NSString, UIImage>()

    init(rootOverride: URL? = nil) {
        self.rootOverride = rootOverride
    }

    /// media 根目录 URL：Documents/media
    var mediaRoot: URL {
        if let rootOverride { return rootOverride }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("media", isDirectory: true)
    }

    /// media 目录是否已侧载。探测一次后缓存（用户在文件 App 里投放素材后重启 app 生效）。
    var isAvailable: Bool {
        if let availabilityCache { return availabilityCache }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: mediaRoot.path, isDirectory: &isDir)
        let available = exists && isDir.boolValue
        availabilityCache = available
        return available
    }

    /// 供「重扫」场景（设置页可加）；单元测试也用它重置探测缓存
    func invalidateCaches() {
        availabilityCache = nil
        flipbookCache.removeAll()
        imageCache.removeAllObjects()
    }

    // MARK: - flipbook

    /// 加载 flipbook 元数据（frames.json）。文件缺失或损坏返回 nil。
    func flipbook(named name: String) -> E2Flipbook? {
        guard isAvailable else { return nil }
        if let cached = flipbookCache[name] { return cached }
        let loaded = loadFlipbookMeta(name: name)
        flipbookCache[name] = loaded
        return loaded
    }

    private func loadFlipbookMeta(name: String) -> E2Flipbook? {
        let dir = mediaRoot.appendingPathComponent("flipbooks", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        let metaURL = dir.appendingPathComponent("frames.json")
        guard let data = try? Data(contentsOf: metaURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let frames = obj["frames"] as? [[String: Any]] else {
            return nil
        }
        let fps = (obj["fps"] as? Double) ?? 8.0
        // frames.json 记录每帧文件引用（去重后多帧可指向同一文件）
        var files: [String] = []
        for frame in frames {
            guard let png = frame["png"] as? String else {
                files.append("")
                continue
            }
            // 批量管线统一转 WebP；文件名以 webp 落盘（frames.json 里保留原名 png 字段但扩展已替换为 .webp，
            // 这里两种扩展都探测，优先 webp 回退 png）
            let webpName = (png as NSString).deletingPathExtension + ".webp"
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(webpName).path) {
                files.append(webpName)
            } else if FileManager.default.fileExists(atPath: dir.appendingPathComponent(png).path) {
                files.append(png)
            } else {
                files.append("")
            }
        }
        return E2Flipbook(name: name, fps: fps, frameFiles: files, directory: dir)
    }

    /// 解码 flipbook 时间线为图像数组。frames.json 帧索引逐帧保留（frameRun 去重只省磁盘，
    /// 不省时间线——同一 sprite 重复出现的帧仍按顺序播放，图像本身走路径缓存只解码一次）。
    /// 缺失文件对应的帧跳过；解码在调用方线程执行，调用方应放后台线程。
    func flipbookImages(_ flipbook: E2Flipbook) -> [UIImage] {
        var images: [UIImage] = []
        for file in flipbook.frameFiles {
            guard !file.isEmpty else { continue }
            let url = flipbook.directory.appendingPathComponent(file)
            if let img = image(at: url) {
                images.append(img)
            }
        }
        return images
    }

    // MARK: - 纹理

    /// 加载 textures/fam 下单张纹理（去重纹理命名，即 T_FAM_*）
    func famTexture(named baseName: String) -> UIImage? {
        guard isAvailable else { return nil }
        let dir = mediaRoot.appendingPathComponent("textures/fam", isDirectory: true)
        return imageInDirectory(dir, baseName: baseName)
    }

    /// 加载 ghost/ 下某个 flipbook 的首帧作为静态灵魂图标
    func ghostIcon(flipbookName: String) -> UIImage? {
        guard let fb = ghostFlipbook(flipbookName) else { return nil }
        guard let firstFile = fb.frameFiles.first(where: { !$0.isEmpty }) else { return nil }
        return image(at: fb.directory.appendingPathComponent(firstFile))
    }

    /// ghost flipbook 完整元数据（未来可做动画图标）
    func ghostFlipbook(_ name: String) -> E2Flipbook? {
        guard isAvailable else { return nil }
        let dir = mediaRoot.appendingPathComponent("ghost", isDirectory: true)
        let fbDir = dir.appendingPathComponent(name, isDirectory: true)
        let metaURL = fbDir.appendingPathComponent("frames.json")
        guard FileManager.default.fileExists(atPath: metaURL.path) else { return nil }
        // 复用 flipbook 解析：frames.json 位于 ghost/<name>/ 下，临时构造相对 flipbooks 目录的等价结构
        guard let data = try? Data(contentsOf: metaURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let frames = obj["frames"] as? [[String: Any]] else {
            return nil
        }
        let fps = (obj["fps"] as? Double) ?? 8.0
        var files: [String] = []
        for frame in frames {
            guard let png = frame["png"] as? String else {
                files.append("")
                continue
            }
            let webpName = (png as NSString).deletingPathExtension + ".webp"
            if FileManager.default.fileExists(atPath: fbDir.appendingPathComponent(webpName).path) {
                files.append(webpName)
            } else {
                files.append(png)
            }
        }
        return E2Flipbook(name: name, fps: fps, frameFiles: files, directory: fbDir)
    }

    // MARK: - 音频

    /// 音频文件 URL：分类目录 bgm/battle/bartalk 下找 <name>.m4a；缺失返回 nil（调用方静默降级）
    func audioURL(name: String, category: String) -> URL? {
        guard isAvailable else { return nil }
        let url = mediaRoot.appendingPathComponent("audio", isDirectory: true)
            .appendingPathComponent(category, isDirectory: true)
            .appendingPathComponent(name + ".m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - spec §6.5 探索模式新增：漫画帧 / 道具图 / 视频

    /// 漫画帧（comic/T_EVENT_xxx_yyy.webp）—— 对应原作 StartComic/ChangeComicImage 演出。
    /// 素材缺失返回 nil，调用方降级 emoji/占位。
    func comicFrame(named baseName: String) -> UIImage? {
        guard isAvailable else { return nil }
        let dir = mediaRoot.appendingPathComponent("comic", isDirectory: true)
        return imageInDirectory(dir, baseName: baseName)
    }

    /// 道具图（props/T_KEY_I_xx.webp 等）—— 钥匙 item-get 用真实素材（用户决策）。
    func propImage(named baseName: String) -> UIImage? {
        guard isAvailable else { return nil }
        let dir = mediaRoot.appendingPathComponent("props", isDirectory: true)
        return imageInDirectory(dir, baseName: baseName)
    }

    /// 视频文件 URL（movies/<name>.mp4，h264 预渲染，iOS 原生可播放）。
    /// 文件名映射在调用方维护（原作视频 carve 文件名为 video_NNN.mp4）。
    /// 音频合成版：tools/convert_media_batch.sh 离线 ffmpeg 把 prerender-audio 的
    /// 解码 m4a mux 进 mp4 替换静音占位轨，产物 video_NNN_av.mp4。探测优先 _av 后缀，
    /// 缺失降级无声原文件（播放端零改动——AVPlayer 只吃容器内音轨）。
    func movieURL(name: String) -> URL? {
        guard isAvailable else { return nil }
        // 已含 _keyed/_av 后缀的名字不再叠加 _av 探测（避免 video_083_av_av 这种双重后缀，
        // 但 video_083_keyed → video_083_keyed_av 是合法组合，下面特判处理）
        if !name.hasSuffix("_av") {
            let avName = name + "_av"
            let avURL = mediaRoot.appendingPathComponent("movies", isDirectory: true)
                .appendingPathComponent(avName + ".mp4")
            if FileManager.default.fileExists(atPath: avURL.path) { return avURL }
        }
        let url = mediaRoot.appendingPathComponent("movies", isDirectory: true)
            .appendingPathComponent(name + ".mp4")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: P0 预渲染演出视频（video-manifest.json 高置信映射，见 docs/素材接入指南）

    /// 语义 → carve 文件名映射（extracted/media/movies/video-manifest.json 实测确认）。
    ///  - prayer_crime/punishment（银/金钥匙祈祷）：开头绿幕、中段切入古典油画/刑罚插画背景，
    ///    全帧直播即可（绿幕段是原作合成管线中间态，烘焙抠像版 keyed 也存在时优先）
    ///  - prayer_soul（灵魂祈祷）：全程绿幕 + 双手，必须播放 `_keyed` 烘焙版
    ///    （ffmpeg chromakey → 黑底合成；不抠像时绿幕直接暴露给玩家，不可接受）
    ///  - stairs_normal/death：无绿幕（实测绿占比 0%），直接全帧播放
    static let prerenderedMovieMap: [String: String] = [
        "prayer_crime": "video_083",
        "prayer_punishment": "video_084",
        "prayer_soul": "video_079",
        "stairs_normal": "video_008",
        "stairs_death": "video_009",
        // 梵爆杯胜利演出：video_005（紫光舞台版）/006（红调差分）1920x1080 已合成场景
        // （无绿幕）。映射置信度中等——时长 2.33s 与 T_PRERENDER_PUKEY_CORRIDO 精确吻合，
        // 且 DA_ComicMovie_PukeyCorrido 以 BCS_FamAnimationDataAsset 在战斗中由
        // Fam 演出系统播放（原作爆杯女神反应）；语义最终确认待真机验证（推断·中置信）。
        "bartender_bust": "video_005",
        "bartender_bust_variant": "video_006",
        // END_090 职员表滚动字幕：video_068（原作 CS_EVENT_END10_00 @PlayStaffRoll DA_StaffRoll_Ending
        // 实证 —— DT_StaffRoll_Ending 表数据 bgm210 / 2 分 19 秒 TargetDurationSeconds=135.74）。
        // 素材缺失静默降级 EVE_STAFFROLL 文本事件（台词行播放层），绝不阻塞结局流程。
        "staffroll_ending": "video_068",
    ]

    /// 需要绿幕抠像烘焙的语义（`movies/video_NNN_keyed.mp4` 优先；缺失时降级规则因语义而异）
    static let greenscreenSemantics: Set<String> = ["prayer_soul", "prayer_crime", "prayer_punishment"]

    // MARK: - 标题 loop（261207_Bacchus_fr1/fr2/fr3_loop —— 原作标题画面循环视频）

    /// 标题 loop 候选文件名（按序探测）。素材清单只有 fr1/fr2 与 loop1_color ——
    /// fr3 未转换（降级标注：loop 池缺一段不阻塞，按可用段轮换）。
    static let titleLoopCandidates: [String] = [
        "261207_Bacchus_fr1_loop_10s",
        "261207_Bacchus_fr2_loop_10s",
        "261207_Bacchus_fr3_loop_10s", // 未转换 —— 探测自然跳过
        "261207_Bacchus_loop1_color_6s",
    ]

    /// 标题 loop 视频 URL 池（已转换存在的全体；全缺返回空数组 → 调用方纯视觉降级）。
    func titleLoopMovieURLs() -> [URL] {
        guard isAvailable else { return [] }
        return E2MediaLoader.titleLoopCandidates.compactMap { movieURL(name: $0) }
    }

    /// 按语义解析演出视频 URL。策略（movieURL 内部对每个名字再做 _av 优先探测）：
    ///  - 优先级链：`_keyed_av` → `_keyed` → `_av` → 原版无声
    ///  - 绿幕类视频无 keyed 版：
    ///      prayer_crime/punishment 回退原版（绿幕仅开头数帧，中段背景画可接受，标注降级）
    ///      prayer_soul 不回退（全程绿幕无法看）→ nil 走漫画帧降级
    ///  - 非绿幕类直接用原版
    ///  - 文件缺失一律 nil（调用方走现有漫画帧/emoji/无过场降级路径）
    func prerenderedMovieURL(semantic: String) -> URL? {
        guard isAvailable, let base = E2MediaLoader.prerenderedMovieMap[semantic] else { return nil }
        if let keyed = movieURL(name: base + "_keyed") { return keyed }
        if semantic == "prayer_soul" { return nil } // 全程绿幕，未烘焙不播
        return movieURL(name: base)
    }

    // MARK: - 表情视频（video_014~067 绿幕表情/演出，fam-emotion-mapping.json 语义映射）

    /// 情绪语义 → carve 文件名候选（按优先级；movieURL 内部再走 _keyed_av→_keyed→_av→原版链）。
    /// 映射与置信度见 extracted/media/fam-emotion-mapping.json / docs/侦察-升级规则与表情映射.md。
    /// 低置信槽位（cheer TYPEB 差分、battle_shuffle、suggest_yes）不接入。
    ///
    /// 抠像策略：全部要求 `_keyed` 烘焙版才播（绿幕直接暴露不可接受——同 prayer_soul 判例）。
    ///   - video_045/047 黑液素材烘焙到深紫底 #2a1e28（黑液在黑底上不可读，实测验证；
    ///     tools/bake_emotion_videos.sh），播放端无分支——容器是什么就播什么。
    static let famEmotionMovieMap: [String: [String]] = [
        // 高频核心
        "cheer": ["video_034", "video_036"],           // 干杯（TYPEA 候选，中置信）
        "drink_weak": ["video_035", "video_042"],      // 喝弱酒（中置信）
        "drink_strong": ["video_041", "video_043"],    // 喝强酒融化复原（高置信）
        // 结算
        "puke_normal": ["video_038", "video_039"],     // 常规呕吐（中置信）
        "puke_overkill": ["video_045"],                // 超杀呕吐 L1-3 黑液融化（高置信·帧级实证）
        "puke_overkill_l4": ["video_047"],             // 超杀呕吐 L4 黑液恶魔（高置信·帧级实证）
        "fam_win": ["video_050"],                      // 梵胜嘲笑玩家（低置信——接入但降级无声也无妨）
        "result_drunk": ["video_037", "video_040"],    // 醉酒结果演出（中置信）
        // 规则提案/反应
        "suggest": ["video_032", "video_052"],         // 规则提案（中置信）
        // 插入帧/前兆
        "puke_warning": ["video_044"],                 // 捂嘴强忍循环（呕吐前兆，中置信）
        "surprise": ["video_053", "video_020"],        // 爆杯瞬间张嘴惊讶（中置信）
    ]

    /// 待机循环池（STANDBY_A_TYPEA_01~15 ↔ video_014~028 结构实证·高置信；
    /// 顺序未知——逐个语义对号需人工核对，故以「随机轮换」池化使用而非定死表情含义）。
    static let famIdleVideoPool: [String] = [
        "video_014", "video_015", "video_016", "video_017", "video_018",
        "video_019", "video_020", "video_021", "video_022", "video_023",
        "video_024", "video_025", "video_026", "video_027", "video_028",
        "video_030",
    ]

    /// 表情视频 URL。策略：**只要 keyed 烘焙版**（绿幕原片不可暴露；movieURL 内部对
    /// `video_NNN_keyed` 再探测 `_keyed_av` 音频合成版）。候选按序取第一个可用；全缺 nil（降级 flipbook）。
    func famEmotionMovieURL(semantic: String) -> URL? {
        guard isAvailable, let candidates = E2MediaLoader.famEmotionMovieMap[semantic] else { return nil }
        for base in candidates {
            if let keyed = movieURL(name: base + "_keyed") { return keyed }
        }
        return nil
    }

    /// 待机循环视频 URL 序列（池中已烘焙 keyed 的全体；乱序由调用方决定）。
    func famIdleMovieURLs() -> [URL] {
        guard isAvailable else { return [] }
        return E2MediaLoader.famIdleVideoPool.compactMap { movieURL(name: $0 + "_keyed") }
    }

    /// 玩家手部帧（player/arrays/T2DArray_xxx_sNNN.webp，绿幕需抠像 —— UI 层 chroma-key）。
    func playerHandFrame(named baseName: String) -> UIImage? {
        guard isAvailable else { return nil }
        let dir = mediaRoot.appendingPathComponent("player/arrays", isDirectory: true)
        return imageInDirectory(dir, baseName: baseName)
    }

    // MARK: - 内部

    private func imageInDirectory(_ dir: URL, baseName: String) -> UIImage? {
        for ext in ["webp", "png"] {
            let url = dir.appendingPathComponent(baseName + "." + ext)
            if let img = image(at: url) { return img }
        }
        return nil
    }

    /// 按路径缓存解码图像。iOS 17 的 ImageIO/UIImage 原生支持 WebP（iOS 14+ 系统级解码）。
    private func image(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return nil }
        var image = UIImage(data: data)
        // UIImage(data:) 对 webp 的支持依赖 ImageIO；极端情况下失败则尝试 CGImageSource 显式解码
        if image == nil, url.pathExtension.lowercased() == "webp" {
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                image = UIImage(cgImage: cg)
            }
        }
        if let image {
            imageCache.setObject(image, forKey: key)
        }
        return image
    }
}
