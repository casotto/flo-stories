//
//  App.swift
//  flo
//
//  Created by rizaldy on 01/06/24.
//

import AVFoundation
import Nuke
import SwiftUI
import UIKit

@main
struct FloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        #if DEBUG
            // `-FLOUITest YES` (floUITests): start logged out, with no animations, so
            // every UI test begins from the same state whatever the simulator holds.
            if UserDefaults.standard.bool(forKey: "FLOUITest") {
                UIView.setAnimationsEnabled(false)
                try? KeychainManager.removeAuthCreds()
                try? KeychainManager.removeAuthPassword()
            }
        #endif
        StreamCacheManager.shared.reconcile()
        if ForceOffline.isOn {
            ForceOffline.install()
            let configuration = DataLoader.defaultConfiguration
            ForceOffline.apply(to: configuration)
            ImagePipeline.shared = ImagePipeline {
                $0.dataLoader = DataLoader(configuration: configuration)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
