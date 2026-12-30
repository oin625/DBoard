import SwiftUI

struct BizMapHomeView: View {
    @EnvironmentObject private var theme: ThemeManager
    @Binding var query: String
    @State private var selection = BizMapDomain.threeChannel
    @State private var expandedDomain: String? = "三方对接"

    @ObservedObject private var maintenance = BizMapMaintenance.shared
    private var domains: [BizMapDomain] { maintenance.ledger.domains }

    private struct StepSelection: Hashable {
        let routeID: String
        let index: Int
    }

    @State private var activeStep: StepSelection?

    private var tint: Color { theme.current.accentPrimary }
    private var routes: [BizMapRoute] { maintenance.ledger.routes(selection) }
    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selectedScene: BizMapScene? { domains.lazy.flatMap(\.scenes).first { $0.id == selection } }

    private func matchingScenes(in domain: BizMapDomain) -> [BizMapScene] {
        if keyword.isEmpty || domain.name.localizedCaseInsensitiveContains(keyword) { return domain.scenes }
        return domain.scenes.filter { scene in
            scene.matches(keyword) || maintenance.ledger.routes(scene.id).contains { $0.matches(keyword) }
        }
    }

    private var selectionIsVisible: Bool {
        visibleDomains.contains { domain in matchingScenes(in: domain).contains { $0.id == selection } }
    }

