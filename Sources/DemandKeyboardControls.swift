import SwiftUI
import AppKit
import QuartzCore

private struct DemandKeyboardIdentifierKey: EnvironmentKey { static let defaultValue = "" }
private struct DemandKeyboardSelectionKey: EnvironmentKey { static let defaultValue = false }
private struct WorkspaceKeyboardControlKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var demandKeyboardIdentifier: String {
        get { self[DemandKeyboardIdentifierKey.self] }
        set { self[DemandKeyboardIdentifierKey.self] = newValue }
    }
    var demandKeyboardSelected: Bool {
        get { self[DemandKeyboardSelectionKey.self] }
        set { self[DemandKeyboardSelectionKey.self] = newValue }
    }
    var workspaceKeyboardControl: Bool {
        get { self[WorkspaceKeyboardControlKey.self] }
        set { self[WorkspaceKeyboardControlKey.self] = newValue }
    }
}

/// Keep the original button rendering and mouse behavior, and expose the same action to the keyboard.
struct DemandKeyboardButtonStyle<Base: ButtonStyle>: PrimitiveButtonStyle {
    let base: Base
    @Environment(\.demandFloatingCanvas) private var enabled
    @Environment(\.workspaceKeyboardControl) private var workspaceControl

    func makeBody(configuration: Configuration) -> some View {
        pointerButton(configuration)
            .overlay {
                if enabled || workspaceControl {
                    DemandKeyboardActionTarget(action: configuration.trigger)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    @ViewBuilder private func pointerButton(_ configuration: Configuration) -> some View {
        if Base.self == PlainButtonStyle.self {
            Button(configuration).buttonStyle(DBoardPlainButtonStyle())
        } else {
            Button(configuration).buttonStyle(base)
        }
    }
}

struct DemandKeyboardPrimitiveButtonStyle<Base: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let base: Base
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.demandFloatingCanvas) private var enabled
    @Environment(\.workspaceKeyboardControl) private var workspaceControl

    func makeBody(configuration: Configuration) -> some View {
        pointerButton(configuration)
            // Filled native buttons need a deeper tone for their white labels.
            .tint(Base.self == BorderedProminentButtonStyle.self
                  ? theme.current.controlAccent : theme.current.accentPrimary)
            .overlay {
                if enabled || workspaceControl {
                    DemandKeyboardActionTarget(action: configuration.trigger)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    @ViewBuilder private func pointerButton(_ configuration: Configuration) -> some View {
        if Base.self == PlainButtonStyle.self {
            Button(configuration).buttonStyle(DBoardPlainButtonStyle())
        } else {
            Button(configuration).buttonStyle(base)
        }
    }
}

struct DemandKeyboardDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .dboardFont(size: 9, weight: .semibold).foregroundStyle(.secondary).frame(width: 10)
                    configuration.label
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.demandButtonStyle(.plain)
            if configuration.isExpanded { configuration.content.demandKeyboardID("") }
        }
    }
}

struct DemandKeyboardToggleStyle: ToggleStyle {
    @Environment(\.demandFloatingCanvas) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.checkbox)
            .overlay {
                if enabled {
                    DemandKeyboardActionTarget { configuration.isOn.toggle() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }
}

extension View {
    func demandButtonStyle<S: ButtonStyle>(_ style: S) -> some View {
        buttonStyle(DemandKeyboardButtonStyle(base: style))
    }
    func demandButtonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        buttonStyle(DemandKeyboardPrimitiveButtonStyle(base: style))
    }
    func demandKeyboardID(_ id: String) -> some View {
        environment(\.demandKeyboardIdentifier, id)
    }
    func workspaceKeyboardControl(_ id: String, enabled: Bool = true) -> some View {
        demandKeyboardID(id).environment(\.workspaceKeyboardControl, enabled)
    }
    func demandKeyboardSelected(_ selected: Bool) -> some View {
        environment(\.demandKeyboardSelected, selected)
    }
    @ViewBuilder func demandMenuStyle<S: MenuStyle>(_ style: S) -> some View {
        if S.self == BorderlessButtonMenuStyle.self {
            menuStyle(DBoardMenuStyle()).demandKeyboardMenu()
        } else {
            menuStyle(style).demandKeyboardMenu()
        }
    }
    func demandKeyboardMenu() -> some View {
        modifier(DemandKeyboardMenuModifier())
    }
}

private struct DemandKeyboardMenuModifier: ViewModifier {
    @Environment(\.demandFloatingCanvas) private var enabled
    func body(content: Content) -> some View {
        content.overlay {
            if enabled { DemandKeyboardMenuTarget() }
        }
    }
}

private struct DemandKeyboardActionTarget: NSViewRepresentable {
    let action: () -> Void
    @ObservedObject private var preferences = WorkspacePreferences.shared
    @Environment(\.isEnabled) private var enabled
    @Environment(\.demandKeyboardIdentifier) private var identifier
    @Environment(\.demandKeyboardSelected) private var selected
    @Environment(\.dboardFocusColor) private var focusColor
    @Environment(\.workspaceKeyboardControl) private var workspaceControl

