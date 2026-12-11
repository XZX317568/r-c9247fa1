//
//  ScreenshotTests.swift
//  XCUITest 截图验证套件（v2.1 适配：3 杯制 / 骰子先手 / ping-pong 选杯 /
//  超限弃牌 / Accept+付费 Change 两键 / TP 3 选 1）。
//  在模拟器上真实启动 v2 app，按引擎阶段推进一个回合，沿途用 XCTAttachment
//  把全屏截图写进 .xcresult。
//  CI（build-native-ios.yml 的 screenshots job）用 xcresulttool 把附件
//  导出为 PNG 并上传 artifact，因此这里**不往磁盘写文件**，
//  attachment 是唯一传输通道（xcresult 走不通时整批丢失也在
//  continue-on-error 范围内接受）。
//
//  全程保持宽松序列风格：随机分支（弃牌/TP/连战/提案）任一出现都按
//  「能点什么点什么」推进，不假设固定路径。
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
        // 1. 开局牌桌（playDrinkToBoard）：3 杯背面朝上 + 骰子横幅 + 接受牌桌按钮
        let acceptBoard = button("btnAcceptBoard")
        XCTAssertTrue(acceptBoard.waitForExistence(timeout: 15), "未等到接受牌桌按钮，app 可能启动失败")
        settle(2.5)
        snap("01-board", "开局牌桌：3 杯上酒完成，骰子定先手")

        // 2. 接受牌桌 → 出卡阶段
        acceptBoard.tap()
        settle(2.0)
        snap("02-trick-phase", "接受牌桌后：出卡阶段（可连出多张）")

        // 3. 不出卡 → ping-pong 选杯（若已在选杯阶段也无所谓，按钮点不中只是跳过）
        tapIfExists("btnPassTrick", timeout: 4)
        settle(1.5)

        // 4. 点一杯 → 引擎 ping-pong 自动推进梵并结算（先梵后玩家）
        //    双杯双饮等 modifier 下 btnConfirmGlasses 可能出现，
        //    统一用「优先确认，其次第一杯」的宽松序列。
        tapFirstGlass()
        settle(1.0)
        tapIfExists("btnConfirmGlasses", timeout: 2)
        settle(2.0)
        snap("03-reveal", "选杯揭晓：Cheer 顺序结算（梵先饮、玩家后饮）")

        // 5. 分支收尾：可能出现的后续阶段按宽松优先级推进 ——
        //    超限弃牌（btnConfirmDiscard）/ TP 3 选 1（tpCard0）/
        //    规则提案（btnAcceptRules / btnChangeRule）/ 连战收兵（btnContinueBattle / btnLeave）
        var advanced = false
        if tapIfExists("tpCard0", timeout: 2) {
            settle(1.5)
            advanced = true
        }
        // 弃牌模式下先点一张手牌再确认（手牌无稳定 id，直接确认也可——
        // confirmDiscard 需要选择集非空，点不到手牌时该步自然落空，宽松接受）
        if button("btnConfirmDiscard").waitForExistence(timeout: 2) {
            tapFirstHandCard()
            settle(0.8)
            tapIfExists("btnConfirmDiscard", timeout: 1)
            settle(1.5)
            advanced = true
        }
        // xcresult 附件按内容寻址：若本帧与 03 像素完全相同，两附件会复用同一
        // payload，导出时丢一张。因此在截 04 前优先做一次必然改变画面的操作 ——
        // 规则提案出现时先「换一条/接受」让 UI 必然翻篇；任何分支都没出现时也
        // 至少 settle 等待引擎结算日志滚动（时间戳/日志文本变化保证像素差异）。
        if button("btnAcceptRules").waitForExistence(timeout: 2) {
            // btnChangeRule 在硬币不足时 disabled——点了也无画面变化；
            // 只有 enabled 时才优先「换一条」，否则直接「接受规则」保证翻篇。
            let change = button("btnChangeRule")
            if change.exists, change.isHittable, change.isEnabled {
                change.tap()
            } else {
                _ = tapIfExists("btnAcceptRules", timeout: 1)
            }
            settle(2.0)
            advanced = true
        }
        snap("04-next-phase", "Cheer 后：弃牌/TP/规则提案/连战之一")

        // 6. 规则提案：若 04 前没遇到（时序较晚），这里兜底接受
        if tapIfExists("btnAcceptRules", timeout: 2) {
            settle(2.0)
            advanced = true
        }
        // 7. 宽松收尾：连战/收兵/再战/重开任选能点的
        if tapIfExists("btnContinueBattle", timeout: 2) {
            settle(2.0)
        } else if tapIfExists("btnLeave", timeout: 2) {
            settle(2.0)
        } else if tapIfExists("btnRetry", timeout: 2) {
            settle(2.0)
        } else if tapIfExists("btnRestart", timeout: 2) {
            settle(2.0)
        } else if !advanced {
            settle(1.0)
        }
        // 注意：xcresult 按像素内容寻址附件——若本帧与 04 完全相同
        // （宽松序列一个收尾按钮都没点到、游戏停在同一画面），两附件共享同一
        // payload，导出端只能得到其中一张。这是 xcresult 的固有行为而非丢帧：
        // 5 张全部导出只在每帧画面互异时成立。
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

    /// 点第一杯可点的酒杯。glass0..glass2 的 id 由 E2RootView 赋值（3 杯制）；
    /// 被梵锁定或已消耗的杯 disabled，跳过即可。
    private func tapFirstGlass() {
        for id in 0..<3 {
            let glass = button("glass\(id)")
            if glass.exists && glass.isHittable && glass.isEnabled {
                glass.tap()
                return
            }
        }
    }

    /// 弃牌模式下手牌没有稳定 id：在屏幕下半部点一个可击中的静态文本/按钮区域
    /// （宽松策略 —— 点不中也只是弃牌选择为空，后续步骤自然跳过）。
    private func tapFirstHandCard() {
        // 手牌卡片包含 rank 描述文本，竖屏位于中下区域；横屏/iPad 在右栏。
        // 选屏幕上任意可点的 🃏 卡片容器：直接点中部偏下坐标不可靠，
        // 退而求其次点第一个 hittable 且非按钮标识的卡片（SwiftUI 手牌按钮无 id）。
        // 简化：扫描中间区域的 buttons 跳过已知 id。
        let known: Set<String> = [
            "btnAcceptBoard", "btnReroll", "btnPassTrick", "btnConfirmGlasses",
            "btnConfirmDiscard", "btnAcceptRules", "btnChangeRule", "btnLeave",
            "btnContinueBattle", "btnLeaveSoulBar", "btnRetry", "btnRestart", "btnWipeSave",
        ]
        for el in app.buttons.allElementsBoundByIndex {
            let id = el.identifier
            if !known.contains(id), el.isHittable, el.frame.width > 100, el.frame.width < 200 {
                el.tap()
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
