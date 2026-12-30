# Widget design preview

Generate the preview from your AgentPace checkout on a Mac with Xcode and Python 3.

```sh
python3 Scripts/widget-design.py
```

Open the printed `build/widget-design/index.html` path in a desktop browser or design tool. The page uses offscreen SwiftUI renders of the two all-accounts widgets, including a narrow Medium size. Choose a scenario, theme or variant, then click a widget element to see its file and line. With the preview focused, the arrow keys cycle through picks and Escape clears the selection. Double-click recognized text to try a temporary edit in the page. Rerun the command and reload after editing Swift.

The built-in **Headers** variation lets you compare the same widgets with the column labels shown or hidden.

To try a larger percentage in the large all-accounts widget, open [Shared/WidgetViews.swift](../Shared/WidgetViews.swift) in a scratch checkout. Within `LargeAllWidgetView`, find `Text(reading.percent(showUsed: s.showUsedPercent))` and replace its monospaced font modifier with the example below.

```swift
.font(.system(size: DesignVariant["numbers"] == "large" ? 15 + 3 : 15, weight: .semibold).monospacedDigit())
```

```sh
python3 Scripts/widget-design.py --variant-set numbers --variant large
```

The generator renders the original and each requested variant before writing the page. Return your Swift source to its normal form before building AgentPace. A design tool can read `data-source`, `data-astro-source-file` and `data-astro-source-loc` on each pick. The page also responds to `gui:variation` events using the `gui:variation:<set>` local storage key when the browser permits storage. The Variant menu works directly from the file.

The page is self-contained and local. It contains synthetic data and absolute paths to local Swift sources. Keep it in your checkout. The picker covers View declarations and simple, single-line functions returning `some View`. Text source locations are approximate and fall back to the enclosing pick when a literal cannot be identified. A failed generation prints a diagnostic and leaves the previous HTML available.

The browser and generation checks use Python Playwright and its headless Chromium.

```sh
python3 Scripts/test-widget-design.py
```
