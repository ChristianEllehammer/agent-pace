import AppKit
import SwiftUI

/// Shared NSPopover construction and focus management used by both the live menu bar
/// delegate and the headless AppKit UI verifier so tests exercise the exact production path.
@MainActor
enum MenuBarPopoverSupport {
    static func makePopover(
        model: StudioViewModel,
        delegate: NSPopoverDelegate?,
        animates: Bool = true,
        close: @escaping () -> Void,
        onOpenStudio: @escaping () -> Void,
        onRefresh: (@MainActor () -> Void)? = nil,
        onQuit: (@MainActor () -> Void)? = nil,
        initialSingle: Bool? = nil,
        initialAccountID: String? = nil
    ) -> NSPopover {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = animates
        pop.delegate = delegate
        let contentView = MenuBarPopoverView(
            model: model,
            close: close,
            onOpenStudio: onOpenStudio,
            onRefresh: onRefresh,
            onQuit: onQuit,
            initialSingle: initialSingle,
            initialAccountID: initialAccountID
        )
        pop.contentViewController = NSHostingController(rootView: contentView)
        return pop
    }

    static func present(
        _ pop: NSPopover,
        relativeTo rect: NSRect,
        of view: NSView,
        preferredEdge: NSRectEdge
    ) {
        pop.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
        if let window = pop.contentViewController?.view.window {
            window.initialFirstResponder = nil
            window.makeKey()
            window.makeFirstResponder(nil)
            DispatchQueue.main.async { [weak window] in
                window?.makeFirstResponder(nil)
            }
        }
    }

    static func clearFocus(in popover: NSPopover?) {
        clearFocus(in: popover?.contentViewController?.view.window)
    }

    static func clearFocus(in window: NSWindow?) {
        guard let window else { return }
        window.initialFirstResponder = nil
        window.makeFirstResponder(nil)
    }
}

/// Real AppKit / SwiftUI headless behavioral verifier.
/// Runs with `NSApp.setActivationPolicy(.prohibited)` and offscreen windows at (-30000, -30000)
/// so no windows, Dock icons, or host-app changes ever appear on screen.
@MainActor
enum HeadlessUIVerifier {
    private struct VerificationFailure: Error, CustomStringConvertible {
        let description: String
    }

    private final class PopoverDelegateSpy: NSObject, NSPopoverDelegate {
        weak var popover: NSPopover?
        var didShowCount = 0

        func popoverDidShow(_ notification: Notification) {
            didShowCount += 1
            MenuBarPopoverSupport.clearFocus(in: popover)
        }
    }

    private struct AXNode {
        let element: AnyObject
        let role: String
        let label: String
        let title: String
        let value: String
        let help: String
        let frame: NSRect

        var combinedText: String {
            [label, title, value, help].filter { !$0.isEmpty }.joined(separator: " | ")
        }
    }

    static func run(arguments: [String]) -> Int32 {
        NSApp.finishLaunching()
        // Activate SwiftUI's macOS accessibility bridge so NSHostingView populates live
        // AccessibilityNode trees offscreen (zero visible windows, .prohibited policy).
        let axEnhanced = NSSelectorFromString("setAccessibilityEnhancedUserInterface:")
        if NSApp.responds(to: axEnhanced) {
            let fn = unsafeBitCast(
                NSApp.method(for: axEnhanced),
                to: (@convention(c) (AnyObject, Selector, Bool) -> Void).self
            )
            fn(NSApp, axEnhanced, true)
        }
        SnapshotRendering.isActive = true
        defer { SnapshotRendering.isActive = false }

        let checks: [(String, () throws -> String)] = [
            ("popover-focus-shortcuts-noscroll", verifyPopoverFocusShortcutsAndNoScroll),
            ("popover-adaptive-plans-ax", verifyPopoverAdaptivePlansAndAccessibility),
            ("popover-reorder-pacedots-sync", verifyPopoverReorderAndPaceDotsLiveSync),
            ("settings-menubar-modes-renderer", verifySettingsMenuBarControlsAndRenderer),
            ("widget-matrix-ax-headers-on-off", verifyWidgetMatrixAccessibility),
        ]

        var passed = 0
        var failed = 0
        for (name, check) in checks {
            do {
                let detail = try check()
                passed += 1
                print("PASS [\(name)] \(detail)")
            } catch {
                failed += 1
                fputs("FAIL [\(name)] \(error)\n", stderr)
            }
        }

        print("Headless UI verification: \(passed)/\(checks.count) checks passed.")
        return failed == 0 ? 0 : 1
    }

