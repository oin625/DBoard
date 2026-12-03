import AppKit

/// The content is the window; AppKit adds no title bar, frame or shadow around it.
final class DemandWorkspaceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        // Resolve explicit header handles before the SwiftUI host can consume the press.
        // Their handler delegates the complete drag to AppKit; other controls keep normal routing.
        if event.type == .leftMouseDown, attachedSheet == nil,
           let target = dragArea(at: event.locationInWindow) {
            target.mouseDown(with: event)
            return
        }
        super.sendEvent(event)
    }

    private func dragArea(at point: NSPoint) -> DemandWindowDragView? {
        func find(in view: NSView) -> DemandWindowDragView? {
            guard !view.isHiddenOrHasHiddenAncestor else { return nil }
            if view is NSClipView, !view.bounds.contains(view.convert(point, from: nil)) { return nil }
            if let area = view as? DemandWindowDragView,
               area.bounds.contains(area.convert(point, from: nil)) { return area }
            for child in view.subviews.reversed() {
                if let area = find(in: child) { return area }
            }
            return nil
        }
        return contentView.flatMap { find(in: $0) }
    }

    override func performClose(_ sender: Any?) {
        guard delegate?.windowShouldClose?(self) != false else { return }
        close()
    }

    func setContent(_ controller: NSViewController) {
        contentViewController = controller
        if let contentView { WorkspaceNativeHitSurface.install(in: contentView, cornerRadius: 20) }
    }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .resizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = true
        isMovableByWindowBackground = true
    }
}

/// Keep the window centered through hosting layout, then release placement on user interaction.
final class DemandWindowCentering {
    private weak var window: NSWindow?
    private var anchor: NSRect?
    private var resizeObserver: NSObjectProtocol?
    private var interactionMonitor: Any?

    init(window: NSWindow) {
        self.window = window
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.adjust() }
        }
        interactionMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            if let self, event.window === self.window { self.anchor = nil }
            return event
        }
    }

    func center(in visibleFrame: NSRect?, minimumSize: NSSize? = nil) {
        anchor = visibleFrame
        guard let window, visibleFrame != nil || minimumSize != nil else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        var frame = window.frame
        if let minimumSize {
            // The hosting controller can still report its empty placeholder before the first SwiftUI update.
            frame.size.width = max(frame.width, minimumSize.width)
            frame.size.height = max(frame.height, minimumSize.height)
        }
        if let visibleFrame { frame = DemandWindowPlacement.centeredFrame(frame, in: visibleFrame) }
        window.setFrame(frame, display: window.isVisible, animate: false)
        if visibleFrame != nil { DispatchQueue.main.async { [weak self] in self?.adjust() } }
    }

    private func adjust() {
        guard let window, let anchor else { return }
        let frame = DemandWindowPlacement.centeredFrame(window.frame, in: anchor)
        if abs(window.frame.midX - frame.midX) > 0.5 || abs(window.frame.midY - frame.midY) > 0.5 {
            window.setFrame(frame, display: true)
        }
    }

    deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
    }
}

enum WorkspaceNativeHitSurface {
    static let layerName = "dboard-native-hit-surface"

    /// A native base keeps visually empty material from passing clicks to a lower window.
    /// An inset base sits behind the hosting layer, preserving transparent launcher padding and shadows.
    static func install(in view: NSView, cornerRadius: CGFloat = 0, inset: CGFloat = 0) {
        MainActor.assumeIsolated { installOnMain(in: view, cornerRadius: cornerRadius, inset: inset) }
    }

    @MainActor
    private static func installOnMain(in view: NSView, cornerRadius: CGFloat, inset: CGFloat) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let color = NSColor.windowBackgroundColor.withAlphaComponent(0.12).cgColor
        if inset == 0 {
            layer.backgroundColor = color
            if cornerRadius > 0 {
                layer.cornerRadius = cornerRadius
                layer.masksToBounds = true
            }
            return
        }
        guard let container = view.superview else { return }
        container.wantsLayer = true
        guard let parent = container.layer else { return }
        let backing = parent.sublayers?.first { $0.name == layerName } ?? CALayer()
        if backing.superlayer == nil {
            backing.name = layerName
            parent.insertSublayer(backing, at: 0)
        }
        backing.frame = view.frame.insetBy(dx: inset, dy: inset)
        backing.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        backing.cornerRadius = cornerRadius
        backing.masksToBounds = true
        backing.backgroundColor = color
    }
}
