#!/usr/bin/env python3
"""Exercise the generated widget preview with headless Chromium and synthetic data."""

import argparse
import base64
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "Scripts" / "widget-design.py"
STATES = ("everyday", "old-readings", "many-accounts", "empty")
THEMES = ("dark", "light")


def digest(path):
    return hashlib.sha256(path.read_bytes()).digest()


def check_generator():
    invalid = subprocess.run(
        [sys.executable, str(SCRIPT), "--variant", "invalid/<name>"], capture_output=True, text=True,
    )
    assert invalid.returncode == 2 and "Variant and set names" in invalid.stderr

    with tempfile.TemporaryDirectory(prefix="widget-design-test-") as tmp:
        fixture = Path(tmp)
        for directory in ("Scripts", "Shared"):
            (fixture / directory).mkdir()
        for name in ("widget-design.py", "widget-design.swift", "widget-design.html", "design-ocr.swift"):
            shutil.copyfile(ROOT / "Scripts" / name, fixture / "Scripts" / name)
        for name in ("WidgetViews.swift", "SnapshotModel.swift"):
            shutil.copyfile(ROOT / "Shared" / name, fixture / "Shared" / name)
        script = fixture / "Scripts" / SCRIPT.name
        views = fixture / "Shared" / "WidgetViews.swift"
        source = views.read_text()
        large_widgets = list(re.finditer(
            r"^public struct LargeAllWidgetView\s*:\s*View\s*\{.*?^}",
            source, re.MULTILINE | re.DOTALL,
        ))
        assert len(large_widgets) == 1, "Expected one LargeAllWidgetView in WidgetViews.swift"
        large_widget = large_widgets[0]
        fonts = list(re.finditer(
            r"Text\(reading\.percent\(showUsed: s\.showUsedPercent\)\)\s+"
            r"\.font\(\.system\(size: (\d+(?:\.\d+)?), weight: \.semibold\)\.monospacedDigit\(\)\)",
            large_widget[0],
        ))
        assert len(fonts) == 1, "Expected one monospaced percentage font in LargeAllWidgetView"
        stock_size = fonts[0][1]
        start, end = (large_widget.start() + offset for offset in fonts[0].span(1))
        variant_size = f'DesignVariant["numbers"] == "large" ? {stock_size} + 3 : {stock_size}'
        views.write_text(source[:start] + variant_size + source[end:])
        output = fixture / "preview.html"
        command = [sys.executable, str(script), "--out", str(output)]
        subprocess.run([*command, "--variant-set", "numbers", "--variant", "large"], check=True, timeout=420)
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(headless=True)
            page = browser.new_page()
            page.goto(output.as_uri())
            image = page.locator("#stage img")
            original = image.get_attribute("src")
            page.select_option("#variant", "large")
            assert image.get_attribute("src") != original
            expect(page.locator("#stage")).to_have_attribute("data-gui-variation", "numbers")
            browser.close()
        existing = digest(output)
        with views.open("a") as file:
            file.write('\n#error("Synthetic compile failure")\n')
        failure = subprocess.run(command, capture_output=True, text=True, timeout=300)
        assert failure.returncode == 1
        assert "Widget compilation failed" in failure.stderr
        assert f"{views}:" in failure.stderr and "Synthetic compile failure" in failure.stderr
        assert digest(output) == existing


def widget_pick(page, name):
    """Find a visible point belonging to this part rather than one of its nested picks."""
    region = page.locator(f'[data-swiftui-view="{name}"]')
    point = region.evaluate_all("""nodes => {
      for (const node of nodes) {
        const {x, y, width, height} = node.getBoundingClientRect()
        for (let dy = 1; dy < height; dy += 2)
          for (let dx = 1; dx < width; dx += 2)
            if (document.elementFromPoint(x + dx, y + dy) === node) return [x + dx, y + dy]
      }
      return null
    }""")
    assert point, f"No pickable point in {name}"
    page.mouse.click(*point)
    selection = page.locator("#stage [data-picked]")
    expect(selection).to_have_attribute("data-swiftui-view", name)
    relative, line = selection.get_attribute("data-source").split(":")
    assert relative == "Shared/WidgetViews.swift"
    content = (ROOT / relative).read_text().splitlines()[int(line) - 1]
    assert f"func {name.removesuffix('-part')}(" in content


