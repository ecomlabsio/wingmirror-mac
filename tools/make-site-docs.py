#!/usr/bin/env python3
# make-site-docs: writes the website's docs pages, site/docs, from the manual and three files in docs.
#
#   tools/make-site-docs.py           writes site/docs and site/sitemap.xml
#   tools/make-site-docs.py --check   writes nothing, and fails if site/docs is not what it would write
#
# The manual is cut at its second-level headings into the pages listed under PAGES below, in the
# MANUAL's own order and with every word kept; only its Contents list is left out, since the
# list of pages stands in for it. docs/widget-authoring.md, docs/integrations.md and
# docs/ROADMAP.md are a page each. A link from one of these files to another, or to a heading in
# one, becomes a link to the page it is now on. Unpublished files keep their labels as plain text.
# The licence comes from the repository itself. Pictures are copied to site/docs/images, unless site/images already
# has the very same picture, under whatever name.
#
# The Markdown read here is the part of it these four files use, and no more. Anything else
# (a reference link, a raw tag, an emphasis that does not close, a table row with a cell too
# many) stops the run with the file and the line, so that nothing is ever written out wrong.
#
# Every run, with or without --check, also proves three things about what it made: that the
# words of each page are the words of its source, in order; that the HTML is well formed; and
# that every relative link, picture and #anchor leads somewhere.
#
# The same input gives the same bytes. Everything under site/docs is written by this script and
# anything there it did not write is removed: the stylesheet is tools/site-docs.css, copied.
# Python 3 and its standard library only.

import html
import json
import os
import re
import struct
import sys
from html.parser import HTMLParser

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(ROOT, "site")
OUT = os.path.join(SITE, "docs")
STYLES = os.path.join(ROOT, "tools", "site-docs.css")

ADDRESS = "https://wingmirror.app"
SITEMAP = os.path.join(SITE, "sitemap.xml")
MANUAL = "docs/manual.md"

# The pages, in the order they are listed and read. A page made from the manual names the
# headings it takes: the manual's title stands for everything above its first section, and each
# of the others is a second-level heading. A page of one section takes that heading as its own;
# a page of several is given a title here. Every section of the manual must be on exactly one
# page or in LEFT_OUT, and a run fails if one is not.

LEFT_OUT = {MANUAL: ["Contents"]}

PAGES = [
    ("Start", [
        dict(slug="overview", label="Overview", source=MANUAL,
             sections=["Wingmirror", "Quick start", "What it does"],
             about="See how to review Claude Code and Codex requests by touch on the Corsair Xeneon Edge or with a mouse or trackpad in a Mac window."),
        dict(slug="install", label="Install and set up", title="Install and set up", source=MANUAL,
             sections=["Requirements", "Install"],
             about="Install Wingmirror on your Mac, try a sample request and connect your first coding tool."),
    ]),
    ("Agents", [
        dict(slug="claude-code", label="Claude Code", source=MANUAL,
             sections=["Connecting Claude Code"],
             about="What connecting adds to Claude Code's settings file, and how to update the connection or take it out."),
        dict(slug="codex", label="Codex", source=MANUAL,
             sections=["Connecting Codex"],
             about="Connecting, trusting the hooks in Codex, what a Codex card shows, updating and disconnecting."),
        dict(slug="github-copilot", label="GitHub Copilot", source=MANUAL,
             sections=["Connecting GitHub Copilot"],
             about="What is written, what a Copilot card shows, updating and disconnecting."),
        dict(slug="cursor", label="Cursor", source=MANUAL,
             sections=["Connecting Cursor"],
             about="What is written, what a Cursor card shows, updating and disconnecting."),
        dict(slug="grok-build", label="Grok Build preview", source="docs/grok-build.md",
             about="Connect and disconnect the local Grok Build terminal client. Which events reach the panel."),
        dict(slug="assistant-progress", label="Assistant updates", source="docs/assistant-progress.md",
             about="Set up optional local task updates from Dot and Grok Bot and add shortcuts, including Claude Duet."),
        dict(slug="other-agents", label="Other agents", source=MANUAL,
             sections=["Other agents"],
             about="The HTTP addresses for sessions, permission requests, cards and questions, and the MCP server for agents that call tools."),
    ]),
    ("The panel", [
        dict(slug="arranging-the-panel", label="Arranging the panel", source=MANUAL,
             sections=["Arranging the panel"],
             about="The settings area, the built-in widgets, Look, Display and Pages, your logo, your own agent icons, and moving a layout to another Mac."),
        dict(slug="action-grid", label="The action grid", source=MANUAL,
             sections=["The action grid"],
             about="A set of buttons you define in a file on the Mac. Each opens a file, folder, app or web address, runs a shortcut from the Shortcuts app, or runs a command."),
        dict(slug="pull-requests", label="Pull requests in the Git widget", source=MANUAL,
             sections=["Pull requests in the Git widget"],
             about="See local changes in active Claude Code repositories. Turn on optional GitHub checks to include pull requests."),
        dict(slug="shopify", label="Shopify", source=MANUAL,
             sections=["Shopify"],
             about="A store's sales on the panel: what the widget shows, connecting a store with a token or with an app's client ID and secret, what is read and what is not, and how often it asks."),
        dict(slug="panel-control", label="Panel control and rules", source=MANUAL,
             sections=["Panel control and rules"],
             about="Brightness, blank, sleep and wake, the two rules that dim and wake the panel, and sleeping on a schedule or after idle time."),
        dict(slug="approving", label="Approving and answering", source=MANUAL,
             sections=["Approving and answering"],
             about="Review an edit, approve or deny a request, and see how optional questions via HTTP or MCP work. Learn what happens if you leave a request unanswered."),
    ]),
    ("The app", [
        dict(slug="menu", label="The menu", source=MANUAL,
             sections=["The menu"],
             about="The lines of the menu, and the dot beside the icon that says when you are needed."),
        dict(slug="diagnostics", label="Diagnostics", source=MANUAL,
             sections=["Diagnostics"],
             about="A record of what each touch and each tap came to, off unless you switch it on."),
        dict(slug="files", label="Files, updating and removing", source=MANUAL,
             sections=["Files, updating and removing"],
             about="Where the app keeps its files, updating it, and removing it."),
        dict(slug="privacy", label="Privacy and security", source=MANUAL,
             sections=["Privacy and security"],
             about="It listens on 127.0.0.1 only. What goes out, what it reads, what it keeps, and what can answer a request."),
    ]),
    ("Going further", [
        dict(slug="own-widgets", label="Writing your own widgets", source=MANUAL,
             sections=["Writing your own widgets"],
             about="A widget is a folder with two files. Starting one from a terminal, and changing it to count the sessions waiting for you."),
        dict(slug="building", label="Building from source", source=MANUAL,
             sections=["Building from source"],
             about="Building and running it, the live port, pictures and checks without a screen, environment variables, the command line, tests, the source layout and making a release."),
    ]),
    ("Help and status", [
        dict(slug="troubleshooting", label="Troubleshooting", source=MANUAL,
             sections=["Troubleshooting"],
             about="Touch, sessions that are missing or incomplete, approvals, the Terminal button, the panel, starting and updating, and Shopify."),
        dict(slug="status", label="Status and known limits", source=MANUAL,
             sections=["Status and known limits"],
             about="Common issues, workarounds and what we’ve tested on real hardware."),
        dict(slug="licence", label="Licence", source=MANUAL,
             sections=["Licence"],
             about="MIT. The fonts and their licence, and who the project is not affiliated with."),
    ]),
    ("Guides", [
        dict(slug="widget-authoring", label="Writing a widget", source="docs/widget-authoring.md",
             about="The manifest, the SDK, themes, topics, actions and two worked examples."),
        dict(slug="integrations", label="Connecting coding agents", source="docs/integrations.md",
             about="Which route to choose for each agent, a bridge script, and how much of it has been tried."),
        dict(slug="roadmap", label="Roadmap", source="docs/ROADMAP.md",
             about="Performance work, experimental integrations and plans for other touchscreens."),
    ]),
]

