import SwiftUI
import WidgetKit

/// Small widgets use the widget-level destination. Interactive buttons take
/// precedence. Wider families have links on the count and graph areas only.
struct HomeFeedWidget: View {
    @Environment(\.redactionReasons) private var redaction
    let surface: FeedSurface?
    let date: Date
    let family: WidgetFamily

    var body: some View {
        HomeFeedContent(surface: surface, date: date, family: family)
            .widgetURL(family == .systemSmall && surface?.counts != nil && !redaction.contains(.privacy)
                       ? FeedWidgetCounts.trendsURL : nil)
            .containerBackground(for: .widget) { Color.milkBackground }
    }
}
