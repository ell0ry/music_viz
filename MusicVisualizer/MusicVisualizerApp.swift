//
//  MusicVisualizerApp.swift
//  MusicVisualizer
//
//  Created by Herring, Elliot on 5/9/26.
//

import SwiftUI

@main
struct MusicVisualizerApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = (phase == .active)
        }
    }
}
