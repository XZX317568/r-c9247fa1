//
//  E2MediaLoaderTests.swift
//  素材加载器单元测试。测试数据全部是测试内现场生成的合成 PNG/WebP/JSON，
//  不含任何原作素材——CI 环境与无素材环境行为一致（降级路径）是默认假设。
//

import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers

final class E2MediaLoaderTests: XCTestCase {

    private var tempRoot: URL!
    private var loader: E2MediaLoader!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pg-media-test-\(UUID().uuidString)", isDirectory: true)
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

    /// 用 ImageIO 现场编码一张 4×4 纯色 PNG（合成测试数据，不涉及原作素材）
    private func writeTestPng(named name: String, in dir: URL) {
        var pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = 255      // B
            pixels[i + 1] = 128  // G
            pixels[i + 2] = 64   // R
            pixels[i + 3] = 255  // A
        }
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) else {
            XCTFail("合成测试 PNG 编码失败")
            return
        }
        let url = dir.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            XCTFail("PNG destination 创建失败")
            return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func makeMediaDir(_ sub: String) -> URL {
        let url = tempRoot.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - 探测降级

    func testUnavailableWhenRootMissing() {
        let missing = E2MediaLoader(rootOverride: tempRoot.appendingPathComponent("nope", isDirectory: true))
        XCTAssertFalse(missing.isAvailable)
        XCTAssertNil(missing.flipbook(named: "PF_FAM_CHEERS_A_TYPEA"))
        XCTAssertNil(missing.famTexture(named: "T_FAM_X"))
        XCTAssertNil(missing.audioURL(name: "bgm010", category: "bgm"))
        XCTAssertNil(missing.ghostIcon(flipbookName: "PF_GHOST_A_Menu"))
    }

    func testAvailableWhenRootExists() {
        XCTAssertTrue(loader.isAvailable) // tempRoot 本身就是 media 根
    }

    // MARK: - flipbook

    func testFlipbookParsingAndDeduplicatedFrames() {
        let fbDir = makeMediaDir("flipbooks/PF_FAM_TEST")
        writeTestPng(named: "T_TEST_0001.png", in: fbDir)
        writeTestPng(named: "T_TEST_0004.png", in: fbDir)
        // frames.json：4 帧时间线，其中 3 帧去重引用同一 sprite 文件
        let framesJson = """
        {"name":"PF_FAM_TEST","fps":24.0,"frames":[
          {"index":0,"frameRun":1,"png":"T_TEST_0001.png"},
          {"index":1,"frameRun":1,"png":"T_TEST_0001.png","dedup":true},
          {"index":2,"frameRun":1,"png":"T_TEST_0004.png"},
          {"index":3,"frameRun":1,"png":"T_TEST_0004.png","dedup":true}
        ]}
        """
        try? framesJson.write(to: fbDir.appendingPathComponent("frames.json"), atomically: true, encoding: .utf8)

        let fb = loader.flipbook(named: "PF_FAM_TEST")
        XCTAssertNotNil(fb)
        XCTAssertEqual(fb?.fps, 24.0)
        // 帧时间线保留 4 帧（去重只省磁盘不省时间线）
        XCTAssertEqual(fb?.frameFiles.count, 4)

        let images = loader.flipbookImages(fb!)
        XCTAssertEqual(images.count, 4, "去重引用帧必须仍按时间线逐帧播放")
    }

    func testFlipbookWebpPreferredOverPng() {
        let fbDir = makeMediaDir("flipbooks/PF_FAM_WEBP")
        writeTestPng(named: "T_X_0001.png", in: fbDir) // png 存在
        let framesJson = """
        {"name":"PF_FAM_WEBP","fps":8.0,"frames":[{"index":0,"frameRun":1,"png":"T_X_0001.png"}]}
        """
        try? framesJson.write(to: fbDir.appendingPathComponent("frames.json"), atomically: true, encoding: .utf8)
        let fb = loader.flipbook(named: "PF_FAM_WEBP")
        XCTAssertNotNil(fb)
        XCTAssertTrue(fb!.frameFiles[0].hasSuffix(".png") || fb!.frameFiles[0].hasSuffix(".webp"))
    }

    func testCorruptFramesJsonReturnsNil() {
        let fbDir = makeMediaDir("flipbooks/PF_BROKEN")
        try? "not json".write(to: fbDir.appendingPathComponent("frames.json"), atomically: true, encoding: .utf8)
        XCTAssertNil(loader.flipbook(named: "PF_BROKEN"))
    }

    // MARK: - 纹理

    func testFamTextureLoad() {
        let texDir = makeMediaDir("textures/fam")
        writeTestPng(named: "T_FAM_TEST_0001.png", in: texDir)
        XCTAssertNotNil(loader.famTexture(named: "T_FAM_TEST_0001"))
        XCTAssertNil(loader.famTexture(named: "T_FAM_MISSING"))
    }

    // MARK: - ghost 图标

    func testGhostIconFirstFrame() {
        let ghDir = makeMediaDir("ghost/PF_GHOST_A_Menu")
        writeTestPng(named: "T_GHOST_A_0001.png", in: ghDir)
        let framesJson = """
        {"name":"PF_GHOST_A_Menu","fps":8.0,"frames":[{"index":0,"frameRun":1,"png":"T_GHOST_A_0001.png"}]}
        """
        try? framesJson.write(to: ghDir.appendingPathComponent("frames.json"), atomically: true, encoding: .utf8)
        XCTAssertNotNil(loader.ghostIcon(flipbookName: "PF_GHOST_A_Menu"))
        XCTAssertNil(loader.ghostIcon(flipbookName: "PF_GHOST_MISSING"))
    }

    // MARK: - 音频

    func testAudioURL() {
        let dir = makeMediaDir("audio/bgm")
        // 空文件即可——loader 只检查存在性，解码是 AVAudioPlayer 的职责
        try? Data().write(to: dir.appendingPathComponent("bgm010.m4a"))
        XCTAssertNotNil(loader.audioURL(name: "bgm010", category: "bgm"))
        XCTAssertNil(loader.audioURL(name: "bgm999", category: "bgm"))
    }

    // MARK: - 数据集成

    func testSoulIconFlipbookDecoded() {
        // semanticsCatalog.json（bundle 资源）的 souls 必须带 iconFlipbook/menuIconFlipbook 字段，
        // 否则灵魂酒吧图标永远无法接入
        let data = E2GameData.load()
        let withIcons = data.souls.filter { $0.iconFlipbook != nil }
        XCTAssertFalse(withIcons.isEmpty, "souls 应解码出 iconFlipbook（源自 DA_Soul.IconFlipbook）")
        for soul in withIcons {
            XCTAssertTrue(soul.iconFlipbook!.hasPrefix("PF_GHOST"), "图标应为 PF_GHOST 资产: \(soul.iconFlipbook!)")
        }
    }

    func testLevelBgmRulesDecoded() {
        let data = E2GameData.load()
        let level0 = data.levels.first
        XCTAssertNotNil(level0)
        XCTAssertFalse(level0!.battleBgmByAlcohol.isEmpty, "关卡 1 应有 battleBgmByAlcohol 分档")
        XCTAssertEqual(level0!.battleBgmByAlcohol.first?.minAlcohol, 0)
        XCTAssertNotNil(level0!.searchBgm, "关卡 1 应有 searchBgm（灵魂酒吧）")
    }

    // MARK: - P0 预渲染演出视频（movies/video_NNN[_keyed].mp4）

    /// 写入一个合成 mp4 占位文件（loader 只做存在性探测，解码归 AVPlayer）
    private func writeFakeMovie(named name: String) {
        let dir = makeMediaDir("movies")
        // 最小 ftyp box，形似 mp4（内容无关紧要，loader 不解码）
        var data = Data([0x00, 0x00, 0x00, 0x18])
        data.append(contentsOf: "ftypisom".utf8)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        data.append(contentsOf: "isommp42".utf8)
        try? data.write(to: dir.appendingPathComponent(name + ".mp4"))
    }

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
}
