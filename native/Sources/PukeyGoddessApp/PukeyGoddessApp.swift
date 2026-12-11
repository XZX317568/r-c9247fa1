//
//  PukeyGoddessApp.swift
//  SwiftUI entry point — native rewrite, phase 1 skeleton.
//

import SwiftUI

@main
struct PukeyGoddessApp: App {
    @StateObject private var viewModel = GameViewModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(viewModel)
                .preferredColorScheme(.dark)
        }
    }
}
