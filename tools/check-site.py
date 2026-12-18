#!/usr/bin/env python3
"""Check site/ as served at the domain root. Network checks are opt-in."""
import argparse
from html.parser import HTMLParser
from http.client import HTTPSConnection, HTTPException
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
from urllib.parse import unquote, urljoin, urlsplit
from urllib.robotparser import RobotFileParser
from xml.etree import ElementTree

SITE = Path(__file__).resolve().parents[1] / "site"
ORIGIN = "https://wingmirror.app"
SHARE = "/images/share.png"
TOUR = "/panel/tour.mp4"
VIEWS = {f"/panel/{name}.png" for name in ("agents", "review", "usage", "store", "desk")}
REPO = "ecomlabsio/wingmirror-mac"
SOURCE = "https://github.com/" + REPO
PRODUCT_HUNT = "https://www.producthunt.com/products/wingmirror?embed=true&utm_source=embed&utm_medium=post_embed"
VERSION = "v1.1.0"
RELEASE = f"{SOURCE}/releases/tag/{VERSION}"
DOWNLOAD = f"{SOURCE}/releases/download/{VERSION}/Wingmirror-{VERSION[1:]}.dmg"
CHECKSUM = DOWNLOAD + ".sha256"
CHANGELOG = SOURCE + "/blob/main/CHANGELOG.md"
ISSUES = SOURCE + "/issues"
BUG_REPORT = ISSUES + "/new?template=bug_report.md"
SECURITY_REPORT = SOURCE + "/security/advisories/new"
ASSISTANT_FILES = tuple(SOURCE + "/blob/main/" + path for path in (
    "tools/assistant-session.sh",
    "Sources/WingmirrorHooks/Resources/wingmirror-progress/SKILL.md",
    "Sources/WingmirrorHooks/Resources/wingmirror-progress/scripts/progress.sh",
))
BUILD = (f"git clone {SOURCE}.git", "cd wingmirror-mac", "tools/make-app.sh",
         'open "$HOME/Applications/Wingmirror.app"')


class Page(HTMLParser):
    def __init__(self, path, errors):
        super().__init__()
        self.path = path
        self.errors = errors
        self.ids = set()
        self.sections = set()
        self.links = []
        self.counters = 0
        self.meta = {}
        self.text = []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        where = f"{self.path}:{self.getpos()[0]}"
        if "id" in a:
            if not a["id"] or a["id"] in self.ids:
                self.errors.append(f"{where}: empty or duplicate id {a['id']!r}")
            self.ids.add(a["id"])
            if tag in ("h2", "h3", "h4") and a["id"]:
                self.sections.add(a["id"])
        if tag == "script" and a.get("src") == "/counts.js":
            self.counters += 1
        if tag == "base":
            self.errors.append(f"{where}: base changes the meaning of local URLs")
        if tag == "img" and not (a.get("src") or a.get("srcset")):
            self.errors.append(f"{where}: image has no source")
        if tag == "video":
            if a.get("src") != TOUR or a.get("poster") != "/panel/poster.png":
                self.errors.append(f"{where}: expected the self-hosted recording and a panel poster")
            if "autoplay" in a or "controls" not in a or a.get("preload") != "none":
                self.errors.append(f"{where}: let visitors choose when to load and play the recording")
        key = None
        if tag == "link" and a.get("rel") == "canonical":
            key, value = "canonical", a.get("href")
        elif tag == "meta":
            key, value = a.get("property") or a.get("name"), a.get("content")
        if key:
            if key in self.meta:
                self.errors.append(f"{where}: duplicate {key}")
            self.meta[key] = value or ""
        if key == "canonical":
            return
        for attr in ("href", "src", "poster", "action"):
            if attr in a:
                self.links.append((where, a[attr] or "", tag == "a" and attr == "href"))
        for attr in ("srcset", "imagesrcset"):
            if a.get(attr):
                for candidate in a[attr].split(","):
                    self.links.append((where, candidate.strip().partition(" ")[0], False))

    def handle_data(self, data):
        self.text.append(data)

    def check(self, url, share_size):
        text = " ".join(" ".join(self.text).split())
        if re.search(r"\[(?:repository|repo|download|release) url\]|\b(?:TODO|TBD|FIXME|lorem ipsum)\b", text, re.I):
            self.errors.append(f"{self.path}: unfinished placeholder")
        if re.search(r"private testing|invited testers|invite only|tester setup|private (?:GitHub )?repository|ready-to-install download is planned|download is still in preparation|Wingmirror is available as source code only", text, re.I):
            self.errors.append(f"{self.path}: stale access or download wording")
        if url in ("/", "/docs/install/") and " && ".join(BUILD) not in text:
            self.errors.append(f"{self.path}: include the complete first install commands in order")
        if self.counters != (0 if url == "/404.html" else 1):
            self.errors.append(f"{self.path}: load one site counter per page, except the 404 page")
        links = {link for _, link, anchor in self.links if anchor}
        if url in ("/", "/docs/overview/", "/docs/install/") and DOWNLOAD not in links:
            self.errors.append(f"{self.path}: missing the stable Mac download")
        if url in ("/", "/docs/install/") and CHECKSUM not in links:
            self.errors.append(f"{self.path}: missing the disk image checksum")
        if url == "/":
            for link in ("#install", "#release", "#how", "#panel", PRODUCT_HUNT, SOURCE, RELEASE, CHANGELOG, ISSUES, BUG_REPORT, SECURITY_REPORT, "/docs/grok-build/", "/docs/assistant-progress/", "/docs/status/#background-performance", "/docs/troubleshooting/", "/docs/install/#from-a-release", "/docs/install/#from-source", "/docs/status/", "/docs/roadmap/"):
                if link not in links:
                    self.errors.append(f"{self.path}: missing launch link {link}")
        if url == "/docs/assistant-progress/" and not set(ASSISTANT_FILES).issubset(links):
            self.errors.append(f"{self.path}: missing assistant setup files")
        if "preview/v1.1" in " ".join(links) or "wingmirror-preview/dist" in text:
            self.errors.append(f"{self.path}: outdated preview installation path")
        noindex = "noindex" in self.meta.get("robots", "").lower()
        if noindex != (url == "/404.html"):
            self.errors.append(f"{self.path}: only the 404 page should have noindex")
        if url == "/404.html":
            return
        expected = {"canonical": ORIGIN + url, "og:url": ORIGIN + url, "og:image": ORIGIN + SHARE}
        if share_size:
            expected.update({"og:image:width": str(share_size[0]), "og:image:height": str(share_size[1])})
        for key, value in expected.items():
            if self.meta.get(key) != value:
                self.errors.append(f"{self.path}: expected {key} {value}")


