import SwiftUI
import AppKit

/// The same renderer powers live windows and appearance previews.
struct ThemeCanvasBackground: View {
    let palette: DBoardTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if palette.nativeBlur {
                NativeBlurView()
                palette.background.opacity(colorScheme == .dark ? 0.50 : 0.42)
            } else {
                palette.background
            }
            if palette.visualStyle == .ambient {
                MeshGradient(width: 3, height: 3,
                    points: [.init(0, 0), .init(0.5, 0), .init(1, 0),
                             .init(0, 0.5), .init(0.5, 0.5), .init(1, 0.5),
                             .init(0, 1), .init(0.5, 1), .init(1, 1)],
                    colors: palette.meshColors)
                    .opacity(palette.meshOpacity(for: colorScheme))
            } else if palette.visualStyle == .paper {
                PaperFibers(color: palette.separator)
            }
            if palette == .nova {
                // Broad facets add depth without a timer, particles, or effects over the text.
                AngularGradient(
                    stops: [.init(color: .clear, location: 0),
                            .init(color: palette.orbA.opacity(0.22), location: 0.18),
                            .init(color: .clear, location: 0.31),
                            .init(color: palette.orbB.opacity(0.20), location: 0.49),
                            .init(color: .clear, location: 0.64),
                            .init(color: palette.orbC.opacity(0.13), location: 0.82),
                            .init(color: .clear, location: 1)],
                    center: .topTrailing, startAngle: .degrees(0), endAngle: .degrees(360))
            } else if palette == .aurora {
                GeometryReader { geometry in
                    ZStack {
                        Circle()
                            .fill(RadialGradient(colors: [palette.orbA.opacity(0.33), .clear],
                                                 center: .center, startRadius: 0,
                                                 endRadius: geometry.size.width * 0.50))
                            .frame(width: geometry.size.width, height: geometry.size.width)
                            .scaleEffect(x: 1.8, y: 0.65)
                            .rotationEffect(.degrees(-28))
                            .position(x: geometry.size.width * 0.28, y: geometry.size.height * 0.15)
                        Circle()
                            .fill(RadialGradient(colors: [palette.orbB.opacity(0.23), .clear],
                                                 center: .center, startRadius: 0,
                                                 endRadius: geometry.size.width * 0.50))
                            .frame(width: geometry.size.width, height: geometry.size.width)
                            .scaleEffect(x: 1.7, y: 0.60)
                            .rotationEffect(.degrees(-28))
                            .position(x: geometry.size.width * 0.95, y: geometry.size.height * 0.85)
                    }
                }
                .clipped()
            }
        }
        .allowsHitTesting(false)
    }
}

/// Deterministic, static fibers; no images, timers or moving texture behind text.
private struct PaperFibers: View {
    let color: Color
    var body: some View {
        Canvas(rendersAsynchronously: true) { context, size in
            var fibers = Path()
            for row in 0..<Int(size.height / 18) {
                for column in 0..<Int(size.width / 22) {
                    let offset = CGFloat((row * 7 + column * 11) % 13)
                    let point = CGPoint(x: CGFloat(column) * 22 + offset, y: CGFloat(row) * 18 + offset * 0.4)
                    fibers.move(to: point)
                    fibers.addLine(to: CGPoint(x: point.x + 2 + offset * 0.2, y: point.y + 0.5))
                }
            }
            context.stroke(fibers, with: .color(color.opacity(0.16)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

struct DemandCanvasBackground: View {
    @EnvironmentObject private var theme: ThemeManager
    var body: some View { ThemeCanvasBackground(palette: theme.current) }
}

private struct DemandFloatingCanvasKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var demandFloatingCanvas: Bool {
        get { self[DemandFloatingCanvasKey.self] }
        set { self[DemandFloatingCanvasKey.self] = newValue }
    }
}

private struct DemandFloatingCanvas: ViewModifier {
    @EnvironmentObject private var theme: ThemeManager
    func body(content: Content) -> some View {
        content
            .environment(\.demandFloatingCanvas, true)
            .buttonStyle(DemandKeyboardPrimitiveButtonStyle(base: DefaultButtonStyle()))
            .disclosureGroupStyle(DemandKeyboardDisclosureStyle())
            .toggleStyle(DemandKeyboardToggleStyle())
            .background { DemandCanvasBackground() }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(theme.current.accentPrimary.opacity(0.4), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                DemandWindowDragArea()
                    .frame(height: 18).padding(.horizontal, 24).padding(.top, 3)
            }
            .dboardFont(size: 13)
            .dboardThemeAccent()
    }
}

extension View {
    func demandFloatingCanvas() -> some View {
        modifier(DemandFloatingCanvas())
    }

    /// Apply only to a noninteractive header, leaving controls and text selection untouched.
    func demandWindowDraggableHeader() -> some View {
        overlay { DemandWindowDragArea(isHeader: true).accessibilityHidden(true) }
    }
}

/// A transparent drag target over the existing top padding; it occupies no extra layout space.
struct DemandWindowDragArea: NSViewRepresentable {
    var isHeader = false
    func makeNSView(context: Context) -> DemandWindowDragView {
        let view = DemandWindowDragView(); view.isHeaderHandle = isHeader; return view
    }
    func updateNSView(_ nsView: DemandWindowDragView, context: Context) { nsView.isHeaderHandle = isHeader }
}

final class DemandWindowDragView: NSView {
    var isHeaderHandle = false
    var beginWindowDrag: (NSWindow, NSEvent) -> Void = { window, event in window.performDrag(with: event) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, let window, window.attachedSheet == nil else { return }
        // AppKit owns tracking, focus changes, event coalescing, and movement across displays.
        beginWindowDrag(window, event)
    }
}

struct WorkspaceCardPointerArea: NSViewRepresentable {
    var activate: (() -> Void)? = nil
    var pressChanged: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> WorkspaceCardPointerView {
        let view = WorkspaceCardPointerView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: WorkspaceCardPointerView, context: Context) {
        view.activate = activate
        view.pressChanged = pressChanged
    }
}

/// SwiftUI card buttons consume background dragging. Track click versus drag in native screen coordinates.
final class WorkspaceCardPointerView: NSView {
    var activate: (() -> Void)?
    var pressChanged: (Bool) -> Void = { _ in }
    private var start: (origin: NSPoint, pointer: NSPoint)?
    private var dragging = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, let window, window.attachedSheet == nil else { return }
        start = (window.frame.origin, window.convertPoint(toScreen: event.locationInWindow))
        dragging = false
        pressChanged(activate != nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let dx = point.x - start.pointer.x, dy = point.y - start.pointer.y
        guard dragging || dx * dx + dy * dy >= 16 else { return }
        dragging = true
        pressChanged(false)
        window.setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        let shouldOpen = !dragging && bounds.contains(convert(event.locationInWindow, from: nil))
        start = nil
        dragging = false
        pressChanged(false)
        if shouldOpen { activate?() }
    }
}
