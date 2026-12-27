import AppKit
import Foundation
import SwiftUI

// MARK: - Release Notes Parsing

struct UpdateReleaseNotesModel: Equatable {
    var intro: [String] = []
    var items: [String] = []
    /// Changes left out of `items`: housekeeping, plus anything past `UpdateReleaseNotesParser.maxItems`.
    var smallerChanges = 0
    var footer: [String] = []

    var smallerChangesText: String? {
        guard smallerChanges > 0 else { return nil }
        let noun = smallerChanges == 1 ? "change" : "changes"
        return items.isEmpty ? "\(smallerChanges) smaller \(noun)." : "Plus \(smallerChanges) more \(noun)."
    }
}

/// Turns GitHub's generated notes ("* feat: add X by @user in https://…/pull/9") into plain sentences.
enum UpdateReleaseNotesParser {
    static let maxItems = 5

    private static let housekeepingTypes: Set<String> = [
        "chore", "ci", "docs", "test", "tests", "build", "refactor", "style", "revert"
    ]
    private static let changeTypes = housekeepingTypes.union(["feat", "fix", "perf"])
    /// Scopes that never reach the Mac app, so `feat(site)` is not news to someone updating it.
    private static let housekeepingScopes: Set<String> = ["ci", "deps", "docs", "platform", "release", "site"]

    static func parse(_ markdown: String) -> UpdateReleaseNotesModel {
        var model = UpdateReleaseNotesModel()
        var features: [String] = []
        var others: [String] = []
        var sawItem = false
        var skippingSection = false

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                skippingSection = line.lowercased().contains("new contributors")
                continue
            }

            let plain = line.replacingOccurrences(of: "**", with: "")
            if plain.lowercased().hasPrefix("full changelog") { continue }
            if skippingSection { continue }

            if line.hasPrefix("* ") || line.hasPrefix("- ") {
                sawItem = true
                let change = parseChange(String(line.dropFirst(2)))
                if change.text.isEmpty { continue }
                if change.isHousekeeping {
                    model.smallerChanges += 1
                } else if change.type == "feat" {
                    features.append(change.text)
                } else {
                    others.append(change.text)
                }
                continue
            }

            let paragraph = cleanInline(line)
            guard !paragraph.isEmpty else { continue }
            if sawItem {
                model.footer.append(paragraph)
            } else {
                model.intro.append(paragraph)
            }
        }

        let all = features + others
        model.items = Array(all.prefix(maxItems))
        model.smallerChanges += all.count - model.items.count
        return model
    }

    private struct Change {
        var text: String
        var type: String?
        var isHousekeeping: Bool
    }

    private static func parseChange(_ raw: String) -> Change {
        var text = cleanInline(raw)
        var isBot = false
        if let credit = text.range(of: #"\s+by\s+@\S+\s+in\s+https?://\S+$"#, options: .regularExpression) {
            isBot = text[credit].contains("[bot]") || text[credit].contains("@dependabot")
            text.removeSubrange(credit)
        }

        var type: String?
        var scope: String?
        if let prefix = text.range(of: #"^[A-Za-z]+(\([^)]*\))?!?:\s+"#, options: .regularExpression) {
            let parts = text[prefix].lowercased().components(separatedBy: CharacterSet(charactersIn: "()!: "))
            if changeTypes.contains(parts[0]) {
                type = parts[0]
                scope = parts[1].isEmpty ? nil : parts[1]
                text.removeSubrange(prefix)
            }
        }

        return Change(
            text: capitalized(text.trimmingCharacters(in: .whitespacesAndNewlines)),
            type: type,
            isHousekeeping: isBot
                || type.map(housekeepingTypes.contains) == true
                || scope.map(housekeepingScopes.contains) == true
        )
    }

    /// Leaves names such as "iPhone" and "macOS" alone.
    private static func capitalized(_ text: String) -> String {
        let firstWord = text.prefix { !$0.isWhitespace }
        guard let first = text.first, firstWord == firstWord.lowercased() else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func cleanInline(_ raw: String) -> String {
        raw.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^)]+)\)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ReleaseAge {
    static func text(from published: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(published)))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
}

extension UpdateRelease {
    func versionLine(at now: Date) -> String {
        let label = "v\(version.description)"
        guard let publishedAt else { return label }
        return "\(label) · \(ReleaseAge.text(from: publishedAt, to: now))"
    }
}

// MARK: - Release Notes Views

private struct ReleaseNotesBody: View {
    let release: UpdateRelease

    var body: some View {
        let notes = UpdateReleaseNotesParser.parse(release.notes)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(notes.intro.enumerated()), id: \.offset) { _, paragraph in
                line(paragraph)
            }

