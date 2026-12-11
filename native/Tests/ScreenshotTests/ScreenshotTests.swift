//
//  ScreenshotTests.swift
//  XCUITest 截图验证套件：在模拟器上真实启动 v2 app，按引擎阶段推进
//  一个回合，沿途用 XCTAttachment 把全屏截图写进 .xcresult。
//  CI（build-native-ios.yml 的 screenshots job）用 xcresulttool 把附件
//  导出为 PNG 并上传 artifact，因此这里**不往磁盘写文件**，
//  attachment 是唯一传输通道（xcresult 走不通时整批丢失也在
//  continue-on-error 范围内接受）。
//

import XCTest

final class ScreenshotTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        // 冷启动：清掉模拟器里可能残留的存档，保证截图内容可复现
        app.launchEnvironment["PG_WIPE_SAVE"] = "1"
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - 主流程：一个回合的关键阶段各截一张

    func testGameplayScreenshotTour() throws {
        // 1. 开局牌桌（playDrinkToBoard）：6 杯背面朝上 + 接受牌桌按钮
        let acceptBoard = button("btnAcceptBoard")
        XCTAssertTrue(acceptBoard.waitForExistence(timeout: 15), "未等到接受牌桌按钮，app 可能启动失败")
        settle(2.5)
        snap("01-board", "开局牌桌：6 杯上酒完成")

        // 2. 接受牌桌 → 出卡阶段
        acceptBoard.tap()
        settle(2.0)
        snap("02-trick-phase", "接受牌桌后：出卡/选杯阶段")

        // 3. 不出卡 → 选杯（若已在选杯阶段也无所谓，按钮点不中只是跳过）
        tapIfExists("btnPassTrick", timeout: 4)
        settle(1.5)

        // 4. 点一杯 → 引擎瞬时结算（selectedGlassBoth/cheer）落到 drawCard
        //    双杯双饮等 modifier 下 btnSkipSelect / btnConfirmGlasses 可能出现，
        //    统一用「优先 skip，其次第一杯，必要时确认」的宽松序列。
        if tapIfExists("btnSkipSelect", timeout: 2) {
            settle(1.5)
        } else {
            tapFirstGlass()
            settle(1.0)
            tapIfExists("btnConfirmGlasses", timeout: 2)
            settle(2.0)
        }
        snap("03-reveal", "选杯揭晓：Cheer 结算 + 抽卡面板")

        // 5. 继续 ▶ → 下一阶段（新回合牌桌 / 规则提案 / 继续连战 / 结算）
        if tapIfExists("btnNext", timeout: 4) {
            settle(2.0)
        }
        snap("04-next-phase", "继续后：下一回合或规则提案")

        // 6. 宽松收尾：拒绝规则提案或收兵，截最终状态
        if tapIfExists("btnRejectRules", timeout: 2) {
            settle(2.0)
        } else if tapIfExists("btnLeave", timeout: 2) {
            settle(2.0)
        }
        snap("05-final", "收尾状态")
    }

    // MARK: - Helpers

    /// SwiftUI Button 在无障碍树里可能是 button 也可能是 otherElement，
    /// 用任意元素查询最稳。
    private func button(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    @discardableResult
    private func tapIfExists(_ identifier: String, timeout: TimeInterval) -> Bool {
        let el = button(identifier)
        guard el.waitForExistence(timeout: timeout), el.isHittable else { return false }
        el.tap()
        return true
    }

    /// 点第一杯可点的酒杯。glass0..glass5 的 id 由 E2RootView 赋值；
    /// 被梵先手锁定或已消耗的杯 disabled，跳过即可。
    private func tapFirstGlass() {
        for id in 0..<6 {
            let glass = button("glass\(id)")
            if glass.exists && glass.isHittable && glass.isEnabled {
                glass.tap()
                return
            }
        }
    }

    /// 全屏截图并作为 XCTAttachment 存进 xcresult（CI 提取的唯一通道）。
    private func snap(_ name: String, _ label: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        NSLog("[ScreenshotTests] \(name): \(label)")
    }

    private func settle(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