INDEX_TITLE = "Docs"
INDEX_LEDE = "Review Claude Code and Codex requests without switching windows. Wingmirror is designed for touch on the Corsair Xeneon Edge. You can also use a mouse or trackpad in a Mac window."
SHORTCUTS = [
    ("Start here", "overview", "quick-start"),
    ("Install the app", "install", "from-a-release"),
    ("Find a missing session", "troubleshooting", "sessions-that-are-missing-or-incomplete"),
    ("Connect Shopify", "shopify", "connecting-a-store"),
    ("Update Wingmirror", "files", "updating"),
]
INDEX_ABOUT = ("Install Wingmirror on your Mac, connect Claude Code or Codex, "
               "set up the optional Corsair Xeneon Edge for touch and troubleshoot missing sessions.")


class Stop(Exception):
    pass


def fail(source, line, message):
    where = source if line is None else "%s:%s" % (source, line)
    raise Stop("%s: %s" % (where, message))


def esc(text):
    return html.escape(text, quote=False)


def attr(text):
    return html.escape(text, quote=True)


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8", newline="") as f:
        text = f.read()
    if "\r" in text:
        fail(path, None, "has carriage returns; expected lines ending in a newline alone")
    return text


# ---- Markdown: blocks ----------------------------------------------------------------------------
#
# A block is a tuple whose first item is its kind:
#   ("heading", line, level, text)        ("para", line, text)
#   ("code", line, language, text)        ("figure", line, alt, target)
#   ("list", line, ordered, start, loose, items)   each item a list of blocks
#   ("table", line, aligns, head, rows)   ("quote", line, blocks)        ("rule", line)

FENCE = re.compile(r"^```([A-Za-z0-9]*)$")
HEADING = re.compile(r"^(#{1,6}) (\S.*?)\s*$")
MARKER = re.compile(r"^(-|\d+\.) (\S.*)$")
RULE = re.compile(r"^(-{3,}|\*{3,}|_{3,})$")
IMAGE = re.compile(r"^!\[([^\]]*)\]\(([^()\s]+)\)$")
DIVIDER = re.compile(r"^:?-{3,}:?$")


def starts_block(text):
    return bool(FENCE.match(text) or HEADING.match(text) or MARKER.match(text) or RULE.match(text)
                or text.startswith(("|", ">", "#", "```", "~~~")))


def parse_blocks(source, lines):
    """lines is a list of (number, text), already brought to the left edge."""
    blocks = []
    i = 0
    while i < len(lines):
        number, text = lines[i]
        if not text.strip():
            if text:
                fail(source, number, "a line of spaces alone")
            i += 1
            continue
        if text != text.rstrip():
            fail(source, number, "spaces at the end of the line (a forced line break is not understood)")
        if "\t" in text and not FENCE.match(text):
            fail(source, number, "a tab outside a code block")

        fence = FENCE.match(text)
        if fence:
            body = []
            i += 1
            while i < len(lines) and lines[i][1] != "```":
                body.append(lines[i][1])
                i += 1
            if i == len(lines):
                fail(source, number, "a code block that is never closed")
            blocks.append(("code", number, fence.group(1), "\n".join(body)))
            i += 1
            continue
        if text.startswith(("```", "~~~")):
            fail(source, number, "a code fence of a kind not understood: %r" % text)

        if text.startswith("#"):
            heading = HEADING.match(text)
            if not heading or heading.group(2).endswith("#"):
                fail(source, number, "a heading of a kind not understood: %r" % text)
            blocks.append(("heading", number, len(heading.group(1)), heading.group(2)))
            i += 1
            continue

        if RULE.match(text):
            blocks.append(("rule", number))
            i += 1
            continue

        if text.startswith("|"):
            rows = []
            while i < len(lines) and lines[i][1].startswith("|"):
                rows.append(lines[i])
                i += 1
            blocks.append(parse_table(source, rows))
            continue

        if text.startswith(">"):
            inner = []
            while i < len(lines) and lines[i][1].startswith(">"):
                n, t = lines[i]
                if t == ">":
                    inner.append((n, ""))
                elif t.startswith("> "):
                    inner.append((n, t[2:]))
                else:
                    fail(source, n, "a quoted line without a space after its >")
                i += 1
            blocks.append(("quote", number, parse_blocks(source, inner)))
            continue

        if MARKER.match(text):
            block, i = parse_list(source, lines, i)
            blocks.append(block)
            continue

        if text[0] == " ":
            fail(source, number, "an indented line that belongs to nothing above it")
        if re.match(r"^(=+|-+)$", text):
            fail(source, number, "an underline heading or a short rule; not understood")
        if re.match(r"^\[[^\]]+\]:", text):
            fail(source, number, "a reference link definition; not understood")
        if re.match(r"^\s*<[A-Za-z/!]", text) and not re.match(r"^<https?://", text):
            fail(source, number, "raw HTML; not understood")

        paragraph = [text]
        i += 1
        while i < len(lines) and lines[i][1].strip() and not starts_block(lines[i][1]):
            n, t = lines[i]
            if t[0] == " " or t != t.rstrip():
                fail(source, n, "a paragraph line that starts or ends with spaces")
            if re.match(r"^(=+|-+)$", t):
                fail(source, n, "an underline heading; not understood")
            paragraph.append(t)
            i += 1
        joined = "\n".join(paragraph)
        image = IMAGE.match(joined)
        if image:
            blocks.append(("figure", number, image.group(1), image.group(2)))
        else:
            blocks.append(("para", number, joined))
    return blocks


