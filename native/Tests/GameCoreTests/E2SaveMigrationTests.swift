//
//  E2SaveMigrationTests.swift
//  GameCore2 — 存档 schema 版本迁移与坏档处理的契约测试。
//
//  覆盖:
//    1. v1 存量裸档（无 schemaVersion 的手工构造 JSON）载入后无损迁移
//    2. v1 缺后加字段（confiscatedKeys/searchMeta 等）的旧档按默认值补齐
//    3. 坏档（非法 JSON / 缺关键字段 / 未来版本）备份 .bak 保留 + 主键清除
//    4. v2 信封 round-trip 无损
//    5. clear() 不破坏 .bak 备份与跨周目结局
//

import XCTest

final class E2SaveMigrationTests: XCTestCase {

    private var data: E2GameData!
    private var defaults: UserDefaults!
    private var store: E2SaveStore!
    private let key = "test.migration.state"

    override func setUp() {
        super.setUp()
        data = E2GameData.load()
        defaults = UserDefaults(suiteName: "e2mig.\(UUID().uuidString)")!
        store = E2SaveStore(defaults: defaults, key: key)
    }

    // MARK: - 辅助

    /// 用当前引擎编出一份完整 state JSON，再按需删字段/拆信封，模拟历史存档。
    private func fullStateJSON() -> [String: Any] {
        var state = Engine2.newBattle(data: data, difficulty: .normal)
        state.unlockedEndings = ["END_001"]
        state.searchMeta.paintingsSeen = ["BarPainting"]
        let data = try! JSONEncoder().encode(state)
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    private func writeRaw(_ object: Any) {
        let d = try! JSONSerialization.data(withJSONObject: object)
        defaults.set(d, forKey: key)
    }

    // MARK: - 1. v1 裸档迁移

    func testV1BareStateMigratesLosslessly() {
        // v1 格式：E2EngineState 直接平铺，无 schemaVersion、无信封
        let v1 = fullStateJSON()
        writeRaw(v1)

        guard case .loaded(let restored) = store.loadResult() else {
            return XCTFail("v1 裸档必须可迁移载入")
        }
        XCTAssertEqual(restored.unlockedEndings, ["END_001"])
        XCTAssertEqual(restored.searchMeta.paintingsSeen, ["BarPainting"])
        XCTAssertEqual(restored.difficulty, .normal)
        XCTAssertFalse(restored.glasses.isEmpty, "迁移后战斗状态必须完整")
    }

    func testV1LegacyMissingNewerFieldsGetsDefaults() {
        // 模拟探索模式/钥匙机制加入之前的更老 v1 档：删掉全部后加字段
        var v1 = fullStateJSON()
        for field in ["confiscatedKeys", "search", "searchMeta", "lastDefeatWasOverkill",
                      "trickUseCount", "playerLevel", "waitingOn", "discardReturnPhase", "winner"] {
            v1.removeValue(forKey: field)
        }
        writeRaw(v1)

        guard case .loaded(let restored) = store.loadResult() else {
            return XCTFail("缺后加字段的 v1 旧档必须按默认值迁移成功")
        }
        XCTAssertEqual(restored.confiscatedKeys, [])
        XCTAssertNil(restored.search)
        XCTAssertEqual(restored.searchMeta, E2SearchMeta())
        XCTAssertEqual(restored.playerLevel, 1)
        XCTAssertFalse(restored.lastDefeatWasOverkill)
    }

    // MARK: - 2. v2 round-trip

    func testV2EnvelopeRoundTrip() {
        var state = Engine2.newBattle(data: data, difficulty: .hard)
        state.unlockedEndings = ["END_042"]
        store.save(state)

        // 磁盘上必须是信封格式
        let raw = defaults.data(forKey: key)!
        let object = try! JSONSerialization.jsonObject(with: raw) as! [String: Any]
        XCTAssertEqual(object["schemaVersion"] as? Int, E2SaveStore.currentVersion)
        XCTAssertNotNil(object["state"] as? [String: Any])

        guard case .loaded(let restored) = store.loadResult() else {
            return XCTFail("v2 信封必须可读回")
        }
        XCTAssertEqual(restored, state, "round-trip 必须无损")
    }

    // MARK: - 3. 坏档备份

    func testGarbageDataIsBackedUpAndCleared() {
        defaults.set(Data([0x00, 0xFF, 0x13]), forKey: key) // 非法 JSON

        XCTAssertEqual(store.loadResult(), .corruptedBackedUp)
        XCTAssertNil(store.load())
        XCTAssertNil(defaults.data(forKey: key), "坏档必须从主键清除（防止每次启动反复撞档）")

        let backups = store.backupKeys()
        XCTAssertEqual(backups.count, 1, "坏档必须留下一份 .bak 备份")
        let backup = defaults.data(forKey: backups[0])
        XCTAssertEqual(backup, Data([0x00, 0xFF, 0x13]), "备份必须保留原始字节，绝不静默丢档")
    }

    func testValidJSONButUndecodableStateIsBackedUp() {
        // 合法 JSON、像存档、但缺核心字段（如 glasses）——解码必然失败
        writeRaw(["schemaVersion": 2, "state": ["phase": "selectGlass", "coins": 3]])

        XCTAssertEqual(store.loadResult(), .corruptedBackedUp)
        XCTAssertNil(defaults.data(forKey: key))
        XCTAssertEqual(store.backupKeys().count, 1)
    }

    func testFutureVersionSaveIsBackedUpNotLoaded() {
        let stateObject = fullStateJSON()
        let wrapped: [String: Any] = ["schemaVersion": E2SaveStore.currentVersion + 1, "state": stateObject]
        writeRaw(wrapped)

        XCTAssertEqual(store.loadResult(), .corruptedBackedUp,
                       "未来版本存档绝不降级读取（可能丢字段），必须备份后新开局")
        XCTAssertNil(defaults.data(forKey: key))
        XCTAssertEqual(store.backupKeys().count, 1)
    }

    func testRepeatedCorruptionDoesNotOverwriteBackup() {
        defaults.set(Data([0x01]), forKey: key)
        _ = store.loadResult()
        defaults.set(Data([0x02]), forKey: key)
        _ = store.loadResult()
        // 同一秒内的第二次备份带 reason 后缀，两份都必须存活
        XCTAssertGreaterThanOrEqual(store.backupKeys().count, 2)
    }

    // MARK: - 4. clear 语义

    func testClearPreservesBackupsAndEndings() {
        defaults.set(Data([0xAA]), forKey: key)
        _ = store.loadResult() // 产生一份 .bak
        store.saveEndings(["END_007"])

        var state = Engine2.newBattle(data: data, difficulty: .normal)
        state.coins = 99
        store.save(state)
        store.clear()

        XCTAssertNil(store.load(), "clear 后主存档必须清除")
        XCTAssertEqual(store.backupKeys().count, 1, "clear 不得清掉坏档备份")
        XCTAssertEqual(store.loadEndings(), ["END_007"], "clear 不得清掉跨周目结局收集")
    }

    // MARK: - 5. 无存档

    func testEmptySlotReportsEmpty() {
        XCTAssertEqual(store.loadResult(), .empty)
        XCTAssertNil(store.load())
    }
}
