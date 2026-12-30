// Draws the all-accounts widgets for widget-design.py, with made-up data:
//   widget-design <state> <dark|light> <out.png> <out.json> <variant-set> <variant>
// The JSON holds the picture's size, a box for each tagged view, and the variation sets read.
import AppKit
import SwiftUI

private let now = ISO8601DateFormatter().date(from: "2026-12-25T13:45:00Z")!

/// `session` and `weekly` are percent left and hours to the reset.
private func account(
    _ provider: TrackedProvider, _ id: String, _ label: String? = nil,
    session: (Double, Double?), weekly: (Double, Double?), minutesOld: Double = 1
) -> ProviderQuota {
    func window(_ name: String, _ short: String, _ minutes: Int, _ value: (Double, Double?)) -> QuotaWindowMetrics {
        .make(label: name, shortWindow: short, windowMinutes: minutes, leftPercent: value.0,
              resetsAt: value.1.map { now.addingTimeInterval($0 * 3600) }, now: now)
    }
    return ProviderQuota(
        provider: provider, accountID: id, accountLabel: label,
        session: window("Session", "5h", 300, session), weekly: window("Weekly", "7d", 10080, weekly),
        updatedAt: now.addingTimeInterval(-minutesOld * 60)
    )
}

private let states: [String: [ProviderQuota]] = {
    let codex = account(.codex, "codex", session: (100, 4.9), weekly: (0, 33))
    let antigravity = account(.antigravity, "antigravity", session: (93, 4.5), weekly: (98, 140))
    return [
        "everyday": [
            codex,
            account(.claude, "claude", session: (73, 3.1), weekly: (87, 66)),
            account(.claude, "claude-work", "Work", session: (88, 0.25), weekly: (78, 57)),
            antigravity,
        ],
        "old-readings": [
            codex,
            account(.claude, "claude", session: (100, nil), weekly: (98, 66), minutesOld: 2100),
            account(.claude, "claude-work", "Work", session: (100, nil), weekly: (90, 57), minutesOld: 5250),
            antigravity,
        ],
        "many-accounts": [
            account(.codex, "codex", session: (0, 1.2), weekly: (40, 80)),
            account(.claude, "claude", "Personal", session: (22, 2), weekly: (12, 90)),
            account(.claude, "claude-work", "Client Project X", session: (60, 3), weekly: (35, 30)),
            antigravity,
            account(.copilot, "copilot", session: (80, nil), weekly: (55, 200)),
            account(.gemini, "gemini", session: (70, 2), weekly: (60, 90)),
        ],
        "empty": [],
    ]
}()

private struct Sheet: View {
    let snapshot: PaceSnapshot
    let dark: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                caption("Medium")
                widget(CompactAllWidgetView(snapshot: snapshot, now: now), 344, 164)
                caption("Medium on a small iPhone").padding(.top, 10)
                widget(CompactAllWidgetView(snapshot: snapshot, now: now), 292, 141)
            }
            VStack(alignment: .leading, spacing: 8) {
                caption("Large")
                widget(LargeAllWidgetView(snapshot: snapshot, now: now), 344, 344)
            }
        }
        .padding(20)
        .background(Color(white: dark ? 0.27 : 0.82))
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(dark ? .white : .black)
    }

    private func widget(_ view: some View, _ width: CGFloat, _ height: CGFloat) -> some View {
        view.frame(width: width, height: height)
            .background(Color(white: dark ? 0.145 : 0.965))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

@main struct Draw {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 7, let accounts = states[arguments[1]],
              ["light", "dark"].contains(arguments[2]) else {
            FileHandle.standardError.write(Data("Invalid widget renderer arguments.\n".utf8))
            exit(2)
        }
        var settings = WidgetDisplaySettings()
        settings.showColumnHeaders = DesignVariant["headers"] != "hidden"
        settings.disabledProviders = []
        let snapshot = PaceSnapshot(
            generatedAt: now,
            providers: Dictionary(uniqueKeysWithValues: accounts.map { ($0.accountID, $0) }),
            settings: settings
        )
        let renderer = ImageRenderer(content: Sheet(snapshot: snapshot, dark: arguments[2] == "dark"))
        renderer.scale = 3
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            FileHandle.standardError.write(Data("Could not render a widget image.\n".utf8))
            exit(3)
        }
        try png.write(to: URL(fileURLWithPath: arguments[3]))
        try JSONSerialization.data(withJSONObject: [
            "width": image.width / 3, "height": image.height / 3,
            "boxes": Array(DesignTags.boxes.values), "sets": Array(DesignVariant.sets),
        ]).write(to: URL(fileURLWithPath: arguments[4]))
    }
}
