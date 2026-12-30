import AppKit
import SwiftUI

/// A preview stays in the window that owns the thumbnail, including a separate popover window.
struct DBoardImagePreviewButton<Label: View>: View {
    let title: String
    let image: () -> NSImage?
    @ViewBuilder var label: () -> Label
    @State private var anchor = PreviewAnchor()

    var body: some View {
        Button { DBoardImagePreview.show(image(), title: title, in: anchor.view?.window) } label: { label() }
            .demandButtonStyle(.plain)
            .background(PreviewAnchorView(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true))
            .accessibilityLabel("查看图片：" + title)
    }
}

private final class PreviewAnchor {
    weak var view: NSView?
}

private struct PreviewAnchorView: NSViewRepresentable {
    let anchor: PreviewAnchor
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) { anchor.view = nsView }
}

@MainActor
final class DBoardImagePreview: NSView {
    private weak var previousResponder: NSResponder?
    private var keyMonitor: Any?

    static func isPresented(in window: NSWindow?) -> Bool {
        window?.contentView?.subviews.contains { $0 is DBoardImagePreview } == true
    }

    static func show(_ reference: DemandImageReference, in window: NSWindow?) {
        show(NSImage(contentsOfFile: reference.path), title: reference.label, in: window)
    }

    static func show(_ image: NSImage?, title: String, in window: NSWindow?) {
        guard let window, let content = window.contentView else { return }
        content.subviews.compactMap { $0 as? DBoardImagePreview }.forEach { $0.close() }
        let preview = DBoardImagePreview(frame: content.bounds)
        preview.autoresizingMask = [.width, .height]
        preview.setAccessibilityElement(false)
        preview.previousResponder = window.firstResponder
        let host = NSHostingView(rootView: ImagePreviewCanvas(image: image, title: title, close: { [weak preview] in
            preview?.close()
        }))
        host.frame = preview.bounds
        host.autoresizingMask = [.width, .height]
        preview.addSubview(host)
        content.addSubview(preview, positioned: .above, relativeTo: nil)
        window.makeFirstResponder(preview)
        preview.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak preview] event in
            guard let preview, let window = preview.window, event.window === window else { return event }
            if event.keyCode == 53 { preview.close() }
            return nil
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func close() {
        let owner = window
        removeFromSuperview()
        owner?.makeFirstResponder(previousResponder)
    }
}

struct ImagePreviewGeometry {
    let image: CGSize
    let viewport: CGSize

    var fitted: CGSize {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = max(0, min(viewport.width / image.width, viewport.height / image.height))
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    func bounded(_ offset: CGSize, at zoom: CGFloat) -> CGSize {
        let x = max(0, (fitted.width * zoom - viewport.width) / 2)
        let y = max(0, (fitted.height * zoom - viewport.height) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }
}

private struct ImagePreviewCanvas: View {
    let image: NSImage?
    let title: String
    let close: () -> Void
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pan: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    private func limited(_ value: CGFloat) -> CGFloat { min(8, max(1, value)) }
    private var displayZoom: CGFloat { limited(zoom * magnification) }

    var body: some View {
        ZStack {
            Color.black.opacity(0.64).contentShape(Rectangle()).onTapGesture(perform: close)
                .accessibilityHidden(true)
            GeometryReader { proxy in
                if let image, image.size.width > 0, image.size.height > 0 {
                    imageViewport(image, size: proxy.size)
                } else {
                    Label("图片无法读取", systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(18)
        }
        .overlay(alignment: .topTrailing) {
            controls.padding(10)
        }
        .accessibilityIdentifier("dboard-image-preview")
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if image != nil {
                control("缩小", icon: "minus.magnifyingglass") { zoom = limited(zoom / 1.25) }.disabled(zoom <= 1)
                Button { zoom = 1; offset = .zero } label: {
                    Text("\(Int((displayZoom * 100).rounded()))%").monospacedDigit()
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(.black.opacity(0.75), in: Capsule())
                }.help("适应窗口").accessibilityLabel("适应窗口")
                control("放大", icon: "plus.magnifyingglass") { zoom = limited(zoom * 1.25) }.disabled(zoom >= 8)
            }
            control("关闭预览", icon: "xmark", action: close)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(.borderless)
    }

    private func control(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28)
                .background(.black.opacity(0.75), in: Circle())
        }
        .help(title).accessibilityLabel(title)
    }

    private func imageViewport(_ image: NSImage, size: CGSize) -> some View {
        let geometry = ImagePreviewGeometry(image: image.size, viewport: size)
        let translated = geometry.bounded(CGSize(width: offset.width + pan.width, height: offset.height + pan.height), at: displayZoom)
        return ZStack {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
                .accessibilityHidden(true)
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: geometry.fitted.width * displayZoom, height: geometry.fitted.height * displayZoom)
                .contentShape(Rectangle())
                .offset(x: translated.width, y: translated.height)
                .accessibilityLabel(title.isEmpty ? "图片" : title)
        }
        .frame(width: size.width, height: size.height)
        .clipped().contentShape(Rectangle())
        .gesture(DragGesture().updating($pan) { value, state, _ in state = value.translation }
            .onEnded { value in
                offset = geometry.bounded(CGSize(width: offset.width + value.translation.width,
                                                 height: offset.height + value.translation.height), at: zoom)
            })
        .simultaneousGesture(MagnifyGesture().updating($magnification) { value, state, _ in state = value.magnification }
            .onEnded { value in zoom = limited(zoom * value.magnification) })
        .onChange(of: zoom) { _, value in offset = geometry.bounded(offset, at: value) }
        .onChange(of: size) { _, _ in offset = geometry.bounded(offset, at: zoom) }
    }
}
