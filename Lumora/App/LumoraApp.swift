//
//  LumoraApp.swift
//  Lumora
//

import SwiftUI

@main
struct LumoraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") {
                        SettingsWindowController.shared.show()
                    }
                    .keyboardShortcut(",")
                }
            }
    }
}
