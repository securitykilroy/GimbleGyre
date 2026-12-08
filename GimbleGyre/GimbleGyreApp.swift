//
//  GimbleGyreApp.swift
//  GimbleGyre
//
//  Created by Ric Messier on 12/8/26.
//

import SwiftUI

@main
struct GimbleGyreApp: App {
    private let hostModel = AudioUnitHostModel()

    var body: some Scene {
        WindowGroup {
            ContentView(hostModel: hostModel)
        }
    }
}
