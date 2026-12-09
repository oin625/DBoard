import AppKit
import SwiftUI

struct ReqFlowDetailPanelContent<Detail: View>: View {
    @ObservedObject var vm: BizMapViewModel
    @EnvironmentObject private var theme: ThemeManager
    let initial: BizPRDItem
    let close: () -> Void
    @ViewBuilder let detail: (BizPRDItem) -> Detail

    var body: some View {
        let item = vm.prdItems.first { $0.id == initial.id } ?? initial
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).dboardFont(size: 18, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.no + " · " + item.status)
                        .dboardFont(size: 12).foregroundStyle(theme.current.textSecondary)
                }
                Spacer()
                Button { vm.openWebDetail(item.url) } label: {
                    Label("网页详情", systemImage: "arrow.up.right.square")
                }.buttonStyle(.bordered)
            }
            .padding(20)
            .background { dismissArea }
            Divider()
            GeometryReader { geometry in
                ScrollView {
                    detail(item)
                        .padding(20)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                        .background { dismissArea }
                }
            }
        }
        .background(theme.current.background)
        .accessibilityIdentifier("reqflow-detail-panel")
    }

    private var dismissArea: some View {
        Color.clear.contentShape(Rectangle()).onTapGesture(count: 2, perform: close)
    }
}

final class ReqFlowDetailPanel: NSObject, NSWindowDelegate {
    private(set) var window: NSPanel?
    private var keyMonitor: Any?
    private var onClose: (() -> Void)?
    private var focusReturn: WorkspaceResponderReturn?

    func show<Content: View>(title: String, from source: NSWindow, visibleFrame: NSRect,
                            onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        if let window, window.title == title {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: content())
        host.sizingOptions = []
        if let window {
            let frame = window.frame
            window.title = title
            window.contentViewController = host
            window.setFrame(frame, display: false)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.title = title
        panel.contentViewController = host
        panel.contentMinSize = NSSize(width: 480, height: 360)
        let initial = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 740, height: 640))
        panel.setFrame(DemandWindowPlacement.centeredFrame(initial, in: visibleFrame), display: false)
        panel.delegate = self
        focusReturn = WorkspaceResponderReturn(window: source)
        self.onClose = onClose
        window = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, event.window === panel, event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            self.close()
            return nil
        }
        source.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        let restore = focusReturn
        let closed = onClose
        self.window = nil
        focusReturn = nil
        onClose = nil
        closed?()
        if wasKey { DispatchQueue.main.async { restore?.restoreWindow() } }
    }
}