def parse_list(source, lines, i):
    first_number = lines[i][0]
    first = MARKER.match(lines[i][1])
    ordered = first.group(1) != "-"
    width = len(first.group(1)) + 1
    start = int(first.group(1)[:-1]) if ordered else None
    expected = start
    items = []
    loose = False
    while i < len(lines):
        number, text = lines[i]
        marker = MARKER.match(text)
        if not marker or (marker.group(1) != "-") != ordered:
            break
        if ordered:
            if int(marker.group(1)[:-1]) != expected:
                fail(source, number, "a numbered item out of order: expected %d" % expected)
            if len(marker.group(1)) + 1 != width:
                fail(source, number, "a numbered list whose numbers change width")
            expected += 1
        body = [(number, marker.group(2))]
        i += 1
        while i < len(lines):
            n, t = lines[i]
            if not t.strip():
                # A blank line stays in the item only if what follows is indented under it.
                j = i
                while j < len(lines) and not lines[j][1].strip():
                    j += 1
                if j < len(lines) and lines[j][1].startswith(" " * width):
                    body.append((n, ""))
                    i += 1
                    continue
                if j < len(lines) and MARKER.match(lines[j][1]) and \
                        (MARKER.match(lines[j][1]).group(1) != "-") == ordered:
                    loose = True
                    i = j
                break
            if t.startswith(" " * width):
                body.append((n, t[width:]))
                i += 1
                continue
            if t[0] == " ":
                fail(source, n, "a line indented by less than its list item's text")
            if MARKER.match(t) or starts_block(t):
                break
            fail(source, n, "a line that carries on a list item without being indented under it")
        items.append(parse_blocks(source, body))
    return ("list", first_number, ordered, start, loose, items), i


def split_row(source, number, text):
    if not text.endswith("|") or text.endswith("\\|"):
        fail(source, number, "a table row that does not end with |")
    cells, cell, in_code, i = [], [], False, 1
    while i < len(text):
        c = text[i]
        if c == "`":
            in_code = not in_code
            cell.append(c)
        elif c == "\\" and text[i + 1:i + 2] == "|":
            cell.append("|")
            i += 1
        elif c == "|" and not in_code:
            cells.append("".join(cell).strip())
            cell = []
        else:
            cell.append(c)
        i += 1
    if in_code or cell:
        fail(source, number, "a table row with a code span that is never closed")
    return cells


def parse_table(source, rows):
    number = rows[0][0]
    if len(rows) < 2:
        fail(source, number, "a table with no line of dashes under its heading")
    head = split_row(source, *rows[0])
    aligns = []
    for cell in split_row(source, *rows[1]):
        if not DIVIDER.match(cell):
            fail(source, rows[1][0], "the second line of a table must be dashes: %r" % cell)
        left, right = cell.startswith(":"), cell.endswith(":")
        aligns.append("center" if left and right else "right" if right else None)
    if len(aligns) != len(head):
        fail(source, rows[1][0], "the line of dashes has %d cells and the heading %d" % (len(aligns), len(head)))
    body = []
    for n, text in rows[2:]:
        cells = split_row(source, n, text)
        if len(cells) != len(head):
            fail(source, n, "a table row with %d cells under a heading of %d" % (len(cells), len(head)))
        body.append((n, cells))
    return ("table", number, aligns, head, body)


# ---- Markdown: what is inside a line -------------------------------------------------------------

ENTITY = re.compile(r"&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]*);")
AUTOLINK = re.compile(r"<(https?://[^<>\s]+)>")


def code_end(source, line, text, i):
    """text[i] is a backtick; returns the index of the one that closes the span."""
    if text.startswith("``", i):
        fail(source, line, "a code span opened with more than one backtick")
    end = text.find("`", i + 1)
    if end < 0:
        fail(source, line, "a code span that is never closed")
    if text.startswith("``", end):
        fail(source, line, "a code span closed with more than one backtick")
    return end


def closing(source, line, text, start, mark):
    """The index of the next `mark` (* or **) at or after start that is not inside a code span."""
    i = start
    while i < len(text):
        c = text[i]
        if c == "`":
            i = code_end(source, line, text, i) + 1
        elif c == "*":
            run = len(text) - len(text[i:].lstrip("*")) - i
            if run > 2:
                fail(source, line, "three or more asterisks together")
            if run == len(mark):
                return i
            if mark == "*":
                # A bold run inside an italic one: step over it whole.
                i = closing(source, line, text, i + 2, "**") + 2
            else:
                i += 1
        else:
            i += 1
    fail(source, line, "an emphasis opened with %s that is never closed" % mark)


def closing_bracket(source, line, text, start):
    depth, i = 0, start
    while i < len(text):
        c = text[i]
        if c == "`":
            i = code_end(source, line, text, i)
        elif c == "[":
            depth += 1
        elif c == "]":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def render_inline(source, line, text, link):
    """Markdown inside a line, as HTML. `link` turns a link's target into an href."""
    out = []
    i = 0
    while i < len(text):
        c = text[i]
        if c == "`":
            end = code_end(source, line, text, i)
            out.append("<code>%s</code>" % esc(text[i + 1:end]))
            i = end + 1
        elif c == "*":
            mark = "**" if text.startswith("**", i) else "*"
            if text.startswith("***", i):
                fail(source, line, "three or more asterisks together")
            after = text[i + len(mark):i + len(mark) + 1]
            if not after or after.isspace():
                fail(source, line, "an asterisk that opens nothing")
            end = closing(source, line, text, i + len(mark), mark)
            if text[end - 1].isspace():
                fail(source, line, "an emphasis that closes after a space")
            inner = render_inline(source, line, text[i + len(mark):end], link)
            out.append("<strong>%s</strong>" % inner if mark == "**" else "<em>%s</em>" % inner)
            i = end + len(mark)
        elif c == "!" and text.startswith("![", i):
            fail(source, line, "a picture inside a line of text; pictures stand in a paragraph of their own")
        elif c == "[":
            end = closing_bracket(source, line, text, i)
            following = text[end + 1:end + 2] if end >= 0 else ""
            if end >= 0 and following == "(":
                close = text.find(")", end + 2)
                target = text[end + 2:close] if close >= 0 else ""
                if close < 0 or not target or re.search(r"[\s()<>\"]", target):
                    fail(source, line, "a link whose target is not understood: %r" % text[i:i + 60])
                label = text[i + 1:end]
                if "[" in re.sub(r"`[^`]*`", "", label):
                    fail(source, line, "a link inside a link")
                href = link(target, line)
                words = render_inline(source, line, label, link)
                out.append('<a href="%s">%s</a>' % (attr(href), words) if href else words)
                i = close + 1
            elif end >= 0 and following in ("[", ":"):
                fail(source, line, "a reference link; not understood")
            else:
                out.append("[")
                i += 1
        elif c == "<":
            auto = AUTOLINK.match(text, i)
            if not auto:
                fail(source, line, "a < outside code that is not a web address in angle brackets")
            out.append('<a href="%s">%s</a>' % (attr("/" if auto.group(1) == ADDRESS + "/" else auto.group(1)),
                                                esc(auto.group(1))))
            i = auto.end()
        elif c == "&":
            entity = ENTITY.match(text, i)
            if entity:
                decoded = html.unescape(entity.group(0))
                if decoded == entity.group(0):
                    fail(source, line, "an entity that is not known: %s" % entity.group(0))
                out.append(esc(decoded))
                i = entity.end()
            else:
                out.append("&amp;")
                i += 1
        elif c == "\\":
            fail(source, line, "a backslash outside code")
        elif c == "~" and text.startswith("~~", i):
            fail(source, line, "struck-through text; not understood")
        elif c == "_":
            before = text[i - 1] if i else " "
            after = text[i + 1:i + 2]
            if not before.isalnum() and after and not after.isspace() and \
                    re.match(r"_[^_]*[^_\s]_(?![A-Za-z0-9])", text[i:]):
                fail(source, line, "emphasis written with underscores; not understood")
            out.append("_")
            i += 1
        elif c == "\n":
            out.append("\n")
            i += 1
        else:
            out.append(esc(c))
            i += 1
    return "".join(out)


