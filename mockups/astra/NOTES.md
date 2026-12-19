# AgentPace Studio

Open [index.html](index.html) directly. Select **Menu bar** or the stacked readout next to the battery to open the popover. Press ⌘K or Ctrl+K to search, Enter to open the first result, and Escape to dismiss the menu or clear the search.

## Design choices

- **Answer “Will it last?” first.** The top three cards follow the app’s primary providers. Switch between session and weekly windows to compare them on the same basis. The table keeps both windows visible for all six sample accounts, with a separate row for each Codex account.
- **Give the pace tick one meaning everywhere.** The vertical mark is the even-use target. A hatched gap shows a deficit. The app’s five-point tolerance determines under, on, or over pace. Text and shapes reinforce the mint, blue, and rust colors.
- **Keep the landscape away from the numbers.** A seeded illustration changes from daylight to moonlight. Surface colors, fine rules, tabular figures, and the original embedded provider marks carry through to the smaller menu and widget surfaces.
- **Separate observation from experiments.** Source and response time live in provider details. Pacing Lab varies future usage and reserve without changing account readings. Its shaded range shows how the forecast changes if usage rises or falls by 20%.
- **Use a single widget canvas.** The layout picker replaces the long gallery. The selected SVG is also the source for transparent 2× PNG exports. Studio and widget appearance are independent.

## Prototype boundaries

The sample clock is fixed at Wednesday 14:32. Quotas, history, latency, sync, and alerts are simulated in memory. Reloading restores defaults. Cursor and OpenRouter illustrate missing snapshots. Windsurf illustrates a failed source. The mockup reads no credentials or account files. Only an explicit usage-dashboard click leads to an external site. The macOS menu headings and traffic lights are decorative.
