#!/usr/bin/env python3
"""Show AgentPace's screens as a local web page whose boxes are its SwiftUI views.

A design tool that picks elements on a web page (Gui's design mode) can then pick a view
and learn the file and line that declare it. Nothing opens on screen: the screens come
from the offscreen snapshot renderer, with demo data.

Start it from the project root; it prints its address:

    python3 Scripts/design-preview.py

It builds a copy of the sources under build/design/, in which every `View` struct records
its frame, and rebuilds when a source file changes. The real sources are not modified.
Only views declared as `struct Name: View` with a multi-line `body` get a box. Lines of
text are read off the picture (design-ocr.swift), so each can be picked and, in Gui,
double-clicked and retyped. The names in LINKS switch screens when clicked; nothing else
in the picture operates the app.
"""

import html
import json
import os
import plistlib
import re
import struct
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "design"
SRC = WORK / "src"
PRODUCTS = WORK / "derived/Build/Products/Debug"
INPUTS = ("App", "Shared", "Widget", "Resources", "Config", "AgentPace.xcodeproj")

SURFACES = [
    "studio",
    "providers",
    "provider:claude",
    "provider:codex",
    "widgets",
    "pacing",
    "settings:general",
    "settings:appearance",
    "settings:menuBar",
    "onboarding:welcome",
    "popover",
    "popover:list",
]

# Text in the picture that goes to another screen when clicked.
LINKS = {
    "Overview": "studio",
    "Providers": "providers",
    "Widgets": "widgets",
    "Pacing": "pacing",
    "Settings": "settings/general",
    "Codex": "provider/codex",
    "Claude": "provider/claude",
}
SETTINGS_LINKS = {
    "General": "settings/general",
    "Appearance": "settings/appearance",
    "Menu Bar": "settings/menuBar",
}

VIEW_STRUCT = re.compile(
    r"\s*(?:private |fileprivate |public )?struct (\w+)(?:<[^>]*>)?\s*:\s*[^{]*\bView\b"
)
VIEW_BODY = re.compile(r"(\s*)(public )?var body: some View \{\s*$")

# Added to the copy only. Frames are in the window's coordinates, in points.
HELPER = """
@MainActor enum DesignTags {
    static var boxes: [String: [String: Any]] = [:]
    static func record(_ name: String, _ file: String, _ line: Int, _ f: CGRect) {
        boxes["\\(file):\\(line):\\(Int(f.minX)):\\(Int(f.minY))"] = [
            "name": name, "file": file, "line": line,
            "x": f.minX, "y": f.minY, "w": f.width, "h": f.height,
        ]
    }
    static func dump() {
        guard let out = ProcessInfo.processInfo.environment["VIEW_DUMP"],
              let data = try? JSONSerialization.data(withJSONObject: Array(boxes.values)) else { return }
        try? data.write(to: URL(fileURLWithPath: out))
    }
}

struct DesignTag: ViewModifier {
    let name: String
    let file: String
    let line: Int
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            let _ = MainActor.assumeIsolated {
                DesignTags.record(name, file, line, g.frame(in: .global))
            }
            Color.clear
        })
    }
}
"""


def tag_views(text, rel):
    """Wraps each View struct's body in DesignTag; `line` is the struct's line as written."""
    out, owner = [], None
    for number, line in enumerate(text.split("\n"), 1):
        declared = VIEW_STRUCT.match(line)
        if declared:
            owner = (declared.group(1), number)
        body = VIEW_BODY.match(line)
        if body and owner:
            indent, public = body.group(1), body.group(2) or ""
            tag = f'DesignTag(name: "{owner[0]}", file: "{rel}", line: {owner[1]})'
            # One line for one line, so that compiler errors keep the real line numbers.
            out.append(
                f"{indent}{public}var body: some View {{ designBody.modifier({tag}) }}; "
                "@ViewBuilder private var designBody: some View {"
            )
            owner = None
            continue
        out.append(line)
    return "\n".join(out)


def source_files():
    for top in INPUTS:
        for path in sorted((ROOT / top).rglob("*")):
            if path.is_file() and path.name != ".DS_Store" and "xcuserdata" not in path.parts:
                yield path


def executable():
    """The built app's binary, or None before the first build."""
    for info in PRODUCTS.glob("*.app/Contents/Info.plist"):
        with info.open("rb") as file:
            return info.parent / "MacOS" / plistlib.load(file)["CFBundleExecutable"]
    return None


def fingerprint():
    return hash(tuple((str(p), p.stat().st_mtime_ns) for p in source_files()))


