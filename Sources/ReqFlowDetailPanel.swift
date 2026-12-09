import SwiftUI

struct ReqFlowDetailPanel<Detail: View>: View {
    @EnvironmentObject private var theme: ThemeManager
    let item: BizPRDItem
    let openWeb: () -> Void
    let close: () -> Void
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: close)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name).dboardFont(size: 18, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.no + " · " + item.status)
                            .dboardFont(size: 12).foregroundStyle(theme.current.textSecondary)
                    }
                    Spacer()
                    Button(action: openWeb) {
                        Label("网页详情", systemImage: "arrow.up.right.square")
                    }.buttonStyle(.bordered)
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭需求详情")
                        .help("关闭需求详情（Esc）")
                }
                .padding(20)
                Divider()
                ScrollView {
                    detail()
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(maxWidth: 740, maxHeight: 640)
            .background {
                RoundedRectangle(cornerRadius: 16)
                    .fill(theme.current.background)
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                    .onTapGesture {}
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.13), radius: 18, y: 6)
            .padding(32)
            .accessibilityIdentifier("reqflow-detail-panel")
        }
        .onExitCommand(perform: close)
    }
}
