//
//  ScreenSelector.swift
//  Lumora
//

import AppKit
import Combine
import Foundation

enum ScreenSelectionMode: String, Codable { case automatic, specificScreen }

struct ScreenIdentifier: Codable, Equatable, Hashable {
    let displayID: CGDirectDisplayID?
    let localizedName: String

    init(screen: NSScreen) {
        self.displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        self.localizedName = screen.localizedName
    }

    func matches(_ screen: NSScreen) -> Bool {
        if let savedID = displayID,
           let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
           savedID == id { return true }
        return localizedName == screen.localizedName
    }
}

@MainActor
final class ScreenSelector: ObservableObject {
    static let shared = ScreenSelector()

    @Published private(set) var availableScreens: [NSScreen] = []
    @Published private(set) var selectedScreen: NSScreen?
    @Published var selectionMode: ScreenSelectionMode = .automatic

    private let modeKey = "screenSelectionMode"
    private let idKey = "selectedScreenIdentifier"
    private var savedIdentifier: ScreenIdentifier?

    private init() {
        if let raw = UserDefaults.standard.string(forKey: modeKey), let m = ScreenSelectionMode(rawValue: raw) {
            selectionMode = m
        }
        if let data = UserDefaults.standard.data(forKey: idKey) {
            savedIdentifier = try? JSONDecoder().decode(ScreenIdentifier.self, from: data)
        }
        refreshScreens()
    }

    func refreshScreens() {
        availableScreens = NSScreen.screens
        selectedScreen = resolve()
    }

    func selectScreen(_ screen: NSScreen) {
        selectionMode = .specificScreen
        savedIdentifier = ScreenIdentifier(screen: screen)
        selectedScreen = screen
        save()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    func selectAutomatic() {
        selectionMode = .automatic
        savedIdentifier = nil
        selectedScreen = resolve()
        save()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    private func resolve() -> NSScreen? {
        if selectionMode == .specificScreen, let id = savedIdentifier,
           let match = availableScreens.first(where: { id.matches($0) }) { return match }
        return NSScreen.builtin ?? NSScreen.main
    }

    private func save() {
        UserDefaults.standard.set(selectionMode.rawValue, forKey: modeKey)
        if let id = savedIdentifier, let data = try? JSONEncoder().encode(id) {
            UserDefaults.standard.set(data, forKey: idKey)
        } else {
            UserDefaults.standard.removeObject(forKey: idKey)
        }
    }
}

extension Notification.Name {
    static let lumoraScreenSelectionDidChange = Notification.Name("com.conbenksl.lumora.screenSelectionDidChange")
}