def plain(source, line, text):
    """The words of a line with its Markdown taken off: for slugs, titles and lists of sections."""
    rendered = render_inline(source, line, text, lambda target, n: "")
    return html.unescape(re.sub(r"<[^>]+>", "", rendered))


def slugs_for(headings):
    """GitHub's anchors for a file's headings, in order: the second of a name gets -1, and so on."""
    seen, out = {}, []
    for text in headings:
        slug = re.sub(r"[^\w\- ]", "", text.strip().lower()).replace(" ", "-")
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        out.append(slug if count == 0 else "%s-%d" % (slug, count))
    return out


# ---- the sources, cut into pages -----------------------------------------------------------------

class Source:
    def __init__(self, path):
        self.path = path
        self.text = read(path)
        lines = self.text.split("\n")
        self.blocks = parse_blocks(path, [(n + 1, t) for n, t in enumerate(lines)])
        if not self.blocks or self.blocks[0][0] != "heading" or self.blocks[0][2] != 1:
            fail(path, 1, "does not begin with its title, a first-level heading")
        tops = [b for b in self.blocks if b[0] == "heading"]
        if sum(1 for b in tops if b[2] == 1) != 1:
            fail(path, None, "has more than one first-level heading")
        names = [plain(path, b[1], b[3]) for b in tops]
        self.slug_at = dict(zip((b[1] for b in tops), slugs_for(names)))  # line -> slug
        # Sections: the title with what is above the first second-level heading, then one each.
        self.sections = []
        for block in self.blocks:
            if block[0] == "heading" and block[2] <= 2:
                self.sections.append((plain(path, block[1], block[3]), [block]))
            else:
                self.sections[-1][1].append(block)


def lay_out(sources):
    """Gives every page its blocks, and says where every heading of every source has gone."""
    pages = []
    for group, entries in PAGES:
        for entry in entries:
            page = dict(entry, group=group)
            pages.append(page)
    slugs = [p["slug"] for p in pages]
    if len(set(slugs)) != len(slugs):
        fail("tools/make-site-docs.py", None, "two pages share a slug")

    where = {}  # (source path, anchor) -> (page slug, id or None for the top of the page)
    for path, source in sources.items():
        mine = [p for p in pages if p["source"] == path]
        names = [name for name, _ in source.sections]
        if len(set(names)) != len(names):
            fail(path, None, "two sections share a name")
        wanted = []
        for page in mine:
            if "sections" not in page:
                if len(mine) != 1:
                    fail(path, None, "a page takes the whole file while others take parts of it")
                page["sections"] = [n for n in names if n not in LEFT_OUT.get(path, [])]
            for name in page["sections"]:
                if name not in names:
                    fail(path, None, "page %s wants a section that is not there: %r" % (page["slug"], name))
            wanted += page["sections"]
        kept = [n for n in names if n not in LEFT_OUT.get(path, [])]
        for name in LEFT_OUT.get(path, []):
            if name not in names:
                fail(path, None, "the section to leave out is not there: %r" % name)
        if wanted != kept:
            missing = [n for n in kept if n not in wanted]
            if missing:
                line = dict((n, b[0][1]) for n, b in source.sections)[missing[0]]
                fail(path, line, "section %r is on no page; add it to PAGES in tools/make-site-docs.py" % missing[0])
            fail(path, None, "the pages do not take the sections in the file's own order, each once")

        by_name = dict(source.sections)
        for page in mine:
            blocks = []
            for name in page["sections"]:
                blocks += by_name[name]
            first = blocks[0]
            if first[2] == 1:
                page["shift"], page["own_title"] = 0, True
                if "title" in page:
                    fail(path, None, "page %s begins with the file's title and needs none of its own" % page["slug"])
            elif len(page["sections"]) == 1:
                page["shift"], page["own_title"] = 1, True
                if "title" in page:
                    fail(path, None, "page %s is one section and takes its heading; it needs no title" % page["slug"])
            else:
                page["shift"], page["own_title"] = 0, False
                if "title" not in page:
                    fail(path, None, "page %s is made of several sections and needs a title" % page["slug"])
            page["blocks"] = blocks
            if page["own_title"]:
                page["title"] = plain(path, first[1], first[3])
            for block in walk(blocks):
                if block[0] == "heading":
                    top = page["own_title"] and block is first
                    where[(path, source.slug_at[block[1]])] = (page["slug"], None if top else source.slug_at[block[1]])
    return pages, where


def walk(blocks):
    for block in blocks:
        yield block
        if block[0] == "list":
            for item in block[5]:
                yield from walk(item)
        elif block[0] == "quote":
            yield from walk(block[2])


# ---- pictures ------------------------------------------------------------------------------------

def png_size(path, source, line):
    with open(os.path.join(ROOT, path), "rb") as f:
        head = f.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        fail(source, line, "%s is not a PNG picture" % path)
    return struct.unpack(">II", head[16:24])


# ---- one page ------------------------------------------------------------------------------------

