#!/usr/bin/env python3
"""Build a static, local source-picking preview of the all-accounts widgets."""

import argparse
import base64
import hashlib
import html
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "Scripts"
WORK = ROOT / "build" / "widget-design"
MODEL = ROOT / "Shared" / "SnapshotModel.swift"
VIEWS = ROOT / "Shared" / "WidgetViews.swift"
STATES = ("everyday", "old-readings", "many-accounts", "empty")
THEMES = ("dark", "light")
IDENTIFIER = re.compile(r"[a-z0-9-]{1,40}")

VIEW_STRUCT = re.compile(
    r"\s*(?:private |fileprivate |public )?struct (\w+)(?:<[^>]*>)?\s*:\s*[^{]*\bView\b"
)
VIEW_BODY = re.compile(r"(\s*)(public )?var body: some View \{\s*$")

# Added to the copy only. Frames are in the window's coordinates, in points.
HELPER = """
@MainActor enum DesignTags {
    static var boxes: [String: [String: Any]] = [:]
    static func record(_ name: String, _ file: String, _ line: Int, _ f: CGRect) {
        guard !f.isEmpty, !f.isInfinite else { return }
        boxes["\\(file):\\(line):\\(Int(f.minX)):\\(Int(f.minY))"] = [
            "name": name, "file": file, "line": line,
            "x": f.minX, "y": f.minY, "w": f.width, "h": f.height,
        ]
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


VIEW_FUNC = re.compile(r"(\s*)((?:private |fileprivate )?)func (\w+)\((.*)\) -> some View \{\s*$")

HELPER += """
/// The version of a set the page asks for; "original" unless told otherwise.
enum DesignVariant {
    private static let arguments = CommandLine.arguments
    // One main-thread render per process.
    private(set) static var sets: Set<String> = []

