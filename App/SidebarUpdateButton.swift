import AppKit
import Foundation
import SwiftUI

// MARK: - Release Notes Parsing

struct UpdateReleaseNotesModel: Equatable {
    let intro: [String]
    let items: [String]
    let footer: [String]

    var isEmpty: Bool {
        intro.isEmpty && items.isEmpty && footer.isEmpty
    }
}

enum UpdateReleaseNotesParser {
    static func parse(_ markdown: String) -> UpdateReleaseNotesModel {
        var intro: [String] = []
        var items: [String] = []
        var footer: [String] = []
        var inFooter = false

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") { continue }

            let plain = line.replacingOccurrences(of: "**", with: "")
            if plain.lowercased().hasPrefix("full changelog") { continue }

            if line.hasPrefix("* ") || line.hasPrefix("- ") {
                let item = cleanItem(String(line.dropFirst(2)))
                if !item.isEmpty {
                    items.append(item)
                }
                continue
            }

            let paragraph = cleanInline(line)
            guard !paragraph.isEmpty else { continue }
            if inFooter || !items.isEmpty {
                inFooter = true
                footer.append(paragraph)
            } else {
                intro.append(paragraph)
            }
        }

        return UpdateReleaseNotesModel(intro: intro, items: items, footer: footer)
    }

    private static func cleanItem(_ raw: String) -> String {
        var text = cleanInline(raw)
        let pattern = #"\s+by\s+@[^\s]+\s+in\s+(https?://\S+)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = text as NSString
            if let match = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last {
                let url = ns.substring(with: match.range(at: 1))
                var suffix = ""
                if let range = url.range(of: #"/pull/(\d+)"#, options: .regularExpression) {
                    let number = url[range].replacingOccurrences(of: "/pull/", with: "")
                    suffix = " (#\(number))"
                }
                text = ns.replacingCharacters(in: match.range, with: suffix)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanInline(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^)]+)\)"#) {
            let ns = text as NSString
            text = linkRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: "$1"
            )
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ReleaseNotesContent: View {
    let release: UpdateRelease
    var showLink: Bool = true
    var onOpenRelease: (() -> Void)? = nil

    private var parsed: UpdateReleaseNotesModel {
        UpdateReleaseNotesParser.parse(release.notes)
    }

    var body: some View {
        let notes = parsed
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(notes.intro.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsTheme.foreground.opacity(0.9))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !notes.items.isEmpty {
                Text("What's changed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsTheme.foreground)
                    .padding(.top, notes.intro.isEmpty ? 0 : 2)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("•")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(SettingsTheme.muted)
                            Text(item)
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsTheme.foreground.opacity(0.9))
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else if notes.intro.isEmpty {
                Text("Bug fixes and improvements.")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsTheme.foreground.opacity(0.9))
            }

            ForEach(Array(notes.footer.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showLink {
                Button {
                    if let onOpenRelease {
                        onOpenRelease()
                    } else {
                        NSWorkspace.shared.open(release.htmlURL)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("View release on GitHub")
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
                .padding(.top, 2)
            }
        }
    }
}

// MARK: - Update Release Notes Popover

struct UpdateReleasePopover: View {
    @ObservedObject var model: StudioViewModel
    let release: UpdateRelease
    let close: () -> Void

    private var actionTitle: String {
        release.preferredAsset != nil ? "Download Update" : "Open Release"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Update ready to download")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.foreground)
                Text("v\(release.version.description) · \(model.updateChannel.label) channel")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
            }

            ScrollView {
                ReleaseNotesContent(
                    release: release,
                    showLink: true,
                    onOpenRelease: { model.openReleasePage(release) }
                )
                .padding(.top, 12)
                .padding(.horizontal, 2)
                .padding(.bottom, 2)
            }
            .frame(maxHeight: 300)

            SettingsTheme.border
                .frame(height: 1)
                .padding(.top, 12)

            T3Button(
                title: actionTitle,
                systemImage: "arrow.down",
                kind: .primary,
                size: .sm,
                fullWidth: true
            ) {
                model.openUpdateDownload(release)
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

    private var release: UpdateRelease? {
        if case .available(let release) = model.updateState {
            return release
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
        case .checking: return "arrow.triangle.2.circlepath"
        case .idle, .upToDate: return "arrow.triangle.2.circlepath"
        }
    }

    private var iconColor: Color {
        if release != nil { return SettingsTheme.primary }
        if case .failed = model.updateState { return SettingsTheme.warning }
        return hovering || showPopover ? SettingsTheme.foreground : SettingsTheme.muted
    }

    private var background: Color {
        if release != nil { return SettingsTheme.primarySoft }
        return hovering || showPopover ? SettingsTheme.rowHover : Color.clear
    }

    private var border: Color {
        if release != nil { return SettingsTheme.primaryBorder }
        return hovering || showPopover ? SettingsTheme.border : Color.clear
    }

    private var tooltip: String {
        switch model.updateState {
        case .idle:
            return "Check for updates"
        case .checking:
            return "Checking for updates…"
        case .available(let release):
            return "Update v\(release.version.description) ready to download"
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
            if let release {
                UpdateReleasePopover(model: model, release: release) {
                    showPopover = false
                }
            }
        }
        .accessibilityIdentifier("sidebar-update-button")
    }

    private func handleClick() {
        if release != nil {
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
