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
        self.displayID = screen.displayID
        self.localizedName = screen.localizedName
    }

    func matches(_ screen: NSScreen) -> Bool {
        if let savedID = displayID, let id = screen.displayID, savedID == id { return true }
        return localizedName == screen.localizedName
    }
}

@MainActor
final class ScreenSelector: ObservableObject {
    static let shared = ScreenSelector()

    @Published private(set) var availableScreens: [NSScreen] = []
    @Published private(set) var selectedScreen: NSScreen?
    @Published var selectionMode: ScreenSelectionMode = .automatic

    private static let modeKey = "screenSelectionMode"
    private static let idKey = "selectedScreenIdentifier"
    private var savedIdentifier: ScreenIdentifier?
    private var followMouseCancellable: AnyCancellable?

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.modeKey), let m = ScreenSelectionMode(rawValue: raw) {
            selectionMode = m
        }
        if let data = UserDefaults.standard.data(forKey: Self.idKey) {
            savedIdentifier = try? JSONDecoder().decode(ScreenIdentifier.self, from: data)
        }
        refreshScreens()
        updateFollowMouseSubscription()
    }

    func refreshScreens() {
        let screens = NSScreen.screens
        if availableScreens.map(\.displayID) != screens.map(\.displayID) || availableScreens.map(\.frame) != screens.map(\.frame) {
            availableScreens = screens
        }
        let next = resolve(from: screens)
        if selectedScreen?.displayID != next?.displayID || selectedScreen?.frame != next?.frame {
            selectedScreen = next
        }
    }

    func selectScreen(_ screen: NSScreen) {
        applySelection(mode: .specificScreen, identifier: ScreenIdentifier(screen: screen), resolved: screen)
    }

    func selectAutomatic() {
        applySelection(mode: .automatic, identifier: nil, resolved: nil)
    }

    func selectFollowMouse() {
        applySelection(mode: .followMouse, identifier: nil, resolved: nil)
    }

    private func applySelection(mode: ScreenSelectionMode, identifier: ScreenIdentifier?, resolved: NSScreen?) {
        selectionMode = mode
        savedIdentifier = identifier
        selectedScreen = resolved ?? resolve(from: availableScreens)
        save()
        updateFollowMouseSubscription()
        NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
    }

    nonisolated static func screenIndex(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }

    private func resolve(from screens: [NSScreen]) -> NSScreen? {
        let fallback = screens.first(where: \.isBuiltinDisplay) ?? screens.first ?? NSScreen.main
        switch selectionMode {
        case .specificScreen:
            return savedIdentifier.flatMap { id in screens.first { id.matches($0) } } ?? fallback
        case .followMouse:
            let loc = NSEvent.mouseLocation
            if let idx = Self.screenIndex(containing: loc, in: screens.map(\.frame)) {
                return screens[idx]
            }
            return fallback
        case .automatic:
            return fallback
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
                guard screens.count > 1,
                      AppDelegate.shared?.windowController?.viewModel.status != .opened,
                      let target = screens.first(where: { $0.frame.contains(point) }) else { return }
                if self.selectedScreen?.frame != target.frame {
                    self.availableScreens = screens
                    self.selectedScreen = target
                    NotificationCenter.default.post(name: .lumoraScreenSelectionDidChange, object: nil)
                }
            }
    }

    private func save() {
        UserDefaults.standard.set(selectionMode.rawValue, forKey: Self.modeKey)
        if let id = savedIdentifier, let data = try? JSONEncoder().encode(id) {
            UserDefaults.standard.set(data, forKey: Self.idKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.idKey)
        }
    }
}

extension Notification.Name {
    static let lumoraScreenSelectionDidChange = Notification.Name("com.conbenksl.lumora.screenSelectionDidChange")
}