            if !notes.items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("•")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(SettingsTheme.muted)
                                .accessibilityHidden(true)
                            line(item)
                        }
                    }
                }
            }

            if let smaller = notes.smallerChangesText {
                line(smaller, muted: true)
            } else if notes.items.isEmpty && notes.intro.isEmpty {
                line("Bug fixes and improvements.")
            }

            ForEach(Array(notes.footer.enumerated()), id: \.offset) { _, paragraph in
                line(paragraph, muted: true)
            }
        }
    }

    private func line(_ text: String, muted: Bool = false) -> some View {
        Text(text)
            .font(.system(size: muted ? 11.5 : 12))
            .foregroundStyle(muted ? SettingsTheme.muted : SettingsTheme.foreground.opacity(0.9))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Notes for the newest release, then for each release skipped since the installed version.
/// The caller shows the newest version number in its own heading.
struct ReleaseNotesContent: View {
    static let maxEarlier = 5

    let update: AvailableUpdate
    let now: Date
    let onOpenRelease: () -> Void

    var body: some View {
        let hidden = update.earlier.count - Self.maxEarlier
        VStack(alignment: .leading, spacing: 16) {
            ReleaseNotesBody(release: update.latest)

            ForEach(update.earlier.prefix(Self.maxEarlier)) { release in
                VStack(alignment: .leading, spacing: 6) {
                    Text(release.versionLine(at: now))
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsTheme.muted)
                        .accessibilityAddTraits(.isHeader)
                    ReleaseNotesBody(release: release)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if hidden > 0 {
                    Text("Plus \(hidden) earlier version\(hidden == 1 ? "" : "s").")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsTheme.muted)
                }
                Button(action: onOpenRelease) {
                    HStack(spacing: 4) {
                        Text(update.earlier.isEmpty ? "View release on GitHub" : "View all releases on GitHub")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
                    .underline(true, color: SettingsTheme.muted.opacity(0.45))
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Update Release Notes Popover

struct UpdateReleasePopover: View {
    @ObservedObject var model: StudioViewModel
    let update: AvailableUpdate
    let close: () -> Void

    private var actionTitle: String {
        update.latest.preferredAsset != nil ? "Download Update" : "Open Release"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Update ready to download")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.foreground)
                Text(update.latest.versionLine(at: model.clockNow))
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
            }

            ScrollView {
                ReleaseNotesContent(
                    update: update,
                    now: model.clockNow,
                    onOpenRelease: { model.openReleaseNotes(for: update) }
                )
                .padding(.vertical, 12)
            }
            .frame(maxHeight: 300)
            .scrollIndicatorsFlash(onAppear: true)

            SettingsTheme.border
                .frame(height: 1)

            T3Button(
                title: actionTitle,
                systemImage: "arrow.down",
                kind: .primary,
                size: .sm,
                fullWidth: true
            ) {
                model.openUpdateDownload(update.latest)
                close()
            }
            .padding(.top, 10)
        }
        .padding(14)
        .frame(width: 360)
        .background(SettingsTheme.card)
        .foregroundStyle(SettingsTheme.foreground)
    }
}

// MARK: - Sidebar Update Button

struct SidebarUpdateButton: View {
    @ObservedObject var model: StudioViewModel
    @State private var showPopover = false
    @State private var hovering = false

    private var update: AvailableUpdate? {
        if case .available(let update) = model.updateState {
            return update
        }
        return nil
    }

    private var isChecking: Bool {
        model.updateState.isChecking
    }

    private var iconName: String {
        switch model.updateState {
        case .available: return "arrow.down"
        case .failed: return "exclamationmark.triangle"
        case .checking, .idle, .upToDate: return "arrow.down.circle"
        }
    }

    private var iconColor: Color {
        if update != nil { return SettingsTheme.primary }
        if case .failed = model.updateState { return SettingsTheme.warning }
        return hovering || showPopover ? SettingsTheme.foreground : SettingsTheme.muted
    }

    private var background: Color {
        if update != nil { return SettingsTheme.primarySoft }
        return hovering || showPopover ? SettingsTheme.rowHover : Color.clear
    }

    private var border: Color {
        if update != nil { return SettingsTheme.primaryBorder }
        return hovering || showPopover ? SettingsTheme.border : Color.clear
    }

    private var tooltip: String {
        switch model.updateState {
        case .idle:
            return "Check for updates"
        case .checking:
            return "Checking for updates…"
        case .available(let update):
            return "Update v\(update.latest.version.description) ready to download"
        case .upToDate(let latest):
            if let latest {
                return "Up to date (v\(latest)) · Check again"
            }
            return "Up to date · Check again"
        case .failed(let message):
            return "Could not check for updates: \(message)"
        }
    }

    var body: some View {
        Button(action: handleClick) {
            ZStack {
                if isChecking {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.68)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }
            .frame(width: 30, height: 30)
            .background(Circle().fill(background))
            .overlay {
                Circle().strokeBorder(border, lineWidth: 1)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(isChecking)
        .help(tooltip)
        .accessibilityLabel(tooltip)
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            if let update {
                UpdateReleasePopover(model: model, update: update) {
                    showPopover = false
                }
            }
        }
        .accessibilityIdentifier("sidebar-update-button")
    }

    private func handleClick() {
        if update != nil {
            showPopover = true
            return
        }
        guard !model.updateState.isChecking else { return }
        Task { @MainActor in
            await model.checkForUpdates()
            switch model.updateState {
            case .available:
                showPopover = true
            case .upToDate(let latest):
                if let latest {
                    model.showToast("AgentPace is up to date (v\(latest))")
                } else {
                    model.showToast("No releases are available on the \(model.updateChannel.label.lowercased()) channel yet")
                }
            case .failed(let message):
                model.showToast("Could not check for updates: \(message)")
            case .idle, .checking:
                break
            }
        }
    }
}
