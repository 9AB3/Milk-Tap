import SwiftUI

struct WidgetGuide: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LazyVGrid(columns: [
                    GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 230 : 105), spacing: 10, alignment: .top)
                ], spacing: 16) {
                    ForEach(SetupStep.allCases, id: \.self) { step in
                        VStack(spacing: 8) {
                            SetupPhone(step: step).accessibilityHidden(true)
                            Text("\(step.rawValue). \(step.instruction)")
                                .font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                Label("Unlock when iOS asks. You can leave Milk Tap closed.", systemImage: "lock")
                    .font(.callout)
                guideHeading("Compact")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                    panel("Last · Right   2h ago", buttons: ["Left", "Right"])
                    panel("Left   08:32", buttons: ["Switch", "Stop"])
                }
                Text("Time between feeds counts from the previous start. Switch keeps the same timer running.")
                guideHeading("Paired")
                HStack(spacing: 10) {
                    panel("Last · Right", buttons: ["Left"])
                    panel("2h ago", buttons: ["Right"])
                }
                Text("Add Left Panel and Right Panel side by side. During a feed they become Switch and Stop.")
                guideHeading("Home Screen")
                Text("Touch and hold the Home Screen, choose Edit or + and add Milk Tap. Small shows feeds in the last 24 hours. Medium adds the current feeding day. Large also charts seven days. Tap the counts to open Feeding Trends. Turning off Show last feed hides the counts and chart.")
                guideHeading("Live Activity")
                VStack(spacing: 10) {
                    Label { Text("Milk Tap · Right") } icon: { MilkDrop(size: 24) }.font(.headline)
                    Text("08:32").font(.largeTitle.weight(.semibold)).monospacedDigit()
                    Text("Left 05:00    Right 03:32").font(.subheadline)
                    exampleActions(["Switch", "Pause", "Stop"])
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 22))
                .accessibilityElement(children: .combine)
                Text("Use Pause in Milk Tap, the Live Activity or a medium or large Home Screen widget. Resume continues on the same side. Stop while paused saves up to the pause. Update both phones before using Pause.")
                Text("If a timer doesn’t appear automatically, open Milk Tap and tap Show Live Activity when available.")
                partnerNote
                if #available(iOS 18, *) {
                    NavigationLink {
                        ControlGuide()
                    } label: {
                        Label("Set up Control Centre separately", systemImage: "switch.2")
                            .frame(minHeight: 44)
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(Color.milkInk)
            .padding(18)
        }
        .background(Color.milkBackground)
        .navigationTitle("Lock Screen widgets")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var partnerNote: some View {
        Label("After joining a partner, turn on Show last feed on each iPhone to allow shared widgets. Updates can take time. Open Milk Tap and use Sync now if needed.",
              systemImage: "person.2")
            .font(.footnote)
            .foregroundStyle(Color.milkSecondary)
    }

    private func guideHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(.title3, design: .rounded, weight: .bold))
            .accessibilityAddTraits(.isHeader)
    }

    private func panel(_ caption: String, buttons: [String]) -> some View {
        VStack(spacing: 8) {
            Text(caption)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
            exampleActions(buttons)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private func exampleActions(_ titles: [String]) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(titles, id: \.self) { title in
                Text(title)
                    .font(.caption.weight(.semibold))
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(Color.milkSurface, in: Capsule())
            }
        }
    }
}

private enum SetupStep: Int, CaseIterable {
    case hold = 1, customise, area, find, choose, finish

    var instruction: String {
        switch self {
        case .hold: return "Hold the Lock Screen"
        case .customise: return "Tap Customise, then Lock Screen"
        case .area: return "Tap below the clock"
        case .find: return "Find Milk Tap"
        case .choose: return "Choose Compact or both panels"
        case .finish: return "Tap Done"
        }
    }
}

/// Decorative diagrams use a fixed scale. Full instructions resize separately.
private struct SetupPhone: View {
    let step: SetupStep

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.milkTint)
            VStack(spacing: 4) {
                if step == .finish {
                    pill("Done").frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 7))
                }
                Text("9:41").font(.system(size: 18, weight: .medium, design: .rounded))
                if step == .area {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.milkPurple, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .frame(height: 17)
                }
                if step == .finish { pill("Left    Right") }
                Spacer(minLength: 0)
                if step == .customise { pill("Customise") }
                if step == .find || step == .choose {
                    VStack(spacing: 5) {
                        Label("Milk Tap", systemImage: step == .find ? "magnifyingglass" : "drop.fill")
                            .font(.system(size: 7, weight: .semibold))
                        if step == .choose {
                            pill("Left    Right")
                            HStack(spacing: 3) { pill("L"); pill("R") }
                        } else {
                            Capsule().fill(Color.milkTint).frame(width: 40, height: 4)
                        }
                    }
                    .padding(5)
                    .background(Color.milkSurface, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(7)
            if step == .hold || step == .area {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.milkBerry)
                    .offset(x: 10, y: step == .hold ? 20 : 11)
            }
        }
        .foregroundStyle(Color.milkInk)
        .frame(width: 70, height: 108)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.milkPurple, lineWidth: 2))
    }

    private func pill(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .foregroundStyle(Color.milkBackground)
            .background(Color.milkPurple, in: Capsule())
    }
}

struct ControlGuide: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label("Open Control Centre. Swipe down from the top right or up from the bottom on a phone with a Home button.",
                      systemImage: "hand.draw")
                Label("Touch and hold an empty area, then tap Add a Control.", systemImage: "plus.circle")
                Label("Search for Milk Tap and choose your controls.", systemImage: "magnifyingglass")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 12)], spacing: 12) {
                    control("Start Left", symbol: "arrow.left.circle.fill")
                    control("Start Right", symbol: "arrow.right.circle.fill")
                    control("Switch Side", symbol: "arrow.triangle.2.circlepath")
                    control("Stop Feed", symbol: "stop.fill")
                }
                Text("These iOS 18 controls are separate from Lock Screen widgets. Switch and Stop require an active feed. Unlock when prompted.")
                    .font(.callout)
                    .foregroundStyle(Color.milkSecondary)
            }
            .foregroundStyle(Color.milkInk)
            .padding(22)
        }
        .background(Color.milkBackground)
        .navigationTitle("Control Centre")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func control(_ title: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(symbol == "stop.fill" ? Color.milkBerry : Color.milkPurple)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .padding(.vertical, 8)
        .background(Color.milkSurface, in: RoundedRectangle(cornerRadius: 22))
    }
}