    func makeNSView(context: Context) -> DemandKeyboardActionView {
        let view = DemandKeyboardActionView()
        view.workspaceControl = workspaceControl
        return view
    }
    func updateNSView(_ view: DemandKeyboardActionView, context: Context) {
        view.action = action
        view.workspaceControl = workspaceControl
        view.tabNavigationEnabled = preferences.tabNavigationEnabled
        view.enabled = enabled
        view.keyboardIdentifier = identifier
        view.selected = selected
        view.focusColor = focusColor
    }
}

private struct DemandKeyboardMenuTarget: NSViewRepresentable {
    @ObservedObject private var preferences = WorkspacePreferences.shared
    @Environment(\.demandFloatingCanvas) private var active
    @Environment(\.isEnabled) private var enabled
    @Environment(\.demandKeyboardIdentifier) private var identifier
    @Environment(\.dboardFocusColor) private var focusColor

    func makeNSView(context: Context) -> DemandKeyboardActionView { DemandKeyboardActionView() }
    func updateNSView(_ view: DemandKeyboardActionView, context: Context) {
        view.enabled = active && enabled
        view.tabNavigationEnabled = preferences.tabNavigationEnabled
        view.focusColor = focusColor
        view.keyboardIdentifier = identifier
        view.action = { [weak view] in
            guard let view, let window = view.window else { return }
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            NSApp.postEvent(mouse(.leftMouseUp), atStart: false)
            window.sendEvent(mouse(.leftMouseDown))
        }
    }
}

/// This overlay receives focus and keyboard events, while all pointer events reach the original control.
final class DemandKeyboardActionView: NSView {
    static let focusRingIdleDelay: TimeInterval = 2.5
    var action: (() -> Void)?
    var enabled = true
    var tabNavigationEnabled = false {
        didSet {
            guard tabNavigationEnabled != oldValue else { return }
            if !tabNavigationEnabled && !workspaceControl {
                ringHide?.cancel(); ringHide = nil; ringVisible = false
            }
            updateRing()
        }
    }
    var keyboardIdentifier = ""
    var workspaceControl = false
    var selected = false
    var focusColor = NSColor.systemBlue {
        didSet { updateRing() }
    }
    private var hasFocus = false
    private var ringVisible = false
    private var ringHide: DispatchWorkItem?

    deinit { ringHide?.cancel() }

    override var acceptsFirstResponder: Bool {
        enabled && !isHiddenOrHasHiddenAncestor &&
            (workspaceControl || tabNavigationEnabled || keyboardIdentifier.hasPrefix("demand-kind-"))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func becomeFirstResponder() -> Bool {
        guard acceptsFirstResponder else { return false }
        hasFocus = true
        revealFocusRing()
        return true
    }
    override func resignFirstResponder() -> Bool {
        ringHide?.cancel()
        ringHide = nil
        hasFocus = false
        ringVisible = false
        layer?.removeAnimation(forKey: "workspace-return-focus")
        updateRing()
        return true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRing()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, !workspaceControl, !(window is DemandWorkspaceWindow) {
            DemandWindowKeyboardNavigation.installForSheet(window)
        } else if window == nil {
            ringHide?.cancel()
            ringHide = nil
            hasFocus = false
            ringVisible = false
            updateRing()
        }
    }
    override func keyDown(with event: NSEvent) {
        if [UInt16(36), 76, 49].contains(event.keyCode) {
            if !workspaceControl || !event.isARepeat { activate() }
        } else { super.keyDown(with: event) }
    }

    func activate() {
        if enabled && !isHiddenOrHasHiddenAncestor {
            revealFocusRing()
            action?()
        }
    }

    /// Only the visual hint expires; Enter and the next Tab still use this control's focus.
    func revealFocusRing() {
        guard hasFocus, workspaceControl || tabNavigationEnabled else { return }
        ringHide?.cancel()
        ringVisible = true
        updateRing()
        if workspaceControl { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.ringVisible = false
            self.ringHide = nil
            self.updateRing(animated: true)
        }
        ringHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.focusRingIdleDelay, execute: work)
    }

    func emphasizeReturnFocus() {
        guard workspaceControl, hasFocus, let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let emphasis = CABasicAnimation(keyPath: "borderWidth")
        emphasis.fromValue = 3.5
        emphasis.toValue = layer.borderWidth
        emphasis.duration = 0.16
        emphasis.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(emphasis, forKey: "workspace-return-focus")
    }

    private func updateRing(animated: Bool = false) {
        guard workspaceControl || tabNavigationEnabled else {
            layer?.removeAnimation(forKey: "keyboard-focus-opacity")
            layer?.borderWidth = 0
            layer?.opacity = 0
            return
        }
        wantsLayer = true
        guard let layer else { return }
        let previousOpacity = layer.presentation()?.opacity ?? layer.opacity
        layer.removeAnimation(forKey: "keyboard-focus-opacity")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 6
        layer.borderWidth = hasFocus ? 2 : 0
        layer.opacity = hasFocus && ringVisible ? 1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.borderColor = focusColor.withAlphaComponent(0.8).cgColor
        }
        CATransaction.commit()
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = previousOpacity
            fade.toValue = layer.opacity
            fade.duration = 0.18
            layer.add(fade, forKey: "keyboard-focus-opacity")
        }
    }
}
