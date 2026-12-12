//
//  E2MovieLoaderTests.swift
//  演出视频探测逻辑单元测试——纯 FileManager 路径解析，不依赖 UIKit/ImageIO，
//  因此**双端可跑**：Apple CI（Xcode）与 Windows 本地验证链（tools/spm-harness）。
//  （E2MediaLoaderTests 因图像解码依赖被 Windows 排除；视频探测逻辑拆到这里覆盖。）
//  测试数据全部是测试内现场生成的合成 mp4 占位文件，不含任何原作素材。
//

import XCTest

final class E2MovieLoaderTests: XCTestCase {

    private var tempRoot: URL!
    private var loader: E2MediaLoader!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pg-movie-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        loader = E2MediaLoader(rootOverride: tempRoot)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        tempRoot = nil
        loader = nil
        super.tearDown()
    }

    // MARK: - helpers

    /// 写入一个合成 mp4 占位文件（loader 只做存在性探测，解码归 AVPlayer）。
    /// 注意：loader 的 root 直接就是 media 根（mediaRoot = rootOverride），
    /// 视频放 movies/ 子目录，不要再叠一层 media/。
    private func writeFakeMovie(named name: String) {
        let dir = tempRoot.appendingPathComponent("movies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 最小 ftyp box，形似 mp4（内容无关紧要，loader 不解码）
        var data = Data([0x00, 0x00, 0x00, 0x18])
        data.append(contentsOf: "ftypisom".utf8)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        data.append(contentsOf: "isommp42".utf8)
        try? data.write(to: dir.appendingPathComponent(name + ".mp4"))
    }

    // MARK: - 基础探测

    func testMovieMissingWhenMediaAbsent() {
        let missing = E2MediaLoader(rootOverride: tempRoot.appendingPathComponent("nope", isDirectory: true))
        XCTAssertNil(missing.movieURL(name: "video_008"))
        XCTAssertNil(missing.prerenderedMovieURL(semantic: "stairs_normal"))
    }

    func testMovieMissingWhenFileAbsent() {
        // media 根存在但 mp4 未侧载 → nil（UI 走漫画帧/跳过降级）
        XCTAssertNil(loader.movieURL(name: "video_008"))
        XCTAssertNil(loader.prerenderedMovieURL(semantic: "stairs_normal"))
        XCTAssertNil(loader.prerenderedMovieURL(semantic: "prayer_crime"))
    }

    func testNonGreenscreenSemanticUsesOriginal() {
        // 楼梯视频无绿幕：原版直接可用
        writeFakeMovie(named: "video_008")
        let url = loader.prerenderedMovieURL(semantic: "stairs_normal")
        XCTAssertNotNil(url)
        XCTAssertTrue(url!.lastPathComponent == "video_008.mp4")
    }

    func testKeyedVersionPreferredWhenPresent() {
        // keyed 烘焙版存在时优先于原版
        writeFakeMovie(named: "video_008")
        writeFakeMovie(named: "video_008_keyed")
        let url = loader.prerenderedMovieURL(semantic: "stairs_normal")
        XCTAssertTrue(url!.lastPathComponent == "video_008_keyed.mp4")
    }

    func testPrayerSoulRequiresKeyedVersion() {
        // prayer_soul 全程绿幕：只有原版时不可播（避免绿幕直接暴露给玩家）
        writeFakeMovie(named: "video_079")
        XCTAssertNil(loader.prerenderedMovieURL(semantic: "prayer_soul"))
        // keyed 烘焙后可播
        writeFakeMovie(named: "video_079_keyed")
        let url = loader.prerenderedMovieURL(semantic: "prayer_soul")
        XCTAssertTrue(url!.lastPathComponent == "video_079_keyed.mp4")
    }

    func testPrayerKeysFallbackToOriginal() {
        // crime/punishment 绿幕仅开头数帧、中段切入插画背景：无 keyed 版时回退原版（标注降级）
        writeFakeMovie(named: "video_083")
        writeFakeMovie(named: "video_084")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_crime")!.lastPathComponent == "video_083.mp4")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_punishment")!.lastPathComponent == "video_084.mp4")
        // keyed 版出现后立即切换
        writeFakeMovie(named: "video_083_keyed")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_crime")!.lastPathComponent == "video_083_keyed.mp4")
    }

    func testUnknownSemanticReturnsNil() {
        writeFakeMovie(named: "video_008")
        XCTAssertNil(loader.prerenderedMovieURL(semantic: "nonexistent"))
    }

    // MARK: - _av 音频合成版探测（2025-12-13 真音频攻克后接入）

    func testAVVersionPreferredOverOriginal() {
        // 有声 mux 版（video_NNN_av.mp4）存在时优先于无声原版
        writeFakeMovie(named: "video_008")
        writeFakeMovie(named: "video_008_av")
        let url = loader.prerenderedMovieURL(semantic: "stairs_normal")
        XCTAssertTrue(url!.lastPathComponent == "video_008_av.mp4")
    }

    func testKeyedAVIsTopPriority() {
        // 完整优先级链：_keyed_av > _keyed > _av > 原版
        writeFakeMovie(named: "video_083")
        writeFakeMovie(named: "video_083_av")
        writeFakeMovie(named: "video_083_keyed")
        writeFakeMovie(named: "video_083_keyed_av")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_crime")!.lastPathComponent == "video_083_keyed_av.mp4")
    }

    func testKeyedWithoutAVFallsBackToKeyed() {
        // 无声 keyed + 无声原版（旧侧载）：keyed 仍优先（movieURL 的 _av 探测落空自动降级）
        writeFakeMovie(named: "video_083")
        writeFakeMovie(named: "video_083_keyed")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_crime")!.lastPathComponent == "video_083_keyed.mp4")
    }

    func testAVPreferredOverNonKeyedOriginal() {
        // 无 keyed 时：_av 有声版优先于无声原版
        writeFakeMovie(named: "video_084")
        writeFakeMovie(named: "video_084_av")
        XCTAssertTrue(loader.prerenderedMovieURL(semantic: "prayer_punishment")!.lastPathComponent == "video_084_av.mp4")
    }

    func testKeyedAvDoesNotDoubleSuffix() {
        // 已含 _keyed 的名字探测的是 _keyed_av 而非 _keyed_av_av（文件名组合正确性）
        writeFakeMovie(named: "video_083_keyed_av")
        let url = loader.movieURL(name: "video_083_keyed")
        XCTAssertTrue(url!.lastPathComponent == "video_083_keyed_av.mp4")
    }

    func testBartenderBustSemanticMapping() {
        // 梵爆杯胜利演出：video_005 语义已接入，_av mux 版优先
        writeFakeMovie(named: "video_005_av")
        let url = loader.prerenderedMovieURL(semantic: "bartender_bust")
        XCTAssertTrue(url!.lastPathComponent == "video_005_av.mp4")
        // 无声原版降级也可用
        let loader2 = E2MediaLoader(rootOverride: tempRoot)
        writeFakeMovie(named: "video_005")
        XCTAssertNotNil(loader2.prerenderedMovieURL(semantic: "bartender_bust"))
    }
}

