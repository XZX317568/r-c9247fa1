//
//  PukeyGoddessApp.swift
//  SwiftUI entry point — 引擎 v2（GameCore2）为默认界面。
//  v1 经典版文件（RootView/GameViewModel）保留在 target 内，未删除；
//  若需对比可在代码中临时换回 RootView + GameViewModel。
//

import SwiftUI

@main
struct PukeyGoddessApp: App {
    @StateObject private var viewModel = E2GameViewModel()

    var body: some Scene {
        WindowGroup {
            E2RootView()
                .environmentObject(viewModel)
                .preferredColorScheme(.dark)
        }
    }
}
