import AppKit
import SwiftUI

extension View {
    func pageSearchKeys(enabled: Bool = true, routedByWindow: Bool = false, isOpen: Bool,
                        open: @escaping () -> Void, close: @escaping () -> Void) -> some View {
        background(PageSearchKeyBridge(enabled: enabled, routedByWindow: routedByWindow,
                                       isOpen: isOpen, open: open, close: close))
    }

    func pageSearchFocus(_ focus: FocusState<Bool>.Binding, request: UUID?) -> some View {
        focused(focus)
            .task(id: request) {
                await Task.yield()
                if request != nil, !Task.isCancelled { focus.wrappedValue = true }
            }
    }
}

struct PageSearchCloseButton: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) { Image(systemName: "xmark").dboardFont(size: 11) }
            .buttonStyle(DBoardPlainButtonStyle())
            .accessibilityLabel("关闭搜索")
    }
}

private struct PageSearchKeyBridge: NSViewRepresentable {
    let enabled: Bool
    let routedByWindow: Bool
    let isOpen: Bool
    let open: () -> Void
    let close: () -> Void

    func makeNSView(context: Context) -> PageSearchKeyView { PageSearchKeyView() }

    func updateNSView(_ view: PageSearchKeyView, context: Context) {
        view.enabled = enabled
        view.open = open
        view.close = isOpen ? close : nil
        view.monitorsKeys = !routedByWindow
    }

    static func dismantleNSView(_ view: PageSearchKeyView, coordinator: ()) { view.monitorsKeys = false }
}

/// Windows that already intercept Escape route search first, before dismissing the window.
final class PageSearchKeyView: NSView {
    var enabled = false
    var open: (() -> Void)?
    var close: (() -> Void)?
    var monitorsKeys = false { didSet { if monitorsKeys != oldValue { updateMonitor() } } }
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMonitor()
    }

    private func updateMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if monitorsKeys, window != nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.window === event.window, self.window?.isVisible == true,
                      let key = Self.searchKey(for: event), self.handle(key, repeatEvent: event.isARepeat) else { return event }
                return nil
            }
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    @discardableResult
    static func route(_ event: NSEvent) -> Bool {
        guard let key = searchKey(for: event), let content = event.window?.contentView else { return false }
        func visit(_ view: NSView) -> Bool {
            if let search = view as? PageSearchKeyView, !search.monitorsKeys,
               search.handle(key, repeatEvent: event.isARepeat) { return true }
            return view.subviews.contains(where: visit)
        }
        return visit(content)
    }

    enum SearchKey { case open, close }

    static func searchKey(for event: NSEvent) -> SearchKey? {
        guard event.type == .keyDown, let window = event.window, window.attachedSheet == nil,
              !DBoardImagePreview.isPresented(in: window),
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return nil }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" { return .open }
        if modifiers.isEmpty, event.keyCode == 53 { return .close }
        return nil
    }

    private func handle(_ key: SearchKey, repeatEvent: Bool) -> Bool {
        guard enabled, !isHiddenOrHasHiddenAncestor else { return false }
        switch key {
        case .open:
            guard let open else { return false }
            if !repeatEvent { open() }
        case .close:
            guard let close else { return false }
            if !repeatEvent { close() }
        }
        return true
    }
}