def destination(link, source, anchor):
    """Return a local path and fragment, or None for an outbound hyperlink."""
    parsed = urlsplit(link)
    if parsed.scheme == "mailto" and anchor and parsed.path:
        return None
    if parsed.scheme == "https" and parsed.hostname and anchor:
        if parsed.hostname in ("github.com", "www.github.com", "raw.githubusercontent.com",
                               "api.github.com", "codeload.github.com") and re.match(
                r"^/(?:repos/)?ecomlabsio/wingmirror\b", unquote(parsed.path), re.I) and link not in (
                    SOURCE, RELEASE, CHANGELOG, DOWNLOAD, CHECKSUM, ISSUES, BUG_REPORT, SECURITY_REPORT, *ASSISTANT_FILES):
            raise ValueError(f"link to the source repository at {SOURCE}")
        if parsed.hostname not in ("wingmirror.app", "www.wingmirror.app"):
            return None
    # HTML must also work when a visitor types /docs/install without the final slash.
    if not link.startswith(("/", "#")) or link.startswith("//") or link == "#" or "\\" in link:
        raise ValueError("expected a root-relative URL or a fragment")
    return unquote(parsed.path) or source, unquote(parsed.fragment)


def check_discovery(files, urls, errors):
    expected = {ORIGIN + url for url in urls}
    try:
        tree = ElementTree.fromstring(files["/sitemap.xml"].read_bytes())
        ns = "{http://www.sitemaps.org/schemas/sitemap/0.9}"
        locations = [e.text for e in tree.findall(f"{ns}url/{ns}loc")]
        if tree.tag != ns + "urlset" or set(locations) != expected or len(locations) != len(expected):
            errors.append("sitemap.xml: list each canonical URL exactly once, excluding the 404 page")
    except ElementTree.ParseError as e:
        errors.append(f"sitemap.xml: {e}")
    parser = RobotFileParser()
    parser.parse(files["/robots.txt"].read_text(encoding="utf-8").splitlines())
    if parser.site_maps() != [ORIGIN + "/sitemap.xml"]:
        errors.append("robots.txt: missing or incorrect Sitemap URL")
    for url in sorted(expected):
        if not parser.can_fetch("*", url):
            errors.append(f"robots.txt: blocks {url}")


def check_search(path, pages, errors):
    """The search index is fetched on demand, so crawling HTML links alone misses it."""
    try:
        topics = json.loads(path.read_bytes())
    except ValueError as e:
        errors.append(f"docs/search.json: {e}")
        return

    def valid(topic):
        fields = ("guide", "title", "text", "href")
        return isinstance(topic, dict) and all(isinstance(topic.get(field), str) for field in fields)

    if not isinstance(topics, list) or not all(valid(topic) for topic in topics):
        errors.append("docs/search.json: expected a list of topics with guide, title, text and href")
        return
    expected = set()
    for url, page in pages.items():
        if url.startswith("/docs/") and url != "/docs/":
            expected.add(url)
            expected.update(url + "#" + section for section in page.sections)
    links = {topic["href"] for topic in topics}
    if links != expected or len(links) != len(topics):
        errors.append("docs/search.json: list every guide and section exactly once"
                      f" (unexpected or missing: {sorted(links ^ expected)})")