    private var visibleDomains: [BizMapDomain] { domains.filter { !matchingScenes(in: $0).isEmpty } }
    private var visibleExpansion: String? {
        if keyword.isEmpty || visibleDomains.contains(where: { $0.id == expandedDomain }) { return expandedDomain }
        return visibleDomains.first?.id
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if !keyword.isEmpty {
                            searchResults(scroll: scroll, width: min(1050, geometry.size.width - (geometry.size.width >= 700 ? 64 : 36)))
                                .id("search-results")
                        }
                        sceneMap
                        if selectionIsVisible {
                            preview.id("scene-preview")
                        }
                        BizMapWeeklyPanel(store: maintenance)
                    }
                    .frame(maxWidth: 1050)
                    .padding(.horizontal, geometry.size.width >= 700 ? 32 : 18)
                    .padding(.vertical, 26)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: keyword) {
                    if !keyword.isEmpty { scroll.scrollTo("search-results", anchor: .top) }
                }
                .onChange(of: selection) {
                    withAnimation(DBoardUI.spring) { scroll.scrollTo("scene-preview", anchor: .top) }
                }
            }
        }
        .background(theme.current.background)
    }

    private func searchResults(scroll: ScrollViewProxy, width: CGFloat) -> some View {
        let matches = visibleDomains.flatMap { domain in
            matchingScenes(in: domain).flatMap { scene -> [(scene: String, title: String, evidence: String?)] in
                let routes = maintenance.ledger.routes(scene.id).filter { $0.matches(keyword) }
                if routes.isEmpty {
                    return [(scene.id, scene.name, scene.items.first { $0.localizedCaseInsensitiveContains(keyword) })]
                }
                return routes.map { route in
                    let evidence = route.steps.lazy.flatMap { [$0.name, $0.service, $0.entry] }
                        .first { $0.localizedCaseInsensitiveContains(keyword) }
                    return (scene.id, route.name, evidence)
                }
            }
        }
        let columns = max(1, Int((width + 8) / 218))
        let rows = (matches.count + columns - 1) / columns
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 6) {
                ForEach(matches.indices, id: \.self) { index in
                    let match = matches[index]
                    Button {
                        if selection == match.scene {
                            withAnimation(DBoardUI.spring) { scroll.scrollTo("scene-preview", anchor: .top) }
                        } else {
                            activeStep = nil
                            selection = match.scene
                        }
                        expandedDomain = domains.first { domain in
                            domain.scenes.contains { $0.id == match.scene }
                        }?.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.turn.down.right")
                                .foregroundStyle(tint)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    matchingText(match.title).dboardFont(size: 12, weight: .semibold)
                                    if match.title != match.scene {
                                        matchingText(match.scene).dboardFont(size: 10)
                                            .foregroundStyle(theme.current.textSecondary)
                                    }
                                }
                                if !match.title.localizedCaseInsensitiveContains(keyword), let evidence = match.evidence {
                                    matchingText(evidence).dboardFont(size: 10)
                                        .foregroundStyle(theme.current.textSecondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 42)
                        .background(panel, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: CGFloat(max(0, min(rows, 3) * 48 - 6)))
        .accessibilityLabel("搜索命中的链路和场景")
    }

    private func matchingText(_ value: String) -> Text {
        guard !keyword.isEmpty else { return Text(value) }
        var text = AttributedString()
        var remainder = value[...]
        while let range = remainder.range(of: keyword, options: [.caseInsensitive], locale: .current) {
            text += AttributedString(remainder[..<range.lowerBound])
            var hit = AttributedString(remainder[range])
            hit.backgroundColor = Color(red: 1, green: 0.81, blue: 0.32)
            hit.foregroundColor = .black
            text += hit
            remainder = remainder[range.upperBound...]
        }
        text += AttributedString(remainder)
        return Text(text)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 20) {
            if routes.isEmpty {
                matchingText(selection)
                    .dboardFont(size: 21, weight: .semibold)
                    .foregroundStyle(theme.current.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } else {
                routeGraph
                if let boundary = routes.first?.boundary {
                    Text(boundary)
                        .dboardFont(size: 11)
                        .foregroundStyle(theme.current.textSecondary)
                }
            }
            if let selectedScene {
                matchingText(selectedScene.items.joined(separator: "  ·  "))
                    .dboardFont(size: 13)
                    .foregroundStyle(theme.current.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(0.23)))
        .accessibilityIdentifier("bizMapHomePreview")
    }

    private var routeGraph: some View {
        let rowHeight: CGFloat = 120
        let columnCount = routes.map { $0.steps.count }.max() ?? 1
        let height = CGFloat(routes.count) * rowHeight
        let firstStepX: CGFloat = 270
        let minimumWidth = firstStepX + CGFloat(columnCount - 1) * 87 + 50

        return ScrollView(.horizontal) {
            GeometryReader { geometry in
                let root = CGPoint(x: 44, y: height / 2 - 23)
                let spacing = (geometry.size.width - 50 - firstStepX) / CGFloat(max(columnCount - 1, 1))
                ZStack(alignment: .topLeading) {
                    ForEach(Array(routes.enumerated()), id: \.element.id) { row, route in
                        let y = CGFloat(row) * rowHeight + 31
                        let branch = CGPoint(x: 172, y: y)
                        let highlighted = !keyword.isEmpty && route.matches(keyword)
                        wire(from: CGPoint(x: root.x + 44, y: root.y), to: CGPoint(x: branch.x - 53, y: y), color: tint, active: true)
                        Path { path in
                            path.move(to: CGPoint(x: branch.x + 51, y: y))
                            path.addLine(to: CGPoint(x: firstStepX - 22, y: y))
                        }
                        .stroke(tint.opacity(0.40), lineWidth: 1.25)
                        .allowsHitTesting(false)
                        matchingText(route.name)
                            .dboardFont(size: 11, weight: .semibold)
                            .foregroundStyle(tint)
                            .multilineTextAlignment(.center)
                            .frame(width: 102, height: 34)
                            .background(highlighted ? Color.yellow.opacity(0.40) : tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(highlighted ? Color.orange : .clear))
                            .position(branch)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(route.steps.indices, id: \.self) { index in
                            let x = firstStepX + CGFloat(index) * spacing
                            let step = route.steps[index]
                            if index > 0 {
                                routeArrow(step)
                                    .frame(width: spacing - 46)
                                    .position(x: x - spacing / 2, y: y)
                            }
                            stepNode(step, target: StepSelection(routeID: route.id, index: index))
                                .frame(width: min(100, spacing), height: 102, alignment: .top)
                                .position(x: x, y: y + 33)
                        }
                    }
                    VStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                        matchingText(selection)
                            .dboardFont(size: 12, weight: .bold)
                            .foregroundStyle(theme.current.textPrimary)
                            .multilineTextAlignment(.center)
                    }
                        .frame(width: 88, height: 64)
                        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                        .background(.background, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.45)))
                        .position(root)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .containerRelativeFrame(.horizontal) { length, _ in max(length, minimumWidth) }
            .frame(height: height)
        }
        .defaultScrollAnchor(.leading)
        .accessibilityLabel("\(selection)链路图")
    }

    private func stepNode(_ step: BizMapStep, target: StepSelection) -> some View {
        let color: Color = step.result == nil ? tint : .green
        let presented = Binding(
            get: { activeStep == target },
            set: { visible in
                if visible { activeStep = target }
                else if activeStep == target { activeStep = nil }
            }
        )
        return Button {
            if let destination = step.destinationScene {
                activeStep = nil
                query = ""
                expandedDomain = domains.first { domain in
                    domain.scenes.contains { $0.id == destination }
                }?.id
                selection = destination
            } else {
                presented.wrappedValue.toggle()
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: step.icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                matchingText(step.name).dboardFont(size: 11, weight: .semibold)
                    .foregroundStyle(theme.current.textPrimary)
                matchingText(step.service).dboardFont(size: 10)
                    .foregroundStyle(theme.current.textSecondary)
                if let result = step.result {
                    Text(result).dboardFont(size: 9, weight: .medium)
                        .foregroundStyle(theme.current.textPrimary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.15), in: Capsule())
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                matchingText(step.name).dboardFont(size: 15, weight: .semibold)
                matchingText(step.entry).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(tint)
                    .textSelection(.enabled)
                matchingText(step.detail).dboardFont(size: 13)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 300, alignment: .leading)
            .padding(16)
        }
    }

    private func routeArrow(_ step: BizMapStep) -> some View {
        let caption = step.inputLabel ?? (step.asyncInput ? "异步" : nil)
        return HStack(spacing: 0) {
            GeometryReader { geometry in
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0.5))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0.5))
                }
                .stroke(style: StrokeStyle(lineWidth: 1, dash: step.asyncInput ? [4, 3] : []))
            }
            .frame(height: 1)
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(step.asyncInput ? tint : theme.current.textMuted.opacity(0.75))
        .overlay(alignment: .top) {
            if let caption {
                Text(caption).dboardFont(size: 9, weight: .medium)
                    .fixedSize()
                    .offset(y: -14)
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel(caption ?? "下一步")
    }

    private var sceneMap: some View {
        ScrollView(.horizontal) {
            GeometryReader { geometry in
                let size = geometry.size
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                ZStack(alignment: .topLeading) {
                    ForEach(domains.indices, id: \.self) { index in
                        let domain = domains[index]
                        let left = index.isMultiple(of: 2)
                        let branch = CGPoint(x: size.width * (left ? 0.33 : 0.67), y: 53 + CGFloat(index / 2) * 90)
                        let scenes = matchingScenes(in: domain)
                        let expanded = visibleExpansion == domain.id
                        if !scenes.isEmpty {
                            wire(from: center, to: branch, color: domain.color, active: expanded)
                            if expanded {
                                ForEach(scenes.indices, id: \.self) { order in
                                    let scene = scenes[order]
                                    let stackCenter = min(max(branch.y, 86), size.height - 86)
                                    let offset = CGFloat(order) - CGFloat(scenes.count - 1) / 2
                                    let leaf = CGPoint(x: size.width * (left ? 0.115 : 0.885), y: stackCenter + offset * 43)
                                    wire(from: branch, to: leaf, color: domain.color, active: scene.id == selection)
                                    sceneButton(scene.id, color: domain.color).position(leaf)
                                }
                            }
                            domainButton(domain, expanded: expanded, matchCount: scenes.count).position(branch)
                        }
                    }
                    VStack(spacing: 6) {
                        Image(systemName: "car.side.fill").font(.system(size: 25, weight: .medium))
                        Text("车主业务").dboardFont(size: 14, weight: .bold)
                    }
                    .foregroundStyle(theme.current.textPrimary)
                    .frame(width: 98, height: 98)
                    .background(panel, in: Circle())
                    .background(.background, in: Circle())
                    .overlay(Circle().strokeBorder(tint.opacity(0.55), lineWidth: 2))
                    .position(center)
                    .accessibilityElement(children: .combine)
                    if visibleDomains.isEmpty {
                        Text("没有匹配的业务场景")
                            .dboardFont(size: 13)
                            .foregroundStyle(theme.current.textSecondary)
                            .position(x: center.x, y: center.y + 78)
                    }
                }
            }
            .containerRelativeFrame(.horizontal) { length, _ in max(length, 700) }
            .frame(height: 374)
        }
        .defaultScrollAnchor(.center)
        .background(panel.opacity(0.58), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint.opacity(0.19)).allowsHitTesting(false))
        .accessibilityLabel("车主业务场景关系图")
    }

    private func domainButton(_ domain: BizMapDomain, expanded: Bool, matchCount: Int) -> some View {
        Button {
            expandedDomain = expanded && keyword.isEmpty ? nil : domain.id
        } label: {
            VStack(spacing: 5) {
                Image(systemName: domain.icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(domain.color)
                HStack(spacing: 5) {
                    matchingText(domain.name).dboardFont(size: 13, weight: .semibold)
                    Image(systemName: expanded ? "minus" : "plus")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(domain.color)
                    if !keyword.isEmpty {
                        Text(matchCount.formatted()).dboardFont(size: 10)
                    }
                }
                .foregroundStyle(theme.current.textPrimary)
            }
            .frame(width: 122, height: 58)
            .background(panel, in: RoundedRectangle(cornerRadius: 14))
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(domain.color.opacity(expanded ? 0.8 : 0.35), lineWidth: expanded ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(domain.name)
        .accessibilityValue(expanded ? "已展开" : "已收起")
    }

    private func wire(from start: CGPoint, to end: CGPoint, color: Color, active: Bool) -> some View {
        Path { path in
            let middle = (start.x + end.x) / 2
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
        }
        .stroke(color.opacity(active ? 0.9 : 0.40), lineWidth: active ? 2.5 : 1.25)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sceneButton(_ scene: String, color: Color) -> some View {
        let selected = selection == scene
        return Button {
            if selection != scene {
                activeStep = nil
                selection = scene
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "smallcircle.filled.circle" : "circle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(color)
                matchingText(scene).lineLimit(1)
            }
            .dboardFont(size: 12, weight: selected ? .semibold : .regular)
            .foregroundStyle(theme.current.textPrimary)
            .frame(width: 126, height: 34)
            .background(panel, in: Capsule())
            .background(.background, in: Capsule())
            .background(color.opacity(selected ? 0.22 : 0), in: Capsule())
            .overlay(Capsule().fill(color.opacity(selected ? 0.12 : 0)))
            .overlay(Capsule().strokeBorder(color.opacity(selected ? 0.85 : 0.38), lineWidth: selected ? 2 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var panel: Color {
        theme.current.cardFill.opacity(theme.current.cardFillOpacity)
    }
}
