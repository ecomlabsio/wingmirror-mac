// Aggregate site counts. Send only fixed categories, never the referring URL,
// query string or a visitor identifier. The direct download needs no script.
(() => {
  "use strict";
  if (navigator.webdriver || navigator.globalPrivacyControl || navigator.doNotTrack === "1" ||
      window.doNotTrack === "1" || window.top !== window) return;

  function source() {
    const params = new URLSearchParams(location.search);
    const tag = (params.get("utm_source") || params.get("ref") || "").toLowerCase();
    if (/^(producthunt|github|x|linkedin|facebook|reddit|hackernews|ecomlabs)$/.test(tag)) return tag;
    if (tag === "twitter") return "x";
    if (!document.referrer) return "direct";
    let host;
    try { host = new URL(document.referrer).hostname; } catch { return "direct"; }
    const from = domain => host === domain || host.endsWith("." + domain);
    if (host === location.hostname || from("wingmirror.app")) return "internal";
    if (from("producthunt.com")) return "producthunt";
    if (from("github.com")) return "github";
    if (from("t.co") || from("x.com") || from("twitter.com")) return "x";
    if (from("linkedin.com") || from("lnkd.in")) return "linkedin";
    if (from("facebook.com") || from("fb.com")) return "facebook";
    if (from("reddit.com") || from("redd.it")) return "reddit";
    if (from("news.ycombinator.com")) return "hackernews";
    if (from("ecomlabs.io")) return "ecomlabs";
    if (/(^|\.)google\.(com|[a-z]{2}|co\.[a-z]{2}|com\.[a-z]{2})$/.test(host) ||
        from("bing.com") || from("duckduckgo.com") || from("search.yahoo.com")) return "search";
    return "other";
  }

  const channel = source();
  const page = location.pathname.startsWith("/docs/") ? "docs" : "home";
  function count(event) {
    fetch("/_counts/" + event + "/" + channel, {
      method: "POST", credentials: "omit", mode: "same-origin", referrerPolicy: "no-referrer",
      headers: { "X-Wingmirror-Count": "1" }, keepalive: true
    }).catch(() => {});
  }

  function view() {
    if (document.visibilityState !== "visible") return;
    document.removeEventListener("visibilitychange", view);
    count("view/" + page);
  }
  document.addEventListener("visibilitychange", view);
  view();

  function download(event) {
    if (!event.isTrusted || event.defaultPrevented ||
        event.button !== (event.type === "auxclick" ? 1 : 0)) return;
    const link = event.target.closest?.("a[href]");
    if (!link || link.origin !== "https://github.com" ||
        !/^\/ecomlabsio\/wingmirror-mac\/releases\/download\/v[\d.]+\/Wingmirror-[\d.]+\.dmg$/.test(link.pathname)) return;
    count("download/" + (page === "docs" ? "docs" : link.closest("#install") ? "install" : "hero"));
  }
  document.addEventListener("click", download);
  document.addEventListener("auxclick", download);
})();