def check_site(site, errors):
    # Index paths are deliberately absent from the lookup so that links and
    # metadata must use the same public URLs, including the final slash.
    files = {}
    pages = {}
    for path in sorted(site.rglob("*")):
        if not path.is_file():
            continue
        url = "/" + path.relative_to(site).as_posix()
        if path.name == "index.html":
            url = url[:-len("index.html")]
        files[url] = path
        if path.suffix == ".html":
            page = Page(path.relative_to(site), errors)
            page.feed(path.read_text(encoding="utf-8"))
            page.close()
            pages[url] = page

    required = {"/", "/docs/", "/docs/install/", "/404.html", "/robots.txt", "/sitemap.xml",
                "/docs/search.js", "/docs/search.json", SHARE, TOUR} | VIEWS
    if "/" in pages:
        linked = {link for _, link, anchor in pages["/"].links if anchor}
        for url in sorted((VIEWS | {TOUR}) - linked):
            errors.append(f"{url}: missing direct link from the homepage")
        if "tour-video" not in pages["/"].ids:
            errors.append("missing panel video")
    if TOUR in files:
        with files[TOUR].open("rb") as recording:
            header = recording.read(65536)
        if header[4:8] != b"ftyp" or b"moov" not in header.partition(b"mdat")[0]:
            errors.append(f"{TOUR}: expected fast-start MP4")
    for url in sorted((VIEWS | {"/panel/poster.png"}) & files.keys()):
        with files[url].open("rb") as picture:
            header = picture.read(24)
        if not header.startswith(b"\x89PNG\r\n\x1a\n") or header[16:24] != struct.pack(">II", 2560, 720):
            errors.append(f"{url}: expected a native panel screenshot")
    for url in sorted(required - files.keys()):
        errors.append(f"missing {url}")
    check_public_docs(pages, errors)
    urls = pages.keys() - {"/404.html"}
    if "/sitemap.xml" in files and "/robots.txt" in files:
        check_discovery(files, urls, errors)
    if "/docs/search.json" in files:
        check_search(files["/docs/search.json"], pages, errors)
    share_size = None
    if SHARE in files:
        header = files[SHARE].read_bytes()[:24]
        if len(header) == 24 and header.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
            share_size = struct.unpack(">II", header[16:])
        else:
            errors.append(f"{SHARE}: invalid PNG header")

    targets = set(required) | urls
    navigation = {url: set() for url in urls}
    for source, page in pages.items():
        page.check(source, share_size)
        for where, link, anchor in page.links:
            try:
                target = destination(link, source, anchor)
            except ValueError as e:
                errors.append(f"{where}: {e}: {link}")
                continue
            if target is None:
                continue
            path, fragment = target
            if path not in files:
                errors.append(f"{where}: missing destination or wrong trailing slash: {link}")
            elif fragment and (path not in pages or fragment not in pages[path].ids):
                errors.append(f"{where}: missing fragment: {link}")
            elif anchor and source in urls and path in urls:
                navigation[source].add(path)
            targets.add(path)

    # Check discoverability by links alone, without a sitemap or JavaScript.
    reached = set()
    todo = {"/"} & urls
    while todo:
        url = todo.pop()
        reached.add(url)
        todo.update(navigation[url] - reached)
    for url in sorted(urls - reached):
        errors.append(f"{url}: no path from the homepage via links")

    for url, path in files.items():
        if path.suffix == ".css":
            css = re.sub(r"/\*.*?\*/", "", path.read_text(encoding="utf-8"), flags=re.S)
            for asset in re.findall(r"""(?:url\(\s*|@import\s+)['"]?([^'"\s)]+)""", css, re.I):
                target = urlsplit(urljoin(url, asset))
                if target.scheme or target.netloc or target.path not in files:
                    errors.append(f"{url}: missing or external CSS asset: {asset}")
                targets.add(target.path)
    return {url: files[url] for url in sorted(targets) if url in files}