    static subscript(_ set: String) -> String {
        sets.insert(set)
        return arguments[5] == set ? arguments[6] : "original"
    }
}
"""


def tag_functions(text, rel):
    """Tags `func name(...) -> some View {` like design-preview tags view structs."""
    out = []
    for number, line in enumerate(text.split("\n"), 1):
        found = VIEW_FUNC.match(line)
        if found and "<" not in found[4] and "=" not in found[4] and "(" not in found[4]:
            indent, access, name, parameters = found.groups()
            passed = []
            for parameter in filter(None, parameters.split(", ")):
                words = parameter.split(":")[0].split()
                passed.append(words[-1] if words[0] == "_" else f"{words[0]}: {words[-1]}")
            tag = f'DesignTag(name: "{name}-part", file: "{rel}", line: {number})'
            builder = "@ViewBuilder " if out and out[-1].strip() == "@ViewBuilder" else ""
            out.append(
                f"{indent}{access}func {name}({parameters}) -> some View "
                f"{{ design_{name}({', '.join(passed)}).modifier({tag}) }}; "
                f"{builder}{access}func design_{name}({parameters}) -> some View {{"
            )
        else:
            out.append(line)
    return "\n".join(out)


def kebab(name):
    return re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", "-", name).lower()


def elements(boxes, texts, width, height, source):
    """Nests boxes by containment, so the smallest view under the pointer is the one picked."""
    clipped = []
    for box in boxes:
        x, y = max(box["x"], 0), max(box["y"], 0)
        w = min(box["x"] + box["w"], width) - x
        h = min(box["y"] + box["h"], height) - y
        if w >= 2 and h >= 2:
            clipped.append({**box, "x": x, "y": y, "w": w, "h": h, "children": []})
    clipped.sort(key=lambda b: (-b["w"] * b["h"], b["file"], b["line"], b["y"], b["x"]))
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
            literal = f'"{box["text"]}"'
            matches = [number for number, line in enumerate(source, 1) if literal in line]
            if len(matches) == 1:
                attrs = source_attributes("Shared/WidgetViews.swift", matches[0])
            elif "file" in parent:
                attrs = source_attributes(parent["file"], parent["line"])
            else:
                attrs = ""
            size = box["h"] * 0.8 / width * 100
            return (
                f'<text-line {attrs} '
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


# Keep compiler arguments and renderer inputs separate from anything in the generated page.
def run(command, phase, scratch, timeout=60):
    with subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
        env={**os.environ, "TZ": "UTC", "LANG": "en_US.UTF-8"},
    ) as process:
        try:
            stdout, stderr = process.communicate(timeout=timeout)
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            # swiftc launches a compiler child. End the whole job before the scratch files go away.
            os.killpg(process.pid, signal.SIGKILL)
            process.communicate()
            if isinstance(error, KeyboardInterrupt):
                raise
            raise RuntimeError(f"{phase} took longer than {timeout} seconds") from error
    if process.returncode:
        detail = stderr.decode(errors="replace").replace(str(scratch / VIEWS.name), str(VIEWS))
        raise RuntimeError(f"{phase} failed\n{detail.strip() or f'exit status {process.returncode}'}")
    return stdout


def generate(scratch, variant_set, variants):
    source = VIEWS.read_text()
    copy = scratch / VIEWS.name
    copy.write_text(tag_functions(tag_views(source, "Shared/WidgetViews.swift"), "Shared/WidgetViews.swift") + HELPER)

    draw = scratch / "draw"
    ocr = scratch / "ocr"
    compiler = ["xcrun", "swiftc", "-module-cache-path", str(WORK / "modules")]
    run([
        *compiler, "-parse-as-library", "-swift-version", "5", "-Onone", "-wmo", "-o", str(draw),
        str(HERE / "widget-design.swift"), str(MODEL), str(copy),
    ], "Widget compilation", scratch, timeout=240)
    run([*compiler, "-O", "-o", str(ocr), str(HERE / "design-ocr.swift")], "OCR compilation", scratch, timeout=240)

    png, dump = scratch / "shot.png", scratch / "views.json"
    templates, sets = [], set()
    for state in STATES:
        for theme in THEMES:
            for variant in variants:
                phase = f"{state}, {theme}, {variant}"
                run([str(draw), state, theme, str(png), str(dump), variant_set, variant], f"Render of {phase}", scratch)
                info = json.loads(dump.read_bytes())
                width, height = info["width"], info["height"]
                sets.update(info["sets"])
                lines = json.loads(run([str(ocr), str(png)], f"OCR of {phase}", scratch))
                for line in lines:
                    for key, scale in (("x", width), ("y", height), ("w", width), ("h", height)):
                        line[key] *= scale
                picks = elements(info["boxes"], lines, width, height, source.splitlines())
                picture = base64.b64encode(png.read_bytes()).decode("ascii")
                templates.append(
                    f'<template id="{state}.{theme}.{variant}">'
                    f'<img width="{width}" height="{height}" alt="Synthetic all-accounts widgets" '
                    f'src="data:image/png;base64,{picture}">{picks}</template>'
                )
    if variant_set not in sets:
        raise RuntimeError(f'No rendered view reads DesignVariant["{variant_set}"]')
    return "\n".join(templates)


def options(values):
    return "".join(f'<option value="{value}">{value.replace("-", " ").capitalize()}</option>' for value in values)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=WORK / "index.html")
    parser.add_argument("--variant-set", default="headers")
    parser.add_argument("--variant", action="append", default=[], help="Additional rendered variant name")
    args = parser.parse_args()
    variants = args.variant or (["hidden"] if args.variant_set == "headers" else [])
    names = [args.variant_set, *variants]
    if not all(IDENTIFIER.fullmatch(name) for name in names):
        parser.error("Variant and set names must be 1–40 lowercase letters, digits or hyphens.")
    if len(variants) > 4 or len(set(variants)) != len(variants) or "original" in variants:
        parser.error("Use up to four distinct variant names. The original is included automatically.")
    if args.variant_set != "headers" and not variants:
        parser.error("Give at least one --variant for a custom set.")
    variants = ["original", *variants]

    try:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        WORK.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="render-", dir=WORK) as tmp:
            stages = generate(Path(tmp), args.variant_set, variants)
        page = (HERE / "widget-design.html").read_text()
        script = page.split("<script>\n", 1)[1].split("</script>", 1)[0]
        digest = base64.b64encode(hashlib.sha256(("\n" + script).encode()).digest()).decode()
        values = {
            "HASH": digest,
            "STATE_OPTIONS": options(STATES),
            "THEME_OPTIONS": options(THEMES),
            "VARIANT_OPTIONS": options(variants),
            "VARIANT_SET": args.variant_set,
            "STAGES": stages,
        }
        page = re.sub(r"%([A-Z_]+)%", lambda match: values[match[1]], page)
        # Leave the last successful preview intact if a build or capture fails.
        with tempfile.TemporaryDirectory(prefix="preview-", dir=args.out.parent) as tmp:
            pending = Path(tmp) / "index.html"
            pending.write_text(page)
            pending.replace(args.out)
    except (OSError, RuntimeError, ValueError) as error:
        parser.exit(1, f"widget-design: {error}\n")
    print(args.out.resolve())


if __name__ == "__main__":
    main()
