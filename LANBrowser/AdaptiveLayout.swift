import SwiftUI
import UIKit

/// The fold of the iPhone Duo’s inner display, in the window’s coordinate space.
struct Fold: Equatable, Sendable {
    /// The folding region, including the margins the system keeps clear around it.
    var frame: CGRect

    /// True when the fold runs side to side, as when the device is half folded like a laptop.
    var isHorizontal: Bool { frame.width > frame.height }

    /// The active fold crossing a view, or nil unless the device is partially folded.
    static func active(in proxy: GeometryProxy) -> Fold? {
        let origin = proxy.frame(in: .global).origin
        guard #available(iOS 27.1, *) else { return nil }
        return proxy.reservedRegions(kind: .division).first(where: \.isActive)
            .map { Fold(frame: $0.frame.offsetBy(dx: origin.x, dy: origin.y)) }
    }

    /// The fold in the coordinate space of a view whose top-leading corner is at `origin`.
    func relative(to origin: CGPoint) -> Fold {
        Fold(frame: frame.offsetBy(dx: -origin.x, dy: -origin.y))
    }

    /// The width of a fold that runs top to bottom through a view, even while the display lies flat.
    static func verticalWidth(in proxy: GeometryProxy) -> CGFloat? {
        guard #available(iOS 27.1, *) else { return nil }
        return proxy.reservedRegions(kind: .division, options: .includeInactive)
            .first { $0.frame.height > $0.frame.width }?.frame.width
    }

    /// The pane before a fold that runs top to bottom, when it’s wide enough to read in.
    var leadingPaneWidth: CGFloat? {
        !isHorizontal && frame.minX >= 320 ? frame.minX : nil
    }
}

extension View {
    /// Keeps content in the pane before an active fold: above it, or on its leading side when
    /// the fold runs top to bottom and that side is wide enough. Otherwise the content fills the view.
    func inFirstPane(of fold: Fold?) -> some View {
        frame(width: fold?.leadingPaneWidth,
              height: fold.flatMap { $0.isHorizontal ? $0.frame.minY : nil })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Keeps a full-width strip’s content on the leading side of a fold that runs top to bottom.
    func leadingOfFold(_ fold: Fold?) -> some View {
        frame(width: fold?.leadingPaneWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the software or shortcuts keyboard is on screen for this app, if it’s up.
@MainActor final class KeyboardState: ObservableObject {
    @Published private(set) var frame: CGRect?
    var isVisible: Bool { frame != nil }
    private var observations: [NotificationCenter.ObservationToken] = []

    init() {
        observations = [
            NotificationCenter.default.addObserver(of: UIScreen.self, for: .keyboardWillShow) { [weak self] (message: UIResponder.KeyboardWillShowMessage) in
                self?.update(message.endFrame, on: message.screen, isLocal: message.isLocal)
            },
            // A hardware keyboard can swap the software keyboard for the shortcuts bar without hiding it.
            NotificationCenter.default.addObserver(of: UIScreen.self, for: .keyboardWillChangeFrame) { [weak self] (message: UIResponder.KeyboardWillChangeFrameMessage) in
                self?.update(message.endFrame, on: message.screen, isLocal: message.isLocal)
            },
            NotificationCenter.default.addObserver(of: UIScreen.self, for: .keyboardWillHide) { [weak self] _ in
                self?.frame = nil
            },
        ]
    }

    private func update(_ endFrame: CGRect, on screen: UIScreen, isLocal: Bool) {
        let onScreen = endFrame.intersection(screen.bounds)
        frame = isLocal && !onScreen.isEmpty ? onScreen : nil
    }
}

/// The idiom of the scene a view renders in, read from its traits rather than from `UIDevice`.
// A hand-written key rather than @Entry: CodeQL's traced Swift build can't load macro plugins.
private struct InterfaceIdiomKey: EnvironmentKey, UITraitBridgedEnvironmentKey {
    static let defaultValue = UIUserInterfaceIdiom.unspecified

    static func read(from traitCollection: UITraitCollection) -> UIUserInterfaceIdiom {
        traitCollection.userInterfaceIdiom
    }

    static func write(to mutableTraits: inout UIMutableTraits, value: UIUserInterfaceIdiom) {
        mutableTraits.userInterfaceIdiom = value
    }
}

extension EnvironmentValues {
    var interfaceIdiom: UIUserInterfaceIdiom {
        get { self[InterfaceIdiomKey.self] }
        set { self[InterfaceIdiomKey.self] = newValue }
    }
}

/// Whether the system puts bars in a vertical strip on this display, as on the closed iPhone Duo.
// A hand-written key rather than @Entry: CodeQL's traced Swift build can't load macro plugins.
private struct VerticalBarKey: EnvironmentKey, UITraitBridgedEnvironmentKey {
    static let defaultValue = false

    static func read(from traitCollection: UITraitCollection) -> Bool {
        guard #available(iOS 27.1, *) else { return false }
        return traitCollection.verticalBarEdge != .unspecified
    }

    // The system decides where the vertical bar goes, so there is nothing to write back.
    static func write(to mutableTraits: inout UIMutableTraits, value: Bool) {}
}

extension EnvironmentValues {
    var hasVerticalBar: Bool {
        get { self[VerticalBarKey.self] }
        set { self[VerticalBarKey.self] = newValue }
    }
}
