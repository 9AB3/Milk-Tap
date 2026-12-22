import AppIntents
import SwiftUI
import WidgetKit

struct SampleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedTracker.sampleWidgetKind, provider: SampleProvider()) { entry in
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    Text("SAMPLE")
                        .font(.caption2.bold())
                        .layoutPriority(1)
                    if let surface = entry.surface {
                        details(surface)
                            .font(.caption.weight(.semibold))
                            .privacySensitive()
                    }
                }
                .padding(.horizontal, 3)
                if let surface = entry.surface {
                    HStack(spacing: 4) {
                        SampleButton(command: surface.current == nil ? .left : .change, step: surface.step)
                        SampleButton(command: surface.current == nil ? .right : .stop, step: surface.step)
                    }
                } else {
                    Text("Open Milk Tap")
                        .font(.subheadline.weight(.medium))
                        .accessibilityHint("Enable the sample widget in Share feeding history.")
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(1)
            .containerBackground(for: .widget) { AccessoryWidgetBackground() }
        }
        .configurationDisplayName("Milk Tap — Sample")
        .description("Test partner handover with fictional feeds. Enable the sample widget in Milk Tap first.")
        .supportedFamilies([.accessoryRectangular])
        .contentMarginsDisabled()
    }

    @ViewBuilder
    private func details(_ surface: SampleSurface) -> some View {
        if let current = surface.current {
            Text(current.side == .left ? "Left" : "Right")
                .layoutPriority(1)
            LiveClock(start: current.start)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("Sample feeding time")
                .accessibilityValue(Text(current.start, style: .timer))
        } else if let last = surface.lastSide, let elapsed = surface.elapsed {
            let interval = Duration.seconds(Int(elapsed)).formatted(.units(
                allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2
            ))
            Text("\(last == .left ? "Left" : "Right") · \(interval) ago")
                .accessibilityLabel("Last sample side \(last.rawValue). Sample started \(interval) ago.")
        }
    }
}

private struct SampleEntry: TimelineEntry {
    let date = Date()
    let surface: SampleSurface?
}

private struct SampleProvider: TimelineProvider {
    func placeholder(in context: Context) -> SampleEntry { SampleEntry(surface: nil) }

    private func snapshot() -> SampleEntry {
        guard SharedTracker.samplesAvailable, let store = try? SharedTracker.openSamples(),
              store.samples, let state = try? store.read() else { return SampleEntry(surface: nil) }
        return SampleEntry(surface: SampleSurface(state))
    }

    func getSnapshot(in context: Context, completion: @escaping (SampleEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : snapshot())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SampleEntry>) -> Void) {
        let entry = snapshot()
        completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(1800))))
    }
}

struct SampleButton: View {
    let command: FeedCommand
    let step: String
    var activity = false

    var body: some View {
        Button(intent: SampleFeedIntent(command, step: step, fromActivity: activity)) {
            Text(command.buttonTitle)
                .font(activity ? .headline : .subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: activity ? 44 : nil,
                       maxHeight: activity ? 44 : .infinity)
                .background(.primary.opacity(0.21), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sample. \(command.spokenLabel)")
    }
}
