//
//  CadenceClassicApp.swift
//  CadenceClassic
//

import AVFoundation
import SwiftUI

@main
struct CadenceClassicApp: App {
    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    var body: some Scene {
        WindowGroup {
            ClassicRootView()
                .preferredColorScheme(.dark)
                .task {
                    await ClassicAccount.shared.restore()
                }
        }
    }
}