class Builder:
    def __init__(self, sources, pages, where):
        self.sources, self.pages, self.where = sources, pages, where
        self.by_source = {}
        for page in pages:
            self.by_source.setdefault(page["source"], []).append(page)
        self.files = {}  # path under site/docs -> bytes

    def href(self, here, slug, anchor=None):
        """From the page `here` (None is the list of pages) to a page, or to an id on it."""
        tail = "#" + anchor if anchor else ""
        if slug == here and tail:
            return tail
        # The host may serve directory indexes without redirecting a slashless URL.
        return "/docs/" + (slug + "/" if slug else "") + tail

    def linker(self, page):
        source = page["source"]

        def link(target, line):
            if target.startswith(ADDRESS + "/"):
                return target[len(ADDRESS):]
            if re.match(r"^(https?:|mailto:)", target):
                return target
            if re.match(r"^[A-Za-z][A-Za-z0-9+.-]*:", target):
                fail(source, line, "a link of a kind not understood: %s" % target)
            path, _, anchor = target.partition("#")
            if path:
                path = os.path.normpath(os.path.join(os.path.dirname(source), path))
                if path.startswith("..") or os.path.isabs(path):
                    fail(source, line, "a link that leaves the repository: %s" % target)
            else:
                path = source
            if path in self.sources:
                if not anchor:
                    targets = self.by_source[path]
                    return self.href(page["slug"], targets[0]["slug"] if len(targets) == 1 else None)
                if (path, anchor) not in self.where:
                    fail(source, line, "a link to a heading that is not there, or is not published: %s" % target)
                slug, ident = self.where[(path, anchor)]
                if ident is None and slug == page["slug"]:
                    return "#top"
                return self.href(page["slug"], slug, ident)
            full = os.path.join(ROOT, path)
            if not os.path.exists(full):
                fail(source, line, "a link to a file that is not there: %s" % target)
            if anchor:
                fail(source, line, "a link to a heading in a file that is not published: %s" % target)
            if path == "LICENSE":
                return self.href(page["slug"], "licence", "mit-licence")
            # Link only the files used in the assistant setup steps to their public source.
            if path in ("tools/assistant-session.sh",
                        "Sources/WingmirrorHooks/Resources/wingmirror-progress/SKILL.md",
                        "Sources/WingmirrorHooks/Resources/wingmirror-progress/scripts/progress.sh"):
                return "https://github.com/ecomlabsio/wingmirror-mac/blob/main/" + path
            # Other files outside the manual keep their labels as plain text.
            return None
        return link

    def shared_pictures(self):
        """What site/images holds, by content: a picture the landing page already has is not
        published a second time. Of two the same, the first by name."""
        if not hasattr(self, "_shared"):
            self._shared = {}
            folder = os.path.join(SITE, "images")
            for name in sorted(os.listdir(folder), reverse=True):
                if name.endswith(".png"):
                    with open(os.path.join(folder, name), "rb") as f:
                        self._shared[f.read()] = name
        return self._shared

    def picture(self, page, line, alt, target, eager):
        source = page["source"]
        path = os.path.normpath(os.path.join(os.path.dirname(source), target))
        if not re.match(r"^docs/images/[A-Za-z0-9-]+\.png$", path):
            fail(source, line, "a picture from somewhere other than docs/images, or not a PNG: %s" % target)
        if not os.path.isfile(os.path.join(ROOT, path)):
            fail(source, line, "a picture that is not there: %s" % target)
        width, height = png_size(path, source, line)
        name = os.path.basename(path)
        with open(os.path.join(ROOT, path), "rb") as f:
            data = f.read()
        shared = self.shared_pictures().get(data)
        if shared:
            src = "/images/" + shared
        else:
            self.files["images/" + name] = data
            src = "/docs/images/" + name
        img = '<img src="%s" width="%d" height="%d"%s alt="%s">' % (
            attr(src), width, height, "" if eager else ' loading="lazy"', attr(alt))
        if width >= 2 * height:
            return ('<figure class="strip">\n<div class="strip-frame" tabindex="0" role="group" '
                    'aria-label="Picture of the panel. On a small screen it scrolls sideways.">\n'
                    '%s\n</div>\n</figure>' % img)
        return '<figure class="setup-shot">\n%s\n</figure>' % img

    def render(self, page):
        """The page's own content, and its headings as (level, id, words) for the list of sections."""
        source = page["source"]
        slug_at = self.sources[source].slug_at
        link = self.linker(page)
        headings = []
        state = {"pictures": 0}

        def inline(line, text):
            return render_inline(source, line, text, link)

        def blocks_html(blocks, tight=False):
            out = []
            for index, block in enumerate(blocks):
                kind, line = block[0], block[1]
                if kind == "heading":
                    level = block[2] - page["shift"]
                    if level > 4:
                        fail(source, line, "a heading deeper than the pages have a style for")
                    ident = slug_at[line]
                    if level == 1:
                        out.append('<h1 id="top">%s</h1>' % inline(line, block[3]))
                    else:
                        out.append('<h%d id="%s">%s</h%d>' % (level, attr(ident), inline(line, block[3]), level))
                        headings.append((level, ident, plain(source, line, block[3])))
                elif kind == "para":
                    words = inline(line, block[2])
                    out.append(words if tight and index == 0 else "<p>%s</p>" % words)
                elif kind == "code":
                    language = ' class="language-%s"' % attr(block[2]) if block[2] else ""
                    out.append('<pre tabindex="0"><code%s>%s</code></pre>' % (language, esc(block[3])))
                elif kind == "figure":
                    out.append(self.picture(page, line, block[2], block[3], state["pictures"] == 0))
                    state["pictures"] += 1
                elif kind == "list":
                    _, _, ordered, start, loose, items = block
                    tag = "ol" if ordered else "ul"
                    opening = "<ol start=\"%d\">" % start if ordered and start != 1 else "<%s>" % tag
                    rows = ["<li>%s</li>" % blocks_html(item, tight=not loose) for item in items]
                    out.append("%s\n%s\n</%s>" % (opening, "\n".join(rows), tag))
                elif kind == "table":
                    _, _, aligns, head, rows = block
                    def cell(tag, i, words, extra=""):
                        align = ' class="%s"' % aligns[i] if aligns[i] else ""
                        return "<%s%s%s>%s</%s>" % (tag, extra, align, inline(line, words), tag)
                    lines = ['<div class="table-wrap" tabindex="0" role="group" aria-label="Table. On a small screen it scrolls sideways.">',
                             '<table class="cols-%d">' % len(head), "<thead>",
                             "<tr>%s</tr>" % "".join(cell("th", i, w, ' scope="col"') for i, w in enumerate(head)),
                             "</thead>", "<tbody>"]
                    for number, cells in rows:
                        lines.append("<tr>%s</tr>" % "".join(
                            "<td%s>%s</td>" % (' class="%s"' % aligns[i] if aligns[i] else "",
                                               render_inline(source, number, w, link))
                            for i, w in enumerate(cells)))
                    lines += ["</tbody>", "</table>", "</div>"]
                    out.append("\n".join(lines))
                elif kind == "quote":
                    out.append("<blockquote>\n%s\n</blockquote>" % blocks_html(block[2]))
                elif kind == "rule":
                    out.append("<hr>")
            return "\n".join(out)

        body = blocks_html(page["blocks"])
        if not page["own_title"]:
            body = '<h1 id="top" data-added>%s</h1>\n%s' % (esc(page["title"]), body)
        if page["slug"] == "licence":
            licence = read("LICENSE").strip().split("\n\n")
            paragraphs = "".join("<p>%s</p>" % esc(p) for p in licence[1:])
            body += ('\n<section data-added><h2 id="mit-licence">%s</h2>%s</section>'
                     % (esc(licence[0]), paragraphs))
            headings.append((2, "mit-licence", licence[0]))
        return body, headings

    # ---- the frame every page sits in ----

    def nav(self, here, headings):
        out = ['<nav class="doc-nav" aria-label="Docs pages">',
               '<ul class="home">\n<li><a href="%s"%s>All pages</a></li>\n</ul>' % (
                   self.href(here, None), ' aria-current="page"' if here is None else "")]
        group = None
        for page in self.pages:
            if page["group"] != group:
                if group is not None:
                    out.append("</ul>")
                group = page["group"]
                out.append('<p class="label">%s</p>\n<ul>' % esc(group))
            if page["slug"] != here:
                out.append('<li><a href="%s">%s</a></li>' % (self.href(here, page["slug"]), esc(page["label"])))
                continue
            out.append('<li><a href="%s" aria-current="page">%s</a>' % (self.href(here, here), esc(page["label"])))
            seconds = [h for h in headings if h[0] == 2]
            deep = len(seconds) <= 3
            if seconds:
                out.append("<ul>")
                open_item = False
                open_inner = False
                for level, ident, words in headings:
                    if level == 2:
                        if open_inner:
                            out.append("</ul>")
                            open_inner = False
                        if open_item:
                            out.append("</li>")
                        out.append('<li><a href="#%s">%s</a>' % (attr(ident), esc(words)))
                        open_item = True
                    elif level == 3 and deep and open_item:
                        if not open_inner:
                            out.append("<ul>")
                            open_inner = True
                        out.append('<li><a href="#%s">%s</a></li>' % (attr(ident), esc(words)))
                if open_inner:
                    out.append("</ul>")
                if open_item:
                    out.append("</li>")
                out.append("</ul>")
            out.append("</li>")
        out.append("</ul>\n</nav>")
        return "\n".join(out)

    def frame(self, here, title, about, main, headings, menu_label):
        address = ADDRESS + self.href(None, here)
        nav = self.nav(here, headings)
        full_title = "Wingmirror docs" if here is None else "%s · Wingmirror docs" % title
        current = ' aria-current="page"' if here is None else ' aria-current="true"'
        return "\n".join([
            "<!doctype html>",
            '<html lang="en-GB">',
            "<head>",
            '<meta charset="utf-8">',
            '<meta name="viewport" content="width=device-width, initial-scale=1">',
            "<title>%s</title>" % esc(full_title),
            '<meta name="description" content="%s">' % attr(about),
            '<meta name="theme-color" content="#08090A">',
            '<meta name="color-scheme" content="dark">',
            '<link rel="canonical" href="%s">' % attr(address),
            '<meta property="og:type" content="article">',
            '<meta property="og:url" content="%s">' % attr(address),
            '<meta property="og:site_name" content="Wingmirror">',
            '<meta property="og:title" content="%s">' % attr(full_title),
            '<meta property="og:description" content="%s">' % attr(about),
            '<meta property="og:image" content="%s/images/share.png">' % ADDRESS,
            '<meta property="og:image:width" content="1200">',
            '<meta property="og:image:height" content="630">',
            '<meta property="og:image:alt" content="Wingmirror running in demo mode on an optional Corsair Xeneon Edge below a monitor. Desk mockup.">',
            '<meta name="twitter:card" content="summary_large_image">',
            '<link rel="icon" href="/favicon.svg" type="image/svg+xml">',
            '<link rel="preload" href="/fonts/ibm-plex-sans-latin-400-normal.woff2" as="font" type="font/woff2" crossorigin>',
            '<link rel="preload" href="/fonts/ibm-plex-sans-latin-600-normal.woff2" as="font" type="font/woff2" crossorigin>',
            '<link rel="stylesheet" href="/styles.css">',
            '<link rel="stylesheet" href="/docs/docs.css">',
            '<script defer src="/counts.js"></script>',
            *(['<script src="/docs/search.js" defer></script>'] if here is None else []),
            "</head>",
            "<body>",
            '<a class="skip" href="#main">Skip to the content</a>',
            "",
            '<header class="top">',
            '<div class="wide top-inner">',
            '<a class="brand" href="/" aria-label="Wingmirror, the front page"><img src="/images/wingmirror-logotype-on-dark.svg" alt="Wingmirror" width="179" height="26"></a>',
            '<nav class="nav" aria-label="The site">',
            '<a class="wide-only" href="/#what">what it does</a>',
            '<a class="wide-only" href="/#panel">see the panel</a>',
            '<a href="%s"%s>docs</a>' % (self.href(here, None), current),
            '<a class="get" href="/#install">[ download ]</a>',
            "</nav>",
            "</div>",
            "</header>",
            "",
            '<div class="wide doc-shell">',
            '<details class="doc-menu">',
            '<summary><span class="label">Docs</span> %s</summary>' % esc(menu_label),
            nav,
            "</details>",
            '<aside class="doc-side">',
            nav,
            "</aside>",
            '<main id="main" class="doc-main">',
            main,
            "</main>",
            "</div>",
            "",
            '<footer class="wide foot">',
            '<div class="foot-row">',
            "<strong>Free, MIT licensed.</strong>",
            '<nav class="foot-nav" aria-label="More">',
            '<a href="https://github.com/ecomlabsio/wingmirror-mac">GitHub</a>',
            '<a href="%s">docs</a>' % self.href(here, None),
            '<a href="%s">status and known limits</a>' % self.href(here, "status"),
            '<a href="/docs/privacy/">privacy</a>',
            '<a href="https://github.com/ecomlabsio/wingmirror-mac/issues/new?template=bug_report.md">report a bug on GitHub ↗</a>',
            "</nav>",
            "</div>",
            '<div class="small">',
            '<p><a href="/docs/licence/#mit-licence">MIT licence</a>. Built by <a href="https://ecomlabs.io/">ecomlabs</a>. © 2026 Ecomlabs.</p>',
            "<p>This site counts page views, referral sources and download clicks without cookies or third-party scripts.</p>",
            "<p>Wingmirror is an independent project. It is not made, endorsed or supported by Corsair, by Shopify or by the makers of Claude Code, Codex, GitHub Copilot or Cursor. Xeneon Edge, Shopify, Claude Code, Codex, GitHub Copilot and Cursor are named only to say what it works with, and belong to their owners.</p>",
            '<p>Set in <a href="/fonts/Doto-OFL.txt">Doto</a>, <a href="/fonts/IBMPlexSans-OFL.txt">IBM Plex Sans</a> and <a href="/fonts/IBMPlexMono-OFL.txt">IBM Plex Mono</a>, under the SIL Open Font License 1.1.</p>',
            "</div>",
            "</footer>",
            "</body>",
            "</html>",
            "",
        ])

    def build(self):
        topics = []
        for number, page in enumerate(self.pages):
            body, headings = self.render(page)
            # Index the rendered sections so search results point at headings, even in long guides.
            segments = re.split(r'<h[234] id="[^"]+">', body)
            if len(segments) != len(headings) + 1:
                raise Stop("Missing section while indexing " + page["slug"])
            for (_, anchor, title), section in zip([(1, None, page["title"])] + headings, segments):
                words = html.unescape(re.sub(r"<[^>]+>", " ", section))
                topics.append(dict(guide=page["label"], title=title, href=self.href(None, page["slug"], anchor),
                                   text=" ".join(words.split())))
            pager = []
            if number > 0:
                before = self.pages[number - 1]
                pager.append('<a class="prev" href="%s" rel="prev"><span class="label">Previous</span>%s</a>' % (
                    self.href(page["slug"], before["slug"]), esc(before["label"])))
            if number + 1 < len(self.pages):
                after = self.pages[number + 1]
                pager.append('<a class="next" href="%s" rel="next"><span class="label">Next</span>%s</a>' % (
                    self.href(page["slug"], after["slug"]), esc(after["label"])))
            main = "\n".join([
                '<p class="label doc-crumb"><a href="/docs/">Docs</a> · %s</p>' % esc(page["group"]),
                '<article class="doc">',
                body,
                "</article>",
                '<nav class="doc-pager" aria-label="Previous and next page">',
                "\n".join(pager),
                "</nav>",
            ])
            text = self.frame(page["slug"], page["title"], page["about"], main, headings, page["label"])
            self.files[page["slug"] + "/index.html"] = text.encode("utf-8")

        main = ['<div class="doc-index">',
                '<p class="label">Wingmirror</p>',
                '<h1 id="top">%s</h1>' % esc(INDEX_TITLE),
                '<p class="lede">%s</p>' % esc(INDEX_LEDE),
                '<nav class="doc-shortcuts" aria-label="Common tasks">']
        for label, slug, anchor in SHORTCUTS:
            main.append('<a href="%s">%s</a>' % (self.href(None, slug, anchor), esc(label)))
        main += ['</nav>',
                 '<div class="doc-search" role="search" hidden>',
                 '<label for="topic">Find a topic</label>',
                 '<input type="search" id="topic" placeholder="Search the manual" autocomplete="off">',
                 '<p role="status"></p><ul hidden></ul></div>']
        group = None
        for page in self.pages:
            if page["group"] != group:
                if group is not None:
                    main.append("</ul>")
                group = page["group"]
                main.append('<h2>%s</h2>\n<ul class="docs">' % esc(group))
            main.append('<li><a href="%s">\n<span class="title">%s</span>\n<span class="about">%s</span>\n</a></li>' % (
                self.href(None, page["slug"]), esc(page["label"]), esc(page["about"])))
        main += ["</ul>", "</div>"]
        text = self.frame(None, INDEX_TITLE, INDEX_ABOUT, "\n".join(main), [], "All pages")
        self.files["index.html"] = text.encode("utf-8")

        self.files["search.js"] = read("tools/site-search.js").encode("utf-8")
        self.files["search.json"] = (json.dumps(topics, ensure_ascii=False, indent=1) + "\n").encode("utf-8")
        with open(STYLES, "rb") as f:
            self.files["docs.css"] = f.read()
        return self.files


