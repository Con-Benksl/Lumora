//
//  PanelAnimationContract.swift
//  Lumora
//

import AppKit
import SwiftUI

enum PanelMotion {
    static let openSpring = Spring(duration: 0.42, bounce: 0.14)
    static let closeSpring = Spring(duration: 0.34, bounce: 0.0)
}

final class PanelPresentation {
    weak var view: NSView?

    var size: CGSize? {
        guard let view, view.superview != nil else { return nil }
        let size = view.layer?.presentation()?.bounds.size ?? view.bounds.size
        return size.width > 0 && size.height > 0 ? size : nil
    }
}

struct PanelPresentationReader: NSViewRepresentable {
    let presentation: PanelPresentation

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        presentation.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension Animation {
    static let panelOpen = Animation.spring(PanelMotion.openSpring)
    static let panelClose = Animation.spring(PanelMotion.closeSpring)
    static let notchMorph = Animation.spring(duration: 0.34, bounce: 0.08)
}

extension AnyTransition {
    static func panelContent(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.94, anchor: .top))
                .animation(.easeOut(duration: 0.22).delay(0.06)),
            removal: .opacity
                .animation(.easeOut(duration: 0.10))
        )
    }

    static func panelCompact(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.14)),
            removal: .opacity.animation(.easeOut(duration: 0.08))
        )
    }
}
