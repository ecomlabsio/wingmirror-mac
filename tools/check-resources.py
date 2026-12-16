#!/usr/bin/env python3
"""Cheap offline checks for shipped panel resources and shell scripts."""
from html.parser import HTMLParser
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Sources" / "WingmirrorPanel" / "Resources"


class Scripts(HTMLParser):
    def __init__(self):
        super().__init__()
        self.inside = False
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        if tag == "script" and "src" not in dict(attrs):
            self.inside = True
            self.scripts.append("")

    def handle_data(self, data):
        if self.inside:
            self.scripts[-1] += data

    def handle_endtag(self, tag):
        if tag == "script":
            self.inside = False


def check():
    manifests = list(RESOURCES.glob("widgets/*/manifest.json"))
    for path in manifests:
        manifest = json.loads(path.read_text(encoding="utf-8"))
        if manifest.get("id", path.parent.name) != path.parent.name:
            raise ValueError(f"Widget ID does not match the folder in {path}")
        if not (path.parent / "index.html").is_file():
            raise ValueError(f"Missing page for {path}")
    programs = list(RESOURCES.rglob("*.js")) + list((ROOT / "site").rglob("*.js"))
    for path in programs:
        subprocess.run(["node", "--check", path], check=True)
    inline = 0
    for page in RESOURCES.rglob("*.html"):
        parser = Scripts()
        parser.feed(page.read_text(encoding="utf-8"))
        parser.close()
        for source in parser.scripts:
            result = subprocess.run(["node", "--check"], input=source, text=True)
            if result.returncode:
                raise ValueError(f"Invalid inline script in {page}")
            inline += 1
    scripts = [p for folder in ("Sources", "tools") for p in (ROOT / folder).rglob("*.sh")]
    for path in scripts:
        subprocess.run(["sh", "-n", path], check=True)
    print(f"Checked {len(manifests)} manifests, {len(programs) + inline} JavaScript programs and {len(scripts)} shell scripts.")


if __name__ == "__main__":
    check()
