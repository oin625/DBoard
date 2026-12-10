import SwiftUI

/// Shared surfaces for the home and demand workspace; colors follow macOS appearance.
struct WorkspaceSurface: ViewModifier {
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.demandFloatingCanvas) private var floatingCanvas
    var radius: CGFloat = 14
    var highlighted = false

    func body(content: Content) -> some View {
        let palette = theme.current
        content
            .background {
                ThemeSurfaceBackground(palette: palette, radius: radius, highlighted: highlighted,
                    opacity: floatingCanvas ? palette.floatingCardOpacity(for: colorScheme) : nil)
            }
            .clipShape(RoundedRectangle(cornerRadius: palette.surfaceRadius(radius), style: .continuous))
            .shadow(color: palette.shadow.opacity(palette.visualStyle == .studio ? 0 : (colorScheme == .dark ? 0.12 : 0.035)),
                    radius: palette.visualStyle == .paper ? 2 : 5, x: 0, y: palette.visualStyle == .paper ? 1 : 2)
    }
}

/// Shared with the skin miniatures so previews show the actual shape and selection language.
struct ThemeSurfaceBackground: View {
    let palette: DBoardTheme
    var radius: CGFloat = 14
    var highlighted = false
    var opacity: Double? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: palette.surfaceRadius(radius), style: .continuous)
        ThemeCardFill(palette: palette, opacity: opacity)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(highlighted ? palette.accentPrimary.opacity(0.55) : palette.separator.opacity(palette.visualStyle == .ambient ? 0.25 : 0.5),
                                   lineWidth: palette.visualStyle == .studio || highlighted ? 1 : 0.5)
            }
            .overlay(alignment: .leading) {
                if highlighted && palette.visualStyle == .paper {
                    Rectangle().fill(palette.accentPrimary).frame(width: 3).padding(.vertical, 8)
                }
            }
            .allowsHitTesting(false)
    }
}

struct ThemeDemandRowBackground: View {
    let palette: DBoardTheme
    let selected: Bool
    var body: some View {
        ZStack(alignment: .leading) {
            if palette.visualStyle == .ambient {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(palette.accentPrimary.opacity(0.14))
                    RoundedRectangle(cornerRadius: 7).strokeBorder(palette.accentPrimary.opacity(0.56), lineWidth: 1)
                }
            } else {
                Rectangle().fill(selected ? palette.accentPrimary.opacity(palette.visualStyle == .paper ? 0.07 : 0.12) : Color.clear)
                VStack { Spacer(minLength: 0); Rectangle().fill(palette.separator.opacity(0.45)).frame(height: 0.5) }
                if selected {
                    Rectangle().fill(palette.accentPrimary).frame(width: palette.visualStyle == .paper ? 3 : 2)
                        .padding(.vertical, palette.visualStyle == .paper ? 7 : 0)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct WorkspaceHeadingStyle: ViewModifier {
    @EnvironmentObject private var theme: ThemeManager
    @ObservedObject private var fonts = FontManager.shared
    @Environment(\.dboardFontOverride) private var override
    let size: CGFloat
    let weight: Font.Weight
    func body(content: Content) -> some View {
        content.font(theme.current.headingFont(size: size, weight: weight, fallback: override ?? fonts.current))
    }
}

extension View {
    func workspaceSurface(radius: CGFloat = 14, highlighted: Bool = false) -> some View {
        modifier(WorkspaceSurface(radius: radius, highlighted: highlighted))
    }

    func dboardHeading(size: CGFloat, weight: Font.Weight = .semibold) -> some View {
        modifier(WorkspaceHeadingStyle(size: size, weight: weight))
    }
}

/// Expand the label itself: outer padding does not enlarge a plain button's native hit area.
/// This stays inside layout bounds, so neighboring controls keep separate pointer targets.
extension View {
    func dboardClickTarget(minimum: CGFloat = 36) -> some View {
        frame(minWidth: minimum, minHeight: minimum).contentShape(Rectangle())
    }
}

struct DBoardPlainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .dboardClickTarget()
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// Native borderless menus can discard label padding; button menus retain the entire target.
struct DBoardMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration).menuStyle(.button).buttonStyle(DBoardPlainButtonStyle())
    }
}

struct WorkspaceActionStyle: ButtonStyle {
    var prominent = false
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .dboardFont(size: 12, weight: .medium)
            .padding(.horizontal, 12).dboardClickTarget()
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background {
                RoundedRectangle(cornerRadius: theme.current.buttonRadius, style: .continuous)
                    .fill(prominent ? theme.current.controlAccent : (theme.current.visualStyle == .studio ? theme.current.cardFill : theme.current.accentPrimary.opacity(configuration.isPressed ? 0.12 : 0.065)))
                    .overlay {
                        if theme.current.visualStyle != .ambient {
                            RoundedRectangle(cornerRadius: theme.current.buttonRadius)
                                .strokeBorder(prominent ? Color.clear : theme.current.separator.opacity(0.65), lineWidth: 0.75)
                        }
                    }
            }
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: theme.current.buttonRadius))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Keep short actions on one row when possible, wrap them without truncating labels.
struct WorkspaceFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, width: bounds.width)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + arrangement.points[index].x,
                                   y: bounds.minY + arrangement.points[index].y),
                       proposal: ProposedViewSize(view.sizeThatFits(.unspecified)))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), points)
    }
}
