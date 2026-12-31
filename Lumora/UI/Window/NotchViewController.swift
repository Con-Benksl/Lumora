//
//  NotchViewController.swift
//  Lumora
//

import AppKit
import SwiftUI

class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    var hitTestRect: () -> CGRect = { .zero }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard hitTestRect().contains(localPoint) else { return nil }
        return super.hitTest(point)
    }
}

class NotchViewController: NSViewController {
    private let viewModel: NotchViewModel

    init(viewModel: NotchViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let hostingView = PassThroughHostingView(rootView: NotchView(viewModel: viewModel))
        hostingView.hitTestRect = { [weak self, weak hostingView] in
            guard let self, let hostingView, let window = hostingView.window else { return .zero }
            let screenRect = self.viewModel.geometry.openedScreenRect(for: self.viewModel.interactionSize)
            return hostingView.convert(window.convertFromScreen(screenRect), from: nil)
        }
        self.view = hostingView
    }
}