# ---- proving what was made -----------------------------------------------------------------------

VOID = {"input", "meta", "link", "img", "br", "hr"}


class Reader(HTMLParser):
    """Reads a page back: its ids, its links and pictures, the words of its article, and whether
    its tags close in the order they opened."""

    def __init__(self, name):
        super().__init__(convert_charrefs=True)
        self.name = name
        self.stack = []
        self.ids = set()
        self.links = []   # (attribute, value)
        self.words = []
        self.article = 0  # depth inside <article>
        self.added = 0    # depth inside an element this script added to the article
        self.problems = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            if attrs["id"] in self.ids:
                self.problems.append("the id %r is used twice" % attrs["id"])
            self.ids.add(attrs["id"])
        for key in ("href", "src"):
            if key in attrs:
                self.links.append((key, attrs[key]))
        if tag == "img":
            if not attrs.get("alt") or "width" not in attrs or "height" not in attrs:
                self.problems.append("a picture without its words or its size: %s" % attrs.get("src"))
            if self.article and not self.added:
                self.words.append(attrs.get("alt", ""))
        if tag in VOID:
            return
        self.stack.append(tag)
        if tag == "article" or self.article:
            self.article += 1
        if self.article and ("data-added" in attrs or self.added):
            self.added += 1

    def handle_startendtag(self, tag, attrs):
        if tag not in VOID:
            self.problems.append("<%s/> closes itself and is not an element that may" % tag)
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag in VOID:
            self.problems.append("</%s> closes an element that has no closing tag" % tag)
            return
        if not self.stack or self.stack[-1] != tag:
            self.problems.append("</%s> at line %d closes nothing that is open (open: %s)" % (
                tag, self.getpos()[0], " ".join(self.stack[-3:])))
            return
        self.stack.pop()
        if self.added:
            self.added -= 1
        if self.article:
            self.article -= 1

    def handle_data(self, data):
        if self.article and not self.added:
            self.words.append(data)