def sync_sources():
    """Mirrors the sources into SRC, writing only what changed so the build stays incremental."""
    wanted = set()
    for path in source_files():
        rel = path.relative_to(ROOT).as_posix()
        data = path.read_bytes()
        if rel.endswith(".swift") and rel.startswith(("App/", "Shared/")):
            text = tag_views(data.decode(), rel)
            if rel == "Shared/WidgetViews.swift":
                text += HELPER  # in Shared so that the widget target compiles too
            if rel == "App/OffscreenSnapshots.swift":
                anchor = "        window.displayIfNeeded()\n"
                if anchor not in text:
                    raise RuntimeError(f"{rel} changed: design-preview.py can't find where to hook")
                text = text.replace(anchor, anchor + "        DesignTags.dump()\n", 1)
            data = text.encode()
        target = SRC / rel
        wanted.add(target)
        if not target.exists() or target.read_bytes() != data:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
    for top in INPUTS:
        for path in (SRC / top).rglob("*"):
            if path.is_file() and path not in wanted:
                path.unlink()


def build():
    sync_sources()
    result = subprocess.run(
        [
            "xcodebuild", "-project", str(SRC / "AgentPace.xcodeproj"), "-scheme", "AgentPace",
            "-configuration", "Debug", "-destination", "platform=macOS,arch=arm64",
            "-derivedDataPath", str(WORK / "derived"), "ONLY_ACTIVE_ARCH=YES",
            "COMPILER_INDEX_STORE_ENABLE=NO",
            # The variant scripts/dev-headless.sh builds: demo data, own storage, no badge.
            "AGENTPACE_VARIANT=headless", "AGENTPACE_BUNDLE_SUFFIX=.headless",
            "AGENTPACE_NAME_SUFFIX= Headless", "AGENTPACE_PRODUCT_SUFFIX= Headless", "CODE_SIGN_IDENTITY=-", "DEVELOPMENT_TEAM=",
            "CODE_SIGNING_REQUIRED=NO", "build",
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        errors = sorted({l for l in result.stdout.split("\n") if re.search(r":\d+:\d+: error:", l)})
        # Name the real files, not their tagged copies.
        message = "\n".join(errors[:12]) or result.stdout[-2000:]
        raise RuntimeError(message.replace(str(SRC) + "/", ""))


class State:
    def __init__(self):
        self.lock = threading.Lock()
        self.rendering = threading.Lock()
        self.build = 0
        self.seen = None
        self.busy = True
        self.error = ""
        self.cache = {}

    def watch(self):
        while True:
            try:
                now = fingerprint()
            except OSError:
                now = self.seen  # a file vanished mid-save; look again
            if now != self.seen:
                with self.lock:
                    self.busy, self.seen = True, now
                started = time.time()
                print("design-preview: building…", flush=True)
                try:
                    with self.rendering:
                        build()
                        self.cache.clear()
                    error = ""
                    print(f"design-preview: built in {time.time() - started:.0f}s", flush=True)
                except (RuntimeError, OSError, UnicodeError) as failure:
                    error = str(failure)
                    print(f"design-preview: build failed\n{error}", file=sys.stderr, flush=True)
                with self.lock:
                    self.build, self.busy, self.error = self.build + 1, False, error
            time.sleep(1)

    def snapshot(self):
        with self.lock:
            stale = self.seen is None or self.busy
            return {"build": self.build, "busy": stale, "error": self.error}

    def render(self, surface, theme):
        with self.rendering:
            key = (surface, theme)
            if key not in self.cache:
                WORK.mkdir(parents=True, exist_ok=True)
                png, dump = WORK / "shot.png", WORK / "views.json"
                png.unlink(missing_ok=True)
                dump.unlink(missing_ok=True)
                subprocess.run(
                    [str(executable()), "--export-snapshot", surface, str(png), f"--{theme}"],
                    env={**os.environ, "VIEW_DUMP": str(dump)},
                    check=True, capture_output=True, timeout=60,
                )
                image = png.read_bytes()
                width, height = struct.unpack(">II", image[16:24])
                texts = read_text(png, width / 2, height / 2)
                self.cache[key] = (image, width / 2, height / 2, json.loads(dump.read_text()), texts)
            return self.cache[key]


# Icons read as stray characters before a label.
ICON = re.compile(r"^(?:[•·↗↘›>]|[7y](?= [A-Z]))\s+")


def read_text(png, width, height):
    """The picture's lines of text, in points; none if the reader can't be built or run."""
    reader, source = WORK / "design-ocr", ROOT / "Scripts/design-ocr.swift"
    try:
        if not reader.exists() or reader.stat().st_mtime < source.stat().st_mtime:
            subprocess.run(["swiftc", "-O", str(source), "-o", str(reader)], check=True, capture_output=True)
        out = subprocess.run([str(reader), str(png)], check=True, capture_output=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError) as failure:
        print(f"design-preview: can't read the picture's text: {failure}", file=sys.stderr, flush=True)
        return []
    return [
        {"text": ICON.sub("", l["text"]), "x": l["x"] * width, "y": l["y"] * height, "w": l["w"] * width, "h": l["h"] * height}
        for l in json.loads(out)
    ]


def written_at(text, box):
    """Where `text` is a string literal: in the view's own struct, or else in only one place."""
    literal = f'"{text}"'
    if box:
        lines = (ROOT / box["file"]).read_text().split("\n")
        for number in range(box["line"], len(lines) + 1):
            line = lines[number - 1]
            if number > box["line"] and VIEW_STRUCT.match(line):
                break
            if literal in line:
                return box["file"], number
    found = [
        (path.relative_to(ROOT).as_posix(), number)
        for top in ("App", "Shared")
        for path in (ROOT / top).rglob("*.swift")
        for number, line in enumerate(path.read_text().split("\n"), 1)
        if literal in line
    ]
    if len(found) == 1:
        return found[0]
    return (box["file"], box["line"]) if box else None


def kebab(name):
    return re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", "-", name).lower()


def elements(boxes, texts, width, height, surface):
    """Nests boxes by containment, so the smallest view under the pointer is the one picked."""
    clipped = []
    for box in boxes:
        x, y = max(box["x"], 0), max(box["y"], 0)
        w = min(box["x"] + box["w"], width) - x
        h = min(box["y"] + box["h"], height) - y
        if w >= 2 and h >= 2:
            clipped.append({**box, "x": x, "y": y, "w": w, "h": h, "children": []})
    clipped.sort(key=lambda b: (-b["w"] * b["h"], b["file"], b["line"]))
    root = {"x": 0, "y": 0, "w": width, "h": height, "children": []}
    for box in clipped:
        parent = root
        while True:
            inside = next(
                (
                    c for c in reversed(parent["children"])
                    if c["x"] - 0.5 <= box["x"] and c["y"] - 0.5 <= box["y"]
                    and box["x"] + box["w"] <= c["x"] + c["w"] + 0.5
                    and box["y"] + box["h"] <= c["y"] + c["h"] + 0.5
                ),
                None,
            )
            if inside is None:
                break
            parent = inside
        parent["children"].append(box)

    def innermost(node, x, y):
        for child in reversed(node["children"]):
            if "text" not in child and child["x"] <= x <= child["x"] + child["w"] and child["y"] <= y <= child["y"] + child["h"]:
                return innermost(child, x, y)
        return node

    links = {**LINKS, **(SETTINGS_LINKS if surface.startswith("settings") else {})}
    for line in texts:
        owner = innermost(root, line["x"] + line["w"] / 2, line["y"] + line["h"] / 2)
        owner["children"].append({**line, "children": []})

    def position(box, parent):
        return (
            f"left:{(box['x'] - parent['x']) / parent['w'] * 100:.3f}%;"
            f"top:{(box['y'] - parent['y']) / parent['h'] * 100:.3f}%;"
            f"width:{box['w'] / parent['w'] * 100:.3f}%;"
            f"height:{box['h'] / parent['h'] * 100:.3f}%"
        )

    def source_attributes(file, line):
        return (
            f'data-source="{file}:{line}" data-astro-source-file="{html.escape(str(ROOT / file))}" '
            f'data-astro-source-loc="{line}:1"'
        )

    def markup(box, parent):
        if "text" in box:
            at = written_at(box["text"], parent if "file" in parent else None)
            target = links.get(box["text"].rstrip(" >"))
            go = f' data-go="/{target}"' if target else ""
            size = box["h"] * 0.8 / width * 100
            return (
                f'<text-line {source_attributes(*at) if at else ""}{go} '
                f'style="{position(box, parent)};font-size:{size:.3f}cqw">{html.escape(box["text"])}</text-line>'
            )
        # Custom tags name the view in the picking label. The data-astro-* attributes are
        # the source attributes Gui reads for elements React didn't render.
        tag = kebab(box["name"])
        if "-" not in tag:
            tag += "-view"  # a custom element's name needs a hyphen
        inner = "".join(markup(child, box) for child in box["children"])
        return (
            f'<{tag} data-swiftui-view="{box["name"]}" {source_attributes(box["file"], box["line"])} '
            f'style="{position(box, parent)}">{inner}</{tag}>'
        )

    return "".join(markup(child, root) for child in root["children"])


PAGE = """<!doctype html><meta charset="utf-8"><title>AgentPace {surface}</title>
<style>
 body {{ margin: 0; padding: 12px; background: {background}; color: #888; font: 12px system-ui; }}
 nav {{ display: flex; flex-wrap: wrap; gap: 10px; margin-bottom: 10px; }}
 nav a {{ color: inherit; text-decoration: none; }} nav a[aria-current] {{ color: #3b82f6; }}
 #stage {{ container-type: inline-size; position: relative; width: 100%; max-width: {width}px; margin: 0 auto; }}
 #stage img {{ display: block; width: 100%; }}
 #stage *:not(img) {{ display: block; position: absolute; box-sizing: border-box; }}
 #stage text-line {{ color: transparent; white-space: nowrap; line-height: 1.2; }}
 #stage text-line[contenteditable] {{ color: #fff; background: #000e; outline: 1px solid #3b82f6; }}
 #stage [data-go] {{ cursor: pointer; }}
 pre {{ color: #ef4444; white-space: pre-wrap; }}
</style>
<!-- A rendered picture of the SwiftUI app. Each element over it is one SwiftUI view:
     data-source is the Swift file and the line of its struct. A text-line is a line of text
     read off the picture, at its string literal when that can be found. Edit the Swift source; the
     page rebuilds and reloads by itself. Wait for #rebuilding to go before checking. -->
<nav>{links}</nav>
<pre id="status"></pre>
<div id="stage">{stage}</div>
<script>
 const build = {build}, status = document.getElementById('status')
 let failed = ''
 document.addEventListener('click', (event) => {{
   const link = event.target.closest('[data-go]')
   if (link) location.href = link.dataset.go + location.search
 }})
 setInterval(async () => {{
   const now = await (await fetch('/state')).json()
   if (now.build !== build && !now.busy) return location.reload()
   status.innerHTML = ''
   if (now.busy) status.append(Object.assign(document.createElement('span'),
     {{ id: 'rebuilding', textContent: 'Rebuilding…' }}))
   else if (now.error) {{
     status.textContent = 'Build failed; showing the last picture.\\n' + now.error
     if (failed !== now.error) console.error(failed = now.error)
   }}
 }}, 700)
</script>"""


def handler(state):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, status, kind, body):
            self.send_response(status)
            self.send_header("Content-Type", kind)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
            if host not in ("localhost", "127.0.0.1"):
                return self.reply(403, "text/plain", b"local only")
            url = urlsplit(self.path)
            query = parse_qs(url.query)
            theme = "light" if query.get("theme") == ["light"] else "dark"
            if url.path == "/state":
                return self.reply(200, "application/json", json.dumps(state.snapshot()).encode())
            name = url.path.strip("/") or "studio"
            picture = name.endswith(".png")
            surface = name.removesuffix(".png").replace("/", ":")
            if surface not in SURFACES:
                return self.reply(404, "text/plain", b"no such screen")
            now = state.snapshot()
            try:
                if executable() is None or now["build"] == 0:
                    raise RuntimeError("first build still running")
                image, width, height, boxes, texts = state.render(surface, theme)
            except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as failure:
                if picture:
                    return self.reply(503, "text/plain", str(failure).encode())
                image, width, height, boxes, texts = None, 1210, 820, [], []
            if picture:
                return self.reply(200, "image/png", image)
            suffix = "?theme=light" if theme == "light" else ""
            links = "".join(
                f'<a href="/{s.replace(":", "/")}{suffix}"'
                f'{" aria-current=page" if s == surface else ""}>{s}</a>'
                for s in SURFACES
            )
            other = "dark" if theme == "light" else "light"
            links += f'<a href="{url.path}{"?theme=light" if other == "light" else ""}">{other}</a>'
            stage = "Building…"
            if image:
                source = f"/{surface.replace(':', '/')}.png?theme={theme}&build={now['build']}"
                stage = (
                    f'<img src="{source}" alt="AgentPace {surface}">'
                    f"{elements(boxes, texts, width, height, surface)}"
                )
            page = PAGE.format(
                surface=surface, width=int(width), links=links, stage=stage,
                background="#f2f2f4" if theme == "light" else "#111113",
                # A page with no picture reloads as soon as the build is done.
                build=now["build"] if image else -1,
            )
            self.reply(200, "text/html; charset=utf-8", page.encode())

    return Handler


def main():
    state = State()
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler(state))
    threading.Thread(target=state.watch, daemon=True).start()
    print(f"design-preview: http://localhost:{server.server_address[1]}/", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
