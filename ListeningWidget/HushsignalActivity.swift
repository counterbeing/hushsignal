import ActivityKit
import SwiftUI
import WidgetKit

private typealias LiveContext = ActivityViewContext<ListeningCard>
private let mint = Color(red: 0.69, green: 0.81, blue: 0.71)
private let amber = Color(red: 1, green: 0.78, blue: 0.45)
private let ink = Color(red: 0.06, green: 0.09, blue: 0.08)

private extension ActivityViewContext where Attributes == ListeningCard {
    var current: Bool { state.isCurrent(at: .now, stale: isStale) && Date.now < attributes.endsAt }
    var problem: Bool { !current || state.heard < state.total }
    var headline: String {
        if state.ended { return "Listening ended" }
        guard current else { return "Status unavailable" }
        if state.heard == 0 { return "Not listening · 0 of \(state.total)" }
        return "Listening · \(state.heard) of \(state.total)"
    }
}

@main struct HushsignalActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningCard.self) { context in
            ListeningPanel(context: context)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .activityBackgroundTint(ink)
                .activitySystemActionForegroundColor(mint)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    ListeningPanel(context: context).padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: "headphones").foregroundStyle(mint)
            } compactTrailing: {
                HStack(spacing: 2) {
                    if context.current { Text("\(context.state.heard)").monospacedDigit() }
                    if context.problem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(amber) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(context.headline)
            } minimal: {
                Image(systemName: context.problem ? "exclamationmark.triangle.fill" : "headphones")
                    .foregroundStyle(context.problem ? amber : mint)
                    .accessibilityLabel(context.headline)
            }
        }
    }
}

private struct ListeningPanel: View {
    let context: LiveContext

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: context.problem ? "exclamationmark.triangle.fill" : "headphones")
                    .foregroundStyle(context.problem ? amber : mint).accessibilityHidden(true)
                Text(context.headline).font(.headline)
                Spacer(minLength: 4)
                Text("Hushsignal").font(.caption.weight(.medium)).foregroundStyle(mint)
            }
            if context.current {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(context.state.rooms) { room in
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Room \(room.id)").font(.caption2)
                            Text(room.status.title).font(.caption.weight(.semibold))
                                .foregroundStyle(room.status.heard ? mint : amber)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                    if context.state.total > context.state.rooms.count {
                        Text("+\(context.state.total - context.state.rooms.count)").font(.caption2)
                    }
                }
            }
            HStack(spacing: 10) {
                Button(intent: OpenListeningIntent()) {
                    Label("Open", systemImage: "arrow.up.right").frame(maxWidth: .infinity, minHeight: 30)
                }
                if context.current {
                    let token = context.state.confirmation
                    Button(intent: StopListeningIntent(session: context.attributes.session, confirmation: token)) {
                        Text(token == nil ? "Stop All" : "Confirm Stop All")
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .tint(token == nil ? mint : amber)
                }
            }
            .buttonStyle(.bordered).tint(mint).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .lineLimit(1).minimumScaleFactor(0.75)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