def tokens(text):
    return re.findall(r"\w+", text)


def source_words(source, sections):
    """The words of the named sections as they stand in the Markdown, with only what a reader
    never sees taken off: link targets, the numbers of a numbered list, a code block's language."""
    wanted = set(sections)
    keep, fenced, out = False, False, []
    for line in source.text.split("\n"):
        if line.startswith("```"):
            fenced = not fenced
            continue
        if fenced:
            if keep:
                out.append(line)
            continue
        heading = re.match(r"^#{1,2} (.*)$", line)
        if heading:
            keep = plain(source.path, None, heading.group(1)) in wanted
        if not keep:
            continue
        line = re.sub(r"\]\([^()\s]+\)", "]", line)
        line = re.sub(r"^\s*\d+\. ", "", line)
        out.append(line)
    return tokens("\n".join(out))


def check_words(sources, pages, readers):
    for path, source in sources.items():
        mine = [p for p in pages if p["source"] == path]
        want = source_words(source, [name for p in mine for name in p["sections"]])
        got = []
        for page in mine:
            got += tokens(" ".join(readers[page["slug"] + "/index.html"].words))
        if want == got:
            continue
        at = next((i for i, (a, b) in enumerate(zip(want, got)) if a != b), min(len(want), len(got)))
        raise Stop("%s: the pages do not carry its words in order. From word %d the source reads %r and the pages %r" % (
            path, at, " ".join(want[at:at + 12]), " ".join(got[at:at + 12])))
    return sum(len(tokens(" ".join(r.words))) for r in readers.values())


