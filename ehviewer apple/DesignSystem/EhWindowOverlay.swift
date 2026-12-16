//
//  EhWindowOverlay.swift
//  ehviewer apple
//
//  The window's one layer for Android's window-level surfaces: AlertDialogs, popup menus and
//  first-run guides. Android adds them to their own window (or the decor view), so the dim
//  covers the status bar and the navigation bar as well. A scene is clipped below the status
//  bar and above the tab bar area, so a surface drawn in the scene's own overlay left both
//  bright; scenes hand their surfaces to this layer instead, which the shell installs over
//  everything it draws.
//

import SwiftUI

/// Shows dialogs that are not driven by a view's state (settings' message, choice and
/// progress dialogs). State-driven surfaces use `ehWindowOverlay(isPresented:content:)`.
@MainActor
@Observable
final class EhDialogPresenter {
    fileprivate(set) var current: AnyView?
    fileprivate var token = 0
    /// Whether a modal surface (a dialog, a popup menu) is up in this layer. Android's dialog
    /// window then takes every touch, so the window's own gesture recognizers (the drawers'
    /// drags and scrim taps, the shell's rightward swipe) ask this when a touch begins. Not observed: as
    /// view state it ran the shell's body again for every dialog shown or dismissed.
    @ObservationIgnored fileprivate(set) var isModalShown = false

    func present<Dialog: View>(_ dialog: Dialog) {
        token += 1
        current = AnyView(dialog)
    }

    func dismiss() {
        current = nil
    }
}

private struct EhDialogPresenterKey: EnvironmentKey {
    static let defaultValue: EhDialogPresenter? = nil
}

/// Closes a dialog shown by `EhDialogPresenter.present`; nil for state-driven dialogs, which
/// close by clearing their state.
private struct EhDialogDismissKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    var ehDialogs: EhDialogPresenter? {
        get { self[EhDialogPresenterKey.self] }
        set { self[EhDialogPresenterKey.self] = newValue }
    }

    var ehDialogDismiss: (@MainActor () -> Void)? {
        get { self[EhDialogDismissKey.self] }
        set { self[EhDialogDismissKey.self] = newValue }
    }
}

/// One surface a view hands to the window layer, in view order (later ones on top).
private struct EhWindowOverlayEntry: Identifiable {
    let id: UUID
    let view: AnyView
}

private struct EhWindowOverlayKey: PreferenceKey {
    static let defaultValue: [EhWindowOverlayEntry] = []
    static func reduce(value: inout [EhWindowOverlayEntry], nextValue: () -> [EhWindowOverlayEntry]) {
        EhBodyCounter.count("EhWindowOverlayKey.reduce")
        value += nextValue()
    }
}

/// Whether any surface is shown: the content under it then leaves the accessibility tree,
/// as Android's dialog window takes focus from the activity's.
private struct EhWindowOverlayShownKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    /// Installs the window layer. The shell does it once over everything it draws; a sheet,
    /// which is a window of its own, gets its own (`ehSheetSurface`). Views shown outside
    /// both (the More tab's settings, macOS) install one unless an enclosing view did.
    ///
    /// The layer's presenter goes down to its content as `ehDialogs`. A view outside the layer
    /// that must know whether a modal surface is up in it (the shell, for its rightward swipe) owns
    /// the presenter and passes it in.
    func ehWindowOverlayHost(replacing: Bool = false, presenter: EhDialogPresenter? = nil) -> some View {
        modifier(EhWindowOverlayHost(replacing: replacing, given: presenter))
    }

    /// A layer of a surface that is itself in the window layer (a dialog), for the popups it
    /// opens, such as a Spinner's dropdown. Dialogs it presents still go to the window's presenter.
    func ehWindowOverlaySublayer() -> some View {
        modifier(EhWindowOverlayHost(replacing: true, keepsPresenter: true))
    }

    /// Shows `content` in the window layer while `isPresented`. Only the active scene's
    /// surfaces are shown: hidden scenes stay in the shell's stack.
    ///
    /// A modal surface (a dialog, a popup menu) takes the content under it out of the
    /// accessibility tree. A non-modal one (a PopupWindow that is not focusable, such as the
    /// list thumbnail's tag popup) leaves the content reachable, as Android leaves the window
    /// behind it touchable.
    func ehWindowOverlay<Content: View>(isPresented: Bool, modal: Bool = true,
                                        @ViewBuilder content: () -> Content) -> some View {
        modifier(EhWindowOverlayItem(isPresented: isPresented, modal: modal, overlay: content()))
    }
}