def check_public_docs(pages, errors):
    """Keep the repository introduction, local manual and published guides connected."""
    root = SITE.parent
    for name in ("README.md", "CONTRIBUTING.md"):
        entry = root / name
        if not entry.is_file():
            errors.append(f"{name}: missing public guide")
            continue
        text = entry.read_text(encoding="utf-8")
        links = re.findall(r"\]\(([^ )]+)\)", text)
        if name == "README.md":
            for link in (ORIGIN + "/", "https://ecomlabs.io/", "docs/manual.md", "LICENSE"):
                if link not in links:
                    errors.append(f"{name}: missing {link}")
        for link in links:
            target = urlsplit(link)
            if not target.scheme and target.path:
                path = (root / unquote(target.path)).resolve()
                if root not in path.parents or not path.is_file():
                    errors.append(f"{name}: missing or unsafe local link {link}")
            if target.netloc == "wingmirror.app":
                page = pages.get(target.path or "/")
                if not page or (target.fragment and unquote(target.fragment) not in page.ids):
                    errors.append(f"{name}: broken website link {link}")


def check_live(targets, errors):
    """No cookies, credentials, following redirects or requests to third-party sites."""
    checks = [(url, path) for url, path in targets.items()]
    checks += [("/docs?via=check", None), ("/docs/install?via=check", None)]
    for url, path in checks:
        # Request a genuinely absent page to detect a fallback serving the home page.
        missing = url == "/404.html"
        route = "/wingmirror-check-missing-page/" if missing else url
        connection = HTTPSConnection(urlsplit(ORIGIN).hostname, timeout=10)
        try:
            connection.request("GET", route)
            response = connection.getresponse()
            location = response.getheader("Location", "")
            if path is None:
                expected = ORIGIN + url.replace("?", "/?")
                if response.status not in (301, 308) or urljoin(ORIGIN + route, location) != expected:
                    errors.append(f"{route}: expected permanent redirect to {expected}, got {response.status} {location}")
            elif response.status != (404 if missing else 200):
                errors.append(f"{route}: HTTP {response.status} {location}".rstrip())
            elif response.read(path.stat().st_size + 1) != path.read_bytes():
                errors.append(f"{route}: deployed bytes differ from {url}")
        except (OSError, HTTPException) as e:
            errors.append(f"{route}: {e}")
            break
        finally:
            connection.close()


def check_public_source(errors):
    """Compare the reviewed checkout with what a first-time clone will receive."""
    try:
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=SITE.parent, text=True).strip()

        if git("status", "--porcelain"):
            errors.append("Check the public source from a clean checkout of the reviewed commit.")
            return
        expected = git("rev-parse", "HEAD")
        for suffix in ("", "/git/ref/heads/main", f"/releases/tags/{VERSION}"):
            # No credentials, cookies, redirects or local GitHub client settings.
            connection = HTTPSConnection("api.github.com", timeout=12)
            try:
                connection.request("GET", f"/repos/{REPO}{suffix}", headers={"User-Agent": "Wingmirror-site-check"})
                response = connection.getresponse()
                if response.status != 200:
                    errors.append(f"{SOURCE}: signed-out GitHub check returned HTTP {response.status}. "
                                  "Hold the website launch until the reviewed source is public.")
                    return
                data = json.loads(response.read())
            finally:
                connection.close()
            if not suffix:
                if data.get("private") is not False or data.get("default_branch") != "main":
                    errors.append(f"{SOURCE}: expected a public repository with main as the default branch")
                    return
            elif suffix.startswith("/releases/"):
                if (data.get("draft") is not False or data.get("prerelease") is not False
                        or data.get("tag_name") != VERSION or data.get("html_url") != RELEASE):
                    errors.append(f"{RELEASE}: expected a stable public release")
                uploaded = {item.get("browser_download_url") for item in data.get("assets", [])
                            if item.get("state") == "uploaded" and item.get("size", 0) > 0}
                for asset in (DOWNLOAD, CHECKSUM):
                    if asset not in uploaded:
                        errors.append(f"{RELEASE}: missing published asset {asset}")
            elif data.get("object", {}).get("sha") != expected:
                errors.append(f"{SOURCE}: public main does not match the reviewed commit {expected}")
    except (OSError, subprocess.CalledProcessError, HTTPException, ValueError, AttributeError) as e:
        errors.append(f"Cannot verify the public source: {e}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--public-source", action="store_true", help="verify anonymous GitHub access and the exact source commit")
    parser.add_argument("--live", action="store_true", help=f"also compare the deployed files at {ORIGIN}")
    errors = []
    args = parser.parse_args()
    targets = check_site(SITE, errors)
    if args.public_source and not errors:
        check_public_source(errors)
    if args.live and not errors:
        check_live(targets, errors)
    if errors:
        for error in errors[:40]:
            print(error, file=sys.stderr)
        if len(errors) > 40:
            print(f"... and {len(errors) - 40} more. Fix these and rerun.", file=sys.stderr)
        return 1
    print(f"Checked {len(targets)} site paths" + (" locally and live." if args.live else " locally."))
    if args.public_source:
        print("Signed-out GitHub access confirmed for the reviewed commit on main and the stable release.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