// MARK: - 表情视频探测（fam-emotion-mapping.json 语义；video_014~067 keyed 烘焙版）

final class E2EmotionMovieLoaderTests: XCTestCase {

    private var tempRoot: URL!
    private var loader: E2MediaLoader!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pg-emotion-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        loader = E2MediaLoader(rootOverride: tempRoot)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        tempRoot = nil
        loader = nil
        super.tearDown()
    }

    private func writeFakeMovie(named name: String) {
        let dir = tempRoot.appendingPathComponent("movies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var data = Data([0x00, 0x00, 0x00, 0x18])
        data.append(contentsOf: "ftypisom".utf8)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        data.append(contentsOf: "isommp42".utf8)
        try? data.write(to: dir.appendingPathComponent(name + ".mp4"))
    }

    func testEmotionMissingWhenMediaAbsent() {
        let missing = E2MediaLoader(rootOverride: tempRoot.appendingPathComponent("nope", isDirectory: true))
        XCTAssertNil(missing.famEmotionMovieURL(semantic: "cheer"))
        XCTAssertTrue(missing.famIdleMovieURLs().isEmpty)
    }

    func testEmotionRequiresKeyedVersion() {
        // 绿幕原片未烘焙不可播（避免绿幕直接暴露；同 prayer_soul 判例）
        writeFakeMovie(named: "video_034")
        XCTAssertNil(loader.famEmotionMovieURL(semantic: "cheer"))
        // keyed 烘焙后可播
        writeFakeMovie(named: "video_034_keyed")
        XCTAssertEqual(loader.famEmotionMovieURL(semantic: "cheer")?.lastPathComponent, "video_034_keyed.mp4")
    }

    func testEmotionCandidateFallbackOrder() {
        // cheer 候选 [034, 036]：034 缺失时降级 036
        writeFakeMovie(named: "video_036_keyed")
        XCTAssertEqual(loader.famEmotionMovieURL(semantic: "cheer")?.lastPathComponent, "video_036_keyed.mp4")
    }

    func testKeyedAVPreferredForEmotion() {
        // _keyed_av 音频合成版优先于 _keyed（movieURL 探测链表情语义同样生效）
        writeFakeMovie(named: "video_041_keyed")
        writeFakeMovie(named: "video_041_keyed_av")
        XCTAssertEqual(loader.famEmotionMovieURL(semantic: "drink_strong")?.lastPathComponent, "video_041_keyed_av.mp4")
    }

    func testUnknownEmotionSemanticReturnsNil() {
        writeFakeMovie(named: "video_034_keyed")
        XCTAssertNil(loader.famEmotionMovieURL(semantic: "nonexistent"))
    }

    func testIdlePoolOnlyKeyedFiles() {
        // 待机池只包含已烘焙 keyed 的素材
        writeFakeMovie(named: "video_014_keyed")
        writeFakeMovie(named: "video_018_keyed")
        writeFakeMovie(named: "video_018") // 未烘焙不进池
        let urls = loader.famIdleMovieURLs()
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls.allSatisfy { $0.lastPathComponent.hasSuffix("_keyed.mp4") })
    }

    func testOverkillMappingsUseBlackLiquidVideos() {
        // 黑液超杀演出：045（L1-3）/047（L4）帧级实证映射（高置信）
        writeFakeMovie(named: "video_045_keyed")
        writeFakeMovie(named: "video_047_keyed")
        XCTAssertEqual(loader.famEmotionMovieURL(semantic: "puke_overkill")?.lastPathComponent, "video_045_keyed.mp4")
        XCTAssertEqual(loader.famEmotionMovieURL(semantic: "puke_overkill_l4")?.lastPathComponent, "video_047_keyed.mp4")
    }
}