def check_links(files, readers):
    """Every relative href and src leads to a file, and every #anchor to an id in it."""
    cache = {}

    def target(path):
        """The ids of the HTML at a path under site/, an empty set for any other file, None if absent."""
        if path in cache:
            return cache[path]
        inside = path[len("docs/"):] if path.startswith("docs/") else None
        if inside is not None:
            if inside in readers:
                found = readers[inside].ids
            else:
                found = set() if inside in files else None
        else:
            full = os.path.join(SITE, path)
            if not os.path.isfile(full):
                found = None
            elif path.endswith(".html"):
                reader = Reader(path)
                with open(full, encoding="utf-8") as f:
                    reader.feed(f.read())
                found = reader.ids
            else:
                found = set()
        cache[path] = found
        return found

    counts = {"inside": 0, "anchors": 0, "outside": 0, "pictures": 0}
    problems = []
    for name in sorted(readers):
        reader = readers[name]
        problems += ["%s: %s" % (name, p) for p in reader.problems]
        if reader.stack:
            problems.append("%s: left open at the end: %s" % (name, " ".join(reader.stack)))
        for key, value in reader.links:
            if re.match(r"^[A-Za-z][A-Za-z0-9+.-]*:", value):
                if not value.startswith("https://"):
                    problems.append("%s: an address that is not https: %s" % (name, value))
                elif key == "src" or (value.startswith(ADDRESS) and key != "href"):
                    problems.append("%s: something loaded from elsewhere: %s" % (name, value))
                counts["outside"] += 1
                continue
            path, _, anchor = value.partition("#")
            if path and (not path.startswith("/") or path.startswith("//")):
                problems.append("%s: expected a root-relative link: %s" % (name, value))
                continue
            resolved = os.path.normpath(path[1:]) if path else "docs/" + name
            if resolved.startswith(".."):
                problems.append("%s: leaves the site: %s" % (name, value))
                continue
            if path.endswith("/") or path in (".", "..") or os.path.isdir(os.path.join(SITE, resolved)) \
                    or resolved + "/index.html" in ("docs/" + f for f in files):
                resolved = os.path.normpath(os.path.join(resolved, "index.html"))
            ids = target(resolved)
            if ids is None:
                problems.append("%s: leads nowhere: %s" % (name, value))
                continue
            if key == "src":
                counts["pictures"] += 1
            else:
                counts["inside"] += 1
            if anchor:
                counts["anchors"] += 1
                if anchor not in ids:
                    problems.append("%s: no such place on the page it leads to: %s" % (name, value))
    if problems:
        raise Stop("\n".join(problems))
    return counts


# ---- writing, or comparing -----------------------------------------------------------------------

def on_disk():
    found = {}
    for folder, _, names in os.walk(OUT):
        for name in names:
            full = os.path.join(folder, name)
            with open(full, "rb") as f:
                found[os.path.relpath(full, OUT).replace(os.sep, "/")] = f.read()
    return found


def main(arguments):
    if arguments not in ([], ["--check"]):
        print("usage: tools/make-site-docs.py [--check]", file=sys.stderr)
        return 2
    checking = arguments == ["--check"]

    paths = []
    for _, entries in PAGES:
        for entry in entries:
            if entry["source"] not in paths:
                paths.append(entry["source"])
    sources = dict((path, Source(path)) for path in paths)
    pages, where = lay_out(sources)
    files = Builder(sources, pages, where).build()

    readers = {}
    for name in sorted(files):
        if name.endswith(".html"):
            readers[name] = Reader(name)
            readers[name].feed(files[name].decode("utf-8"))
            readers[name].close()
    words = check_words(sources, pages, readers)
    counts = check_links(files, readers)

    paths = ["/", "/docs/"] + ["/docs/%s/" % page["slug"] for page in pages]
    sitemap = ['<?xml version="1.0" encoding="UTF-8"?>',
               '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">']
    sitemap.extend("  <url><loc>%s</loc></url>" % esc(ADDRESS + path) for path in paths)
    sitemap = "\n".join(sitemap + ["</urlset>", ""])
    sitemap_changed = not os.path.isfile(SITEMAP) or read(SITEMAP) != sitemap

    existing = on_disk()
    stale = sorted(n for n in files if existing.get(n) != files[n])
    extra = sorted(n for n in existing if n not in files)
    size = sum(len(data) for data in files.values())
    summary = ("%d pages and %d other files, %.1f MB; %d words carried over in order; "
               "%d links within the site (%d to a place on a page), %d pictures, %d absolute URLs checked for scheme only" % (
                   len(readers), len(files) - len(readers), size / 1e6, words,
                   counts["inside"], counts["anchors"], counts["pictures"], counts["outside"]))

    if checking:
        if sitemap_changed:
            print("site/sitemap.xml is missing or out of date", file=sys.stderr)
        if stale or extra or sitemap_changed:
            for name in stale:
                print("site/docs/%s is %s" % (name, "out of date" if name in existing else "missing"), file=sys.stderr)
            for name in extra:
                print("site/docs/%s should not be there" % name, file=sys.stderr)
            print("site/docs is out of date: run tools/make-site-docs.py and commit what it writes", file=sys.stderr)
            return 1
        print("site/docs is up to date: " + summary)
        return 0

    if sitemap_changed:
        with open(SITEMAP, "w", encoding="utf-8", newline="\n") as f:
            f.write(sitemap)
    for name in extra:
        os.remove(os.path.join(OUT, name))
    for name in stale:
        full = os.path.join(OUT, name)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as f:
            f.write(files[name])
    for folder, folders, names in os.walk(OUT, topdown=False):
        if folder != OUT and not os.listdir(folder):
            os.rmdir(folder)
    print("site/docs written (%d files changed, %d removed): %s" % (len(stale), len(extra), summary))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Stop as stop:
        print("make-site-docs: " + str(stop), file=sys.stderr)
        sys.exit(1)