def check_page(preview, screenshots):
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(headless=True)
        page = browser.new_page(viewport={"width": 900, "height": 650})
        console, requests = [], []
        page.on("pageerror", lambda error: console.append(str(error)))
        page.on("console", lambda msg: console.append(msg.text) if msg.type == "error" else None)
        page.on("request", lambda request: requests.append(request.url))
        uri = preview.as_uri()
        page.goto(uri)
        stage = page.locator("#stage")
        image = stage.locator("img")
        source = page.locator("#source")
        originals = set()

        for state in STATES:
            page.select_option("#scenario", state)
            for theme in THEMES:
                page.select_option("#theme", theme)
                encoded = image.get_attribute("src")
                assert encoded not in originals
                originals.add(encoded)
                assert image.evaluate("image => image.decode().then(() => image.naturalWidth)") > 1000
                if screenshots:
                    (screenshots / f"widget-{state}-{theme}-after.png").write_bytes(
                        base64.b64decode(encoded.partition(",")[2])
                    )
        page.select_option("#scenario", "everyday")
        page.select_option("#theme", "dark")
        if screenshots:
            page.screenshot(path=screenshots / "widget-preview-dark.png")
        widget_pick(page, "row-part")
        widget_pick(page, "cell-part")
        expect(source).to_contain_text("cell · Shared/WidgetViews.swift:")

        stage.focus()
        page.keyboard.press("ArrowRight")
        expect(stage.locator("[data-picked]")).to_have_count(1)
        page.keyboard.press("Escape")
        expect(stage.locator("[data-picked]")).to_have_count(0)
        lines = stage.locator("text-line[data-source]").filter(has_text="Claude")
        assert lines.count()
        lines.first.dblclick()
        expect(lines.first).to_have_attribute("contenteditable", "plaintext-only")
        edit = stage.locator("text-line[contenteditable]")
        edit.fill("<b>Synthetic edit</b>")
        expect(edit).to_have_text("<b>Synthetic edit</b>")
        expect(edit.locator("b")).to_have_count(0)

        original = image.get_attribute("src")
        page.select_option("#variant", "hidden")
        assert image.get_attribute("src") != original
        expect(stage).to_have_attribute("data-gui-variant", "hidden")
        expect(stage.locator("text-line[contenteditable]")).to_have_count(0)
        page.evaluate("""() => {
          localStorage.setItem('gui:variation:headers', 'original')
          dispatchEvent(new Event('gui:variation'))
        }""")
        expect(stage).to_have_attribute("data-gui-variant", "original")
        assert image.get_attribute("src") == original

        page.select_option("#scenario", "old-readings")
        page.select_option("#theme", "light")
        page.select_option("#variant", "hidden")
        shared = page.url
        page.goto(shared)
        expect(page.locator("#scenario")).to_have_value("old-readings")
        expect(stage).to_have_attribute("data-gui-variant", "hidden")
        for width in (320, 390, 768, 1440):
            page.set_viewport_size({"width": width, "height": 650})
            assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
        if screenshots:
            page.set_viewport_size({"width": 390, "height": 650})
            page.screenshot(path=screenshots / "widget-preview-narrow-light.png")

        page.goto(uri + "#scenario=unknown&theme=unknown&variant=unknown")
        expect(stage).to_have_attribute("data-gui-variant", "original")
        expect(page.locator("#scenario")).to_have_value("everyday")
        assert image.get_attribute("src") == original
        assert not console, console
        assert all(url.startswith(("file:", "data:")) for url in requests), requests
        browser.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", type=Path, default=ROOT / "build" / "widget-design" / "index.html")
    parser.add_argument("--screenshots", type=Path)
    args = parser.parse_args()
    if args.screenshots:
        args.screenshots.mkdir(parents=True, exist_ok=True)
    check_page(args.preview.resolve(), args.screenshots)
    print("Headless generation, source picking, editing, variants, navigation and responsive checks passed.")
    check_generator()
    print("Custom SwiftUI variant, invalid input and compiler failure recovery passed.")


if __name__ == "__main__":
    main()
