//
//  ScreenSelector.swift
//  Lumora
//

import AppKit
import Combine
import Foundation

enum ScreenSelectionMode: String, Codable { case automatic, followMouse, specificScreen }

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
    private var followMouseCancellable: AnyCancellable?

    private init() {
        if let raw = UserDefaults.standard.string(forKey: modeKey), let m = ScreenSelectionMode(rawValue: raw) {
            selectionMode = m
        }
        if let data = UserDefaults.standard.data(forKey: idKey) {
            savedIdentifier = try? JSONDecoder().decode(ScreenIdentifier.self, from: data)
        }
        refreshScreens()
        updateFollowMouseSubscription()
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
        updateFollowMouseSubscription()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    func selectAutomatic() {
        selectionMode = .automatic
        savedIdentifier = nil
        selectedScreen = resolve()
        save()
        updateFollowMouseSubscription()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    func selectFollowMouse() {
        selectionMode = .followMouse
        savedIdentifier = nil
        selectedScreen = resolve()
        save()
        updateFollowMouseSubscription()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    nonisolated static func screenIndex(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex(where: { $0.contains(point) })
    }

    private func resolve() -> NSScreen? {
        switch selectionMode {
        case .specificScreen:
            if let id = savedIdentifier,
               let match = availableScreens.first(where: { id.matches($0) }) {
                return match
            }
            return NSScreen.builtin ?? NSScreen.main
        case .followMouse:
            let loc = NSEvent.mouseLocation
            if let idx = Self.screenIndex(containing: loc, in: availableScreens.map(\.frame)) {
                return availableScreens[idx]
            }
            return NSScreen.builtin ?? NSScreen.main
        case .automatic:
            return NSScreen.builtin ?? NSScreen.main
        }
    }

    private func updateFollowMouseSubscription() {
        followMouseCancellable?.cancel()
        followMouseCancellable = nil
        guard selectionMode == .followMouse else { return }

        followMouseCancellable = EventMonitors.shared.mouseLocation
            .throttle(for: .milliseconds(350), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] point in
                guard let self else { return }
                let screens = NSScreen.screens
                guard screens.count > 1 else { return }
                if AppDelegate.shared?.windowController?.viewModel.status == .opened { return }
                guard let idx = Self.screenIndex(containing: point, in: screens.map(\.frame)) else { return }
                let target = screens[idx]
                if self.selectedScreen?.frame != target.frame {
                    self.availableScreens = screens
                    self.selectedScreen = target
                    NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
                }
            }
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