    // MARK: - 1. Real NSPopover focus, keyboard shortcuts, and zero scrollbar

    private static func verifyPopoverFocusShortcutsAndNoScroll() throws -> String {
        let model = try makePopoverModel(codexFixture: .proWeekly, style: .paceDots)
        let anchor = makeOffscreenWindow(size: CGSize(width: 40, height: 24))
        let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 24))
        anchor.contentView = anchorView
        anchor.orderFrontRegardless()
        defer {
            anchor.orderOut(nil)
            anchor.close()
        }

        var openStudioCount = 0
        var refreshCount = 0
        var quitCount = 0
        var closeCount = 0

        let delegate = PopoverDelegateSpy()
        let pop = MenuBarPopoverSupport.makePopover(
            model: model,
            delegate: delegate,
            animates: false,
            close: { closeCount += 1 },
            onOpenStudio: { openStudioCount += 1 },
            onRefresh: { refreshCount += 1 },
            onQuit: { quitCount += 1 }
        )
        delegate.popover = pop
        MenuBarPopoverSupport.present(pop, relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
        defer {
            pop.close()
            pop.contentViewController = nil
        }

        pumpRunLoop(duration: 0.12)

        guard pop.isShown else {
            throw VerificationFailure(description: "NSPopover did not report isShown=true")
        }
        guard let popWindow = pop.contentViewController?.view.window,
              let contentView = pop.contentViewController?.view else {
            throw VerificationFailure(description: "NSPopover contentView/window missing after show")
        }

        popWindow.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        popWindow.displayIfNeeded()
        pumpRunLoop(duration: 0.08)

        // 1a. Verify zero initial button focus / highlight.
        guard popWindow.initialFirstResponder == nil else {
            throw VerificationFailure(description: "Expected initialFirstResponder == nil, got \(String(describing: popWindow.initialFirstResponder))")
        }
        if let responder = popWindow.firstResponder, responder !== popWindow {
            throw VerificationFailure(description: "Expected no button/control focused on popover open, but firstResponder was \(type(of: responder)) (\(responder))")
        }

        // 1b. Verify zero NSScrollView / NSScroller anywhere in the live AppKit hierarchy.
        let scrollViews = findViews(ofType: NSScrollView.self, in: contentView)
        let scrollers = findViews(ofType: NSScroller.self, in: contentView)
        guard scrollViews.isEmpty && scrollers.isEmpty else {
            throw VerificationFailure(description: "Popover must not have scrollbars, found \(scrollViews.count) NSScrollView(s) and \(scrollers.count) NSScroller(s)")
        }
        let fittedHeight = contentView.frame.height
        guard fittedHeight >= 600 else {
            throw VerificationFailure(description: "Expected full-height unclipped popover for 10 accounts (>=600pt), got \(Int(fittedHeight))pt")
        }

        // 1c. Verify real AppKit keyboard shortcut delivery via performKeyEquivalent.
        func sendShortcut(_ chars: String, modifiers: NSEvent.ModifierFlags, keyCode: UInt16) throws {
            guard let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: popWindow.windowNumber,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: keyCode
            ) else {
                throw VerificationFailure(description: "Could not create NSEvent for '\(chars)'")
            }
            let handled = popWindow.performKeyEquivalent(with: event)
            pumpRunLoop(duration: 0.05)
            guard handled else {
                throw VerificationFailure(description: "popoverWindow.performKeyEquivalent did not handle shortcut '\(chars)' (modifiers: \(modifiers.rawValue))")
            }
        }

        model.selection = .providers
        model.isSettingsPresented = false

        try sendShortcut("o", modifiers: .command, keyCode: 31)
        guard openStudioCount == 1 && model.selection == .overview else {
            throw VerificationFailure(description: "⌘O failed: openStudioCount=\(openStudioCount), selection=\(String(describing: model.selection))")
        }

        try sendShortcut(",", modifiers: .command, keyCode: 43)
        guard openStudioCount == 2 && model.isSettingsPresented else {
            throw VerificationFailure(description: "⌘, failed: openStudioCount=\(openStudioCount), isSettingsPresented=\(model.isSettingsPresented)")
        }

        try sendShortcut("r", modifiers: .command, keyCode: 15)
        guard refreshCount == 1 else {
            throw VerificationFailure(description: "⌘R failed: refreshCount=\(refreshCount)")
        }

        try sendShortcut("q", modifiers: .command, keyCode: 12)
        guard quitCount == 1 else {
            throw VerificationFailure(description: "⌘Q failed: quitCount=\(quitCount)")
        }

        try sendShortcut("\u{1b}", modifiers: [], keyCode: 53)
        guard closeCount == 1 else {
            throw VerificationFailure(description: "Esc failed: closeCount=\(closeCount)")
        }

        return "firstResponder=window(no button focused), 0 scrollviews (height=\(Int(fittedHeight))pt for \(model.orderedPopoverAccounts.count) accounts), ⌘O/⌘,/⌘R/⌘Q/Esc all dispatched via performKeyEquivalent"
    }

    // MARK: - 2. Real Adaptive Single-Window Plans & Popover AX Tree

    private static func verifyPopoverAdaptivePlansAndAccessibility() throws -> String {
        // 2a. Codex Pro Weekly-only in list view + detail view
        let proModel = try makePopoverModel(codexFixture: .proWeekly, style: .paceDots)
        let proListNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let proListText = proListNodes.map(\.combinedText).joined(separator: "\n")
        for required in ["Refresh readings", "Settings", "Close menu", "Open", "⌘O", "Quit", "⌘Q", "Weekly · ", "5h · ", "7d · ", "Next reset "] {
            guard proListText.contains(required) else {
                throw VerificationFailure(description: "Pro Weekly popover list AX tree missing '\(required)'")
            }
        }
        guard !proListText.contains("Weekly · 7d") else {
            throw VerificationFailure(description: "Popover list AX tree still contains removed 'Weekly · 7d' pill")
        }
        guard proListNodes.contains(where: { $0.label.contains("from menu bar") || $0.label.contains("in menu bar") }) else {
            throw VerificationFailure(description: "Popover list AX tree missing Pace Dots pin toggle labels")
        }

        // Verify summary bar toggle hides the top pace banner cleanly AND no arrow status labels appear in rows.
        proModel.menuBarPrefs.showPopoverPaceSummary = false
        let noSummaryNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let noSummaryText = noSummaryNodes.map(\.combinedText).joined(separator: "\n")
        guard !noSummaryText.contains("Next reset ") && !noSummaryText.contains("over pace") else {
            throw VerificationFailure(description: "Hiding popover pace summary bar left summary banner in live AX tree")
        }
        for arrowLabel in ["Over pace", "Reserve", "On pace"] {
            let hasArrowImage = noSummaryNodes.contains(where: {
                $0.role == NSAccessibility.Role.image.rawValue && $0.label == arrowLabel
            })
            guard !hasArrowImage else {
                throw VerificationFailure(description: "Removed pointing-arrow pace icon '\(arrowLabel)' still present in popover list AX tree")
            }
        }
        proModel.menuBarPrefs.showPopoverPaceSummary = true

        // Verify configurable subname modes (badge-only hides subname text; always shows Primary on single-account Antigravity).
        proModel.menuBarPrefs.popoverAccountSubnameMode = .duplicatesBadge
        let badgeOnlyNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let agBadgeRow = badgeOnlyNodes.first(where: { $0.role == NSAccessibility.Role.button.rawValue && $0.combinedText.contains("Antigravity") && !$0.combinedText.contains("menu bar") })
        guard let agBadgeRow, !agBadgeRow.combinedText.contains("Primary") else {
            throw VerificationFailure(description: "Badge-only mode should hide 'Primary' subname on Antigravity row")
        }
        let originalIcons = proModel.displaySettings.showProviderIcons
        defer { proModel.displaySettings.showProviderIcons = originalIcons }
        for icons in [true, false] {
            proModel.displaySettings.showProviderIcons = icons
            let nodes = hostAndCollectAX(
                view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
                size: CGSize(width: 356, height: 760)
            )
            let accounts = proModel.enabledAccounts.filter { $0.provider == .claude }
            guard accounts.count >= 2 else { throw VerificationFailure(description: "Missing duplicate Claude fixture") }
            for (index, account) in accounts.enumerated() {
                let identity = "Claude, \(account.shortName), account \(index + 1)"
                guard nodes.contains(where: {
                    $0.role == NSAccessibility.Role.button.rawValue &&
                    ($0.label.contains(identity) || $0.title.contains(identity)) &&
                    (!$0.combinedText.contains("menu bar")) &&
                    (index != 0 || $0.combinedText.contains("%") || $0.combinedText.contains("percent"))
                }) else {
                    throw VerificationFailure(description: "Missing badge identity or quota for \(identity) with icons \(icons): \(nodes.filter { $0.combinedText.contains("Claude") }.map(\.combinedText))")
                }
            }
        }
        proModel.displaySettings.showProviderIcons = originalIcons

        proModel.menuBarPrefs.popoverAccountSubnameMode = .duplicatesBadgeAndText
        let dupTextNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let agDupRow = dupTextNodes.first(where: { $0.role == NSAccessibility.Role.button.rawValue && $0.combinedText.contains("Antigravity") && !$0.combinedText.contains("menu bar") })
        let claudePrimaryDupRow = dupTextNodes.first(where: { $0.role == NSAccessibility.Role.button.rawValue && $0.combinedText.contains("Claude") && $0.combinedText.contains("Primary") })
        guard let agDupRow, !agDupRow.combinedText.contains("Primary"), claudePrimaryDupRow != nil else {
            throw VerificationFailure(description: "Duplicates mode should hide 'Primary' on single Antigravity while keeping it on duplicate Claude")
        }

        proModel.menuBarPrefs.popoverAccountSubnameMode = .duplicatesText
        let names = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        guard !proModel.menuBarPrefs.popoverAccountSubnameMode.showsBadgeForDuplicates,
              names.contains(where: { $0.role == NSAccessibility.Role.button.rawValue && $0.combinedText.contains("Claude") && $0.combinedText.contains("Primary") }) else {
            throw VerificationFailure(description: "Name-only mode lost duplicate Claude names or enabled badges")
        }

        proModel.menuBarPrefs.popoverAccountSubnameMode = .always
        let alwaysNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: proModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let agAlwaysRow = alwaysNodes.first(where: { $0.role == NSAccessibility.Role.button.rawValue && $0.combinedText.contains("Antigravity") && !$0.combinedText.contains("menu bar") })
        guard let agAlwaysRow, agAlwaysRow.combinedText.contains("Primary") else {
            throw VerificationFailure(description: "Always mode should show 'Primary' subname on Antigravity row")
        }

        let proDetailNodes = hostAndCollectAX(
            view: MenuBarPopoverView(
                model: proModel,
                close: {},
                onOpenStudio: {},
                onRefresh: {},
                onQuit: {},
                initialSingle: true,
                initialAccountID: "codex"
            ),
            size: CGSize(width: 356, height: 420)
        )
        let proDetailText = proDetailNodes.map(\.combinedText).joined(separator: "\n")
        guard proDetailText.contains("Weekly · 7d") else {
            throw VerificationFailure(description: "Pro Weekly detail AX tree missing 'Weekly · 7d'")
        }
        guard !proDetailText.contains("Session · 5h") else {
            throw VerificationFailure(description: "Pro Weekly detail AX tree unexpectedly exposed 'Session · 5h'")
        }
        guard !proDetailText.contains("Reset time unavailable") else {
            throw VerificationFailure(description: "Pro Weekly detail AX tree unexpectedly exposed phantom unavailable window")
        }

        // 2b. ChatGPT Go Monthly-only in list view + detail view
        let goModel = try makePopoverModel(codexFixture: .go, style: .paceDots)
        let goListNodes = hostAndCollectAX(
            view: MenuBarPopoverView(model: goModel, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {}),
            size: CGSize(width: 356, height: 760)
        )
        let goListText = goListNodes.map(\.combinedText).joined(separator: "\n")
        guard goListText.contains("Monthly · ") && !goListText.contains("Monthly · 30d") else {
            throw VerificationFailure(description: "Go Monthly popover list AX tree should use inline 'Monthly · <reset>' without pill")
        }

        let goDetailNodes = hostAndCollectAX(
            view: MenuBarPopoverView(
                model: goModel,
                close: {},
                onOpenStudio: {},
                onRefresh: {},
                onQuit: {},
                initialSingle: true,
                initialAccountID: "codex"
            ),
            size: CGSize(width: 356, height: 420)
        )
        let goDetailText = goDetailNodes.map(\.combinedText).joined(separator: "\n")
        guard goDetailText.contains("Monthly · 30d") && !goDetailText.contains("Session · 5h") else {
            throw VerificationFailure(description: "Go Monthly detail AX tree should show 'Monthly · 30d' without 'Session · 5h'")
        }

        return "Inline timelines (Weekly/Monthly/5h/7d, no pills, no arrows), summary toggle, all 4 subname/badge modes, and Pro/Go detail AX trees verified"
    }

    // MARK: - 3. Live Drag-to-Reorder, Pin Toggle & Pace Dots Sync

    private static func verifyPopoverReorderAndPaceDotsLiveSync() throws -> String {
        let model = try makePopoverModel(codexFixture: .proWeekly, style: .paceDots)
        let view = MenuBarPopoverView(model: model, close: {}, onOpenStudio: {}, onRefresh: {}, onQuit: {})
        let hosting = NSHostingView(rootView: view)
        let window = makeOffscreenWindow(size: CGSize(width: 356, height: 760))
        window.contentView = hosting
        hosting.frame = NSRect(x: 0, y: 0, width: 356, height: 760)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(duration: 0.1)
        defer {
            window.orderOut(nil)
            window.close()
        }

        func rowButton(_ needle: String) -> AXNode? {
            let nodes = collectAccessibilityNodes(root: hosting)
            return nodes.first(where: {
                $0.role == NSAccessibility.Role.button.rawValue
                    && $0.combinedText.contains(needle)
                    && !$0.combinedText.contains("menu bar")
            })
        }

        guard let codexBefore = rowButton("Codex"), let agBefore = rowButton("Antigravity") else {
            let buttons = collectAccessibilityNodes(root: hosting)
                .filter { $0.role == NSAccessibility.Role.button.rawValue }
                .prefix(12)
                .map(\.combinedText)
                .joined(separator: "; ")
            throw VerificationFailure(description: "Could not locate Codex and Antigravity row buttons in live popover AX tree (buttons: \(buttons))")
        }
        let codexBeforeY = codexBefore.frame.midY
        let agBeforeY = agBefore.frame.midY
        let codexAboveAGBefore = codexBeforeY != agBeforeY

        // Trigger the exact callback invoked by PopoverAccountDropDelegate.
        model.reorderPopoverAccount(from: "antigravity", to: "codex")
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(duration: 0.08)

        guard let codexAfter = rowButton("Codex"), let agAfter = rowButton("Antigravity") else {
            throw VerificationFailure(description: "Could not locate Codex and Antigravity row buttons after reorder")
        }
        let codexAfterY = codexAfter.frame.midY
        let agAfterY = agAfter.frame.midY
        let flippedOrder = (codexBeforeY > agBeforeY && agAfterY > codexAfterY)
            || (codexBeforeY < agBeforeY && agAfterY < codexAfterY)
        guard codexAboveAGBefore && flippedOrder else {
            throw VerificationFailure(description: "Live popover visual AX order did not swap after reorder (before: codex=\(codexBeforeY) ag=\(agBeforeY), after: codex=\(codexAfterY) ag=\(agAfterY))")
        }

        let barFirst = model.menuBarPaceDotsPresentation(isDark: true).entries.first?.account.id
        guard barFirst == "antigravity" else {
            throw VerificationFailure(description: "Pace Dots menu bar order did not sync with popover reorder (first=\(barFirst ?? "nil"))")
        }

        // Press the live AX pin button for Antigravity and verify it toggles out of Pace Dots.
        let nodesAfter = collectAccessibilityNodes(root: hosting)
        guard let pinButton = nodesAfter.first(where: { $0.label.contains("Hide Antigravity") }) else {
            throw VerificationFailure(description: "Could not find live AX pin toggle for Antigravity")
        }
        let wasShown = model.menuBarPrefs.isAccountShownInPaceDots("antigravity", defaultVisibleIDs: model.defaultPaceDotAccountIDs)
        guard wasShown else {
            throw VerificationFailure(description: "Expected Antigravity initially pinned in Pace Dots")
        }
        guard performAXPress(pinButton.element) else {
            throw VerificationFailure(description: "Live AX press on Antigravity pin toggle returned false")
        }
        pumpRunLoop(duration: 0.08)
        let isShownNow = model.menuBarPrefs.isAccountShownInPaceDots("antigravity", defaultVisibleIDs: model.defaultPaceDotAccountIDs)
        guard !isShownNow else {
            throw VerificationFailure(description: "Pressing live AX pin button did not hide Antigravity from Pace Dots")
        }

        let duplicates = model.orderedPopoverAccounts.filter { $0.provider == .claude }.map(\.id)
        let before = MenuBarPopoverView.badgeAssignments(for: model).1
        guard duplicates.count >= 2, let first = duplicates.first, let last = duplicates.last,
              Set(duplicates.compactMap { before[$0] }).count == duplicates.count,
              Set(MenuBarPopoverView.duplicateBadgePalette).count >= ProviderAccountStore.maxAccountsPerProvider else {
            throw VerificationFailure(description: "Duplicate accounts need distinct badges up to the account limit")
        }
        model.reorderPopoverAccount(from: last, to: first)
        guard model.orderedPopoverAccounts.first(where: { $0.provider == .claude })?.id == last,
              MenuBarPopoverView.badgeAssignments(for: model).1 == before else {
            throw VerificationFailure(description: "Dragging duplicate accounts changed their badge identities")
        }

        return "Live popover AX row Y-order swapped (Antigravity -> top), Pace Dots order synced, live AX pin press toggled visibility"
    }

    // MARK: - 4. Interactive Settings → Menu Bar Controls + Live MenuBarLabelRenderer

    private static func verifySettingsMenuBarControlsAndRenderer() throws -> String {
        let model = try makePopoverModel(codexFixture: .proWeekly, style: .paceDots)
        model.openSettings(.menuBar)

        let size = CGSize(width: 1120, height: 820)
        let view = SettingsOverlayView(model: model).frame(width: size.width, height: size.height)
        let hosting = NSHostingView(rootView: view)
        let window = makeOffscreenWindow(size: size)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(duration: 0.12)
        defer {
            window.orderOut(nil)
            window.close()
        }

        let nodes = collectAccessibilityNodes(root: hosting)
        let modeButtons: [(MenuBarPaceDotMode, String)] = [
            (.singleDot, "Single Dot"),
            (.windowDots, "Session + Weekly"),
            (.miniBars, "Mini Pace Bars"),
        ]

        var darkPNGs: [MenuBarPaceDotMode: Data] = [:]
        var lightPNGs: [MenuBarPaceDotMode: Data] = [:]

        for (mode, title) in modeButtons {
            guard let buttonNode = nodes.first(where: {
                $0.role == NSAccessibility.Role.button.rawValue
                    && ($0.combinedText.contains(title))
            }) else {
                let sample = nodes.filter { !$0.combinedText.isEmpty }.prefix(12).map { "[\($0.role)] \($0.combinedText)" }.joined(separator: "; ")
                throw VerificationFailure(description: "Settings -> Menu Bar AX tree missing interactive button for '\(title)' (nodes=\(nodes.count), sample=\(sample))")
            }
            guard performAXPress(buttonNode.element) else {
                throw VerificationFailure(description: "Live AX press failed on Settings mode button '\(title)'")
            }
            pumpRunLoop(duration: 0.06)
            guard model.menuBarPrefs.paceDotMode == mode else {
                throw VerificationFailure(description: "Pressing '\(title)' did not select \(mode.rawValue) (got \(model.menuBarPrefs.paceDotMode.rawValue))")
            }

            for isDark in [true, false] {
                let presentation = model.menuBarPaceDotsPresentation(isDark: isDark)
                let image = MenuBarLabelRenderer.renderMultiAccountPaceDots(
                    entries: presentation.entries,
                    prefs: model.menuBarPrefs,
                    displaySettings: model.displaySettings,
                    now: model.clockNow,
                    forDarkBackground: isDark
                )
                guard image.size.height == 22 && image.size.width > 12 else {
                    throw VerificationFailure(description: "Unexpected menu bar image size \(image.size) for \(mode.rawValue) (dark=\(isDark))")
                }
                guard let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]),
                      !png.isEmpty else {
                    throw VerificationFailure(description: "Failed to rasterize menu bar image for \(mode.rawValue) (dark=\(isDark))")
                }
                if isDark { darkPNGs[mode] = png } else { lightPNGs[mode] = png }
            }
        }

        guard Set(darkPNGs.values).count == 3 && Set(lightPNGs.values).count == 3 else {
            throw VerificationFailure(description: "Expected 3 visually distinct Pace Dots menu bar renders in both dark and light modes")
        }

        return "Live AX press switched all 3 Pace Dots modes (Single Dot / Session + Weekly / Mini Pace Bars) with 3 distinct 22pt renders in dark & light"
    }

    // MARK: - 5. Real macOS Accessibility (VoiceOver) Tree for Matrix Widgets

    private static func verifyWidgetMatrixAccessibility() throws -> String {
        let now = OffscreenSnapshots.fixtureNow
        let copilot = ProviderQuota(
            provider: .copilot,
            accountID: "copilot",
            session: QuotaWindowMetrics.make(
                label: "Chat",
                shortWindow: "30d",
                windowMinutes: 30 * 1440,
                leftPercent: 84,
                resetsAt: now.addingTimeInterval(14 * 86400),
                now: now
            ),
            weekly: QuotaWindowMetrics.make(
                label: "Premium",
                shortWindow: "30d",
                windowMinutes: 30 * 1440,
                leftPercent: 61,
                resetsAt: now.addingTimeInterval(14 * 86400),
                now: now
            ),
            updatedAt: now
        )
        let baseDemo = PaceSnapshot.demo(.realistic, now: now)
        var providers = baseDemo.providers
        providers["copilot"] = copilot

        var checkedCases = 0
        for showHeaders in [true, false] {
            var settings = WidgetDisplaySettings.defaultInstance
            settings.showColumnHeaders = showHeaders
            let snapshot = PaceSnapshot(
                generatedAt: now,
                providers: providers,
                isLiveData: true,
                settings: settings,
                customProviders: []
            )

            let mediumNodes = hostAndCollectAX(
                view: CompactAllWidgetView(snapshot: snapshot, now: now).frame(width: 360, height: 169),
                size: CGSize(width: 360, height: 169)
            )
            let mediumText = mediumNodes.map(\.combinedText).joined(separator: "\n")
            guard mediumText.contains("Copilot") && mediumText.contains("Chat") && mediumText.contains("Premium") else {
                throw VerificationFailure(description: "Medium Matrix widget AX tree (showColumnHeaders=\(showHeaders)) missing Copilot/Chat/Premium spoken labels")
            }

            let largeNodes = hostAndCollectAX(
                view: LargeAllWidgetView(snapshot: snapshot, now: now).frame(width: 360, height: 376),
                size: CGSize(width: 360, height: 376)
            )
            let largeText = largeNodes.map(\.combinedText).joined(separator: "\n")
            guard largeText.contains("Copilot") && largeText.contains("Chat") && largeText.contains("Premium") else {
                throw VerificationFailure(description: "Large Matrix widget AX tree (showColumnHeaders=\(showHeaders)) missing Copilot/Chat/Premium spoken labels")
            }
            checkedCases += 2
        }

        return "Verified live NSAccessibility / VoiceOver labels (Copilot Chat & Premium) across \(checkedCases) Medium & Large Matrix widget hosts (headers ON and OFF)"
    }

    // MARK: - Helpers

    private static func makePopoverModel(
        codexFixture: OffscreenSnapshots.CodexFixture,
        style: MenuBarDisplayStyle
    ) throws -> StudioViewModel {
        let now = OffscreenSnapshots.fixtureNow
        let model = OffscreenSnapshots.makeDemoModel(
            snapshot: .demo(.realistic, now: now),
            appearance: .dark,
            now: now
        )
        try OffscreenSnapshots.seedResetEvidence(into: model, staleCredits: false, codexFixture: codexFixture)
        model.menuBarPrefs.style = style
        model.menuBarPrefs.paceDotMode = .windowDots
        model.menuBarPrefs.refreshWhenMenuOpens = false
        return model
    }

    private static func makeOffscreenWindow(size: CGSize, appearance: NSAppearance? = nil) -> NSWindow {
        let frame = NSRect(x: -30000, y: -30000, width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.appearance = appearance
        return window
    }

    private static func pumpRunLoop(duration: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    private static func findViews<T: NSView>(ofType type: T.Type, in root: NSView) -> [T] {
        var result: [T] = []
        if let typed = root as? T {
            result.append(typed)
        }
        for subview in root.subviews {
            result.append(contentsOf: findViews(ofType: type, in: subview))
        }
        return result
    }

    private static func hostAndCollectAX<V: View>(view: V, size: CGSize) -> [AXNode] {
        let hosting = NSHostingView(rootView: view)
        let window = makeOffscreenWindow(size: size)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(duration: 0.1)
        let nodes = collectAccessibilityNodes(root: hosting)
        window.orderOut(nil)
        window.close()
        return nodes
    }

    private static func performAXPress(_ element: AnyObject) -> Bool {
        if let ax = element as? NSAccessibilityProtocol {
            return ax.accessibilityPerformPress()
        }
        if let obj = element as? NSObject {
            let sel = NSSelectorFromString("accessibilityPerformPress")
            if obj.responds(to: sel) {
                let fn = unsafeBitCast(obj.method(for: sel), to: (@convention(c) (AnyObject, Selector) -> Bool).self)
                return fn(obj, sel)
            }
        }
        return false
    }

    private static func callObjCObject(_ obj: NSObject, _ selectorName: String) -> AnyObject? {
        let sel = NSSelectorFromString(selectorName)
        guard obj.responds(to: sel) else { return nil }
        return obj.perform(sel)?.takeUnretainedValue()
    }

    private static func callObjCRect(_ obj: NSObject, _ selectorName: String) -> NSRect {
        let sel = NSSelectorFromString(selectorName)
        guard obj.responds(to: sel) else { return .zero }
        let fn = unsafeBitCast(obj.method(for: sel), to: (@convention(c) (AnyObject, Selector) -> NSRect).self)
        return fn(obj, sel)
    }

    private static func collectAccessibilityNodes(root: AnyObject) -> [AXNode] {
        var result: [AXNode] = []
        var visited = Set<ObjectIdentifier>()

        func walk(_ element: AnyObject, depth: Int) {
            guard depth < 40 else { return }
            let id = ObjectIdentifier(element)
            guard visited.insert(id).inserted else { return }

            if let ax = element as? NSAccessibilityProtocol {
                let role = ax.accessibilityRole()?.rawValue ?? ""
                let label = ax.accessibilityLabel() ?? ""
                let title = ax.accessibilityTitle() ?? ""
                let value = (ax.accessibilityValue() as? CustomStringConvertible)?.description ?? ""
                let help = ax.accessibilityHelp() ?? ""
                let frame = ax.accessibilityFrame()
                result.append(AXNode(
                    element: element,
                    role: role,
                    label: label,
                    title: title,
                    value: value,
                    help: help,
                    frame: frame
                ))
            } else if let obj = element as? NSObject {
                let role = (callObjCObject(obj, "accessibilityRole") as? String) ?? ""
                let label = (callObjCObject(obj, "accessibilityLabel") as? String) ?? ""
                let title = (callObjCObject(obj, "accessibilityTitle") as? String) ?? ""
                let value = (callObjCObject(obj, "accessibilityValue") as? CustomStringConvertible)?.description ?? ""
                let help = (callObjCObject(obj, "accessibilityHelp") as? String) ?? ""
                let frame = callObjCRect(obj, "accessibilityFrame")
                if !role.isEmpty || !label.isEmpty || !title.isEmpty || !value.isEmpty || !help.isEmpty {
                    result.append(AXNode(
                        element: element,
                        role: role,
                        label: label,
                        title: title,
                        value: value,
                        help: help,
                        frame: frame
                    ))
                }
            }
            // AppKit can return mixed objects such as NSAccessibilityScrollerPart.
            // Swift's typed children array traps when it bridges those elements.
            if let obj = element as? NSObject {
                for selector in ["accessibilityChildren", "accessibilityChildrenInNavigationOrder"] {
                    guard let children = callObjCObject(obj, selector) as? NSArray else { continue }
                    for child in children {
                        walk(child as AnyObject, depth: depth + 1)
                    }
                }
            }
            if let view = element as? NSView {
                for subview in view.subviews {
                    walk(subview, depth: depth + 1)
                }
            }
        }

        walk(root, depth: 0)
        return result
    }
}