private struct EhWindowOverlayHost: ViewModifier {
    let replacing: Bool
    var keepsPresenter = false
    var given: EhDialogPresenter? = nil
    @Environment(\.ehDialogs) private var inherited
    @State private var own = EhDialogPresenter()
    @State private var isShowing = false

    private var presenter: EhDialogPresenter { given ?? own }

    func body(content: Content) -> some View {
        let _ = EhDiagnostics.count("EhWindowOverlayHost")
        if inherited != nil && !replacing {
            content
        } else if keepsPresenter, let inherited {
            content
                .accessibilityHidden(isShowing)
                .onPreferenceChange(EhWindowOverlayShownKey.self) { isShowing = $0 }
                .overlayPreferenceValue(EhWindowOverlayKey.self) { entries in
                    ZStack {
                        ForEach(entries) { entry in entry.view }
                    }
                    .environment(\.ehDialogs, inherited)
                }
                .modifier(EhWindowOverlayConsumed())
        } else {
            content
                .accessibilityHidden(isShowing || presenter.current != nil)
                .onPreferenceChange(EhWindowOverlayShownKey.self) { isShowing = $0 }
                .overlayPreferenceValue(EhWindowOverlayKey.self) { entries in
                    ZStack {
                        ForEach(entries) { entry in entry.view }
                        if let dialog = presenter.current {
                            dialog
                                .environment(\.ehDialogDismiss, { [presenter] in presenter.dismiss() })
                                .id(presenter.token)
                        }
                    }
                    .environment(\.ehDialogs, presenter)
                }
                .modifier(EhWindowOverlayConsumed())
                .environment(\.ehDialogs, presenter)
                .onChange(of: isShowing || presenter.current != nil, initial: true) { [presenter] _, shown in
                    presenter.isModalShown = shown
                }
        }
    }
}

/// A layer draws the surfaces handed to it and keeps them: `overlayPreferenceValue` reads the
/// preferences without stopping them, so a layer nested in another one in the same window (the
/// reader read directly from a list lies in the shell's layer) would otherwise have its
/// surfaces drawn a second time by the enclosing layer: two 菜单 dialogs, twice the dim.
private struct EhWindowOverlayConsumed: ViewModifier {
    func body(content: Content) -> some View {
        content
            .transformPreference(EhWindowOverlayKey.self) { $0 = [] }
            .transformPreference(EhWindowOverlayShownKey.self) { $0 = false }
    }
}

private struct EhWindowOverlayItem<Overlay: View>: ViewModifier {
    let isPresented: Bool
    var modal = true
    let overlay: Overlay
    @Environment(\.ehDialogs) private var host
    @Environment(\.ehWorkspaceIsActive) private var isActive
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let _ = EhBodyCounter.count("EhWindowOverlayItem")
        if host == nil {
            content.overlay { if isPresented { overlay } }
        } else {
            let shown = isPresented && isActive
            // Added to, not replacing, what the content hands up: a scene chains several.
            content
                .transformPreference(EhWindowOverlayKey.self) { entries in
                    if shown { entries.append(EhWindowOverlayEntry(id: id, view: AnyView(overlay))) }
                }
                .transformPreference(EhWindowOverlayShownKey.self) { $0 = $0 || (shown && modal) }
        }
    }
}
