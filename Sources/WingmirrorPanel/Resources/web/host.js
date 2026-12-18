// The widget host. It owns the connection to the bus, lays the widgets out on the grid, and is the
// only thing that can call the bus API: a widget asks through the SDK, and the host checks every
// topic and action against that widget's manifest before doing anything.
(() => {
  "use strict";

  // 24 columns by 8 rows. Two cells and the gutter between them are exactly one cell of the
  // 12 by 4 grid the panel began with, which is what widget manifests still count in: a size
  // of [4, 2] there is 8 by 4 here.
  const GRID = { cols: 24, rows: 8, margin: 12, gutter: 8, cellWidth: 98, cellHeight: 68, width: 2560, height: 720, railHeight: 96, per: 2 };
  const TOPICS = ["sessions", "pending", "usage", "activity", "display", "clock", "pages", "status", "cards", "connections", "tally", "hidden"];
  const LOCAL = ["clock", "pages", "status"];  // made by the host, independent of the snapshot
  // Topics the app supplies from outside the bus; each arrives in the snapshot under `extras`.
  const EXTRA = ["system", "git", "grid", "shopify"];
  const GUARDED = ["resolve_pending", "answer_pending", "open_terminal", "set_display", "run_action", "hide_session", "end_session"];
  const DEFAULT_LAYOUT = {
    grid: 24,
    pages: [
      { id: "agents", name: "Agents", widgets: [{ widget: "agents", col: 0, row: 0, cols: 24, rows: 8, settings: {} }] },
      { id: "usage", name: "Usage", widgets: [
        { widget: "quota", col: 0, row: 0, cols: 8, rows: 8, settings: {} },
        { widget: "tokens", col: 8, row: 0, cols: 6, rows: 8, settings: {} },
        { widget: "activity", col: 14, row: 0, cols: 10, rows: 8, settings: {} },
      ] },
    ],
  };

  // The ambient page is a page of the layout too, beside the numbered ones: `ambient` in the
  // layout, with widgets placed as on any page. It has no tab and no bar, and takes the whole
  // panel. A layout that has never arranged it has no such key, and gets this: the Ambient
  // widget, with the clock and the figures, over the whole of it.
  const AMBIENT_PAGE = { widgets: [{ widget: "ambient", col: 0, row: 0, cols: 24, rows: 8, settings: {} }] };
  const ambientOf = (whole) => (whole && whole.ambient && Array.isArray(whole.ambient.widgets) ? whole.ambient : AMBIENT_PAGE);

  /// A layout saved on the 12 by 4 grid, brought onto this one: every place and size doubles,
  /// and nothing moves on the panel.
  function onThisGrid(saved) {
    if (saved.grid === GRID.cols) return saved;
    const next = JSON.parse(JSON.stringify(saved));
    for (const entry of (next.pages || []).concat(next.ambient && Array.isArray(next.ambient.widgets) ? [next.ambient] : [])) {
      for (const slot of entry.widgets || []) for (const key of ["col", "row", "cols", "rows"]) slot[key] = slot[key] * GRID.per;
    }
    next.grid = GRID.cols;
    return next;
  }

  // Pick one source for the lifetime of this document. A failed demo must never
  // fall back to live data, including on reload or after a web process restart.
  const demoMode = window.wingmirrorDemoMode === true || new URLSearchParams(location.search).get("demo") === "1";
  const panelToken = demoMode ? null : window.wingmirrorToken || null;
  let demo;
  try { delete window.wingmirrorToken; } catch (error) { window.wingmirrorToken = undefined; }
  const panel = document.getElementById("panel");
  const grid = document.getElementById("grid");
  const rail = document.getElementById("rail");
  const offline = document.getElementById("offline");
  const blank = document.getElementById("blank");
  const ambient = document.getElementById("ambient");

  const manifests = new Map();   // widget id -> manifest
  const frames = new Map();      // frame window -> { id, manifest, element, size, settings, topics, slot, seen }
  let layout = DEFAULT_LAYOUT;
  let page = 0;
  let snapshot = { sessions: [], pending: [], usage: { raw: null, tokens: null }, activity: [], display: null };
  let online = null;             // not known until the first attempt to reach the bus
  const snapshotText = new Map();  // comparisons made so far for the current snapshot
  // While the editor shows a page wearing a look that is not saved yet, `layout` and `page` are
  // the editor's draft, and what is saved waits here to be put back.
  let saved = null;
  let stagedDrawn = false;       // the grid and the bar have been drawn from a draft
  let displayWatcher = null;     // the editor's Display screen, told when the panel's state changes
  let noting = false;            // diagnostics are being recorded
  let logoWatcher = null;        // the editor's Look screen, told when the owner's logo changes

  // ---- geometry -------------------------------------------------------------------------------

  function fit() {
    const fitScale = Math.min(window.innerWidth / GRID.width, window.innerHeight / GRID.height);
    // A pixel or two to spare is better left in the margin. A pixel short still
    // needs the full reduction or the right edge of the panel will be clipped.
    const scale = fitScale >= 1 && fitScale < 1.001 ? 1 : fitScale;
    const pixels = window.devicePixelRatio || 1;
    const inset = (space) => Math.max(0, Math.round(space * pixels / 2) / pixels);
    panel.style.left = `${inset(window.innerWidth - GRID.width * scale)}px`;
    panel.style.top = `${inset(window.innerHeight - GRID.height * scale)}px`;
    // At native size there must be no transform at all: a transformed layer is drawn as a
    // texture and its text loses its sharpness, even at a scale of exactly one.
    panel.style.transform = scale === 1 ? "none" : `scale(${scale})`;
  }
  window.addEventListener("resize", fit);
  fit();

  function rect(slot) {
    return {
      left: GRID.margin + slot.col * (GRID.cellWidth + GRID.gutter),
      top: GRID.margin + slot.row * (GRID.cellHeight + GRID.gutter),
      width: slot.cols * GRID.cellWidth + (slot.cols - 1) * GRID.gutter,
      height: slot.rows * GRID.cellHeight + (slot.rows - 1) * GRID.gutter,
    };
  }

  /// Whether a widget may be drawn at this many cells. A manifest lists sizes on the 12 by 4
  /// grid; one that also gives `min_size` can be any size from there up, to the half cell.
  function allowed(manifest, cols, rows) {
    if ((manifest.sizes || []).some((size) => size[0] * GRID.per === cols && size[1] * GRID.per === rows)) return true;
    const least = manifest.min_size;
    if (!Array.isArray(least) || least.length !== 2) return false;
    const most = Array.isArray(manifest.max_size) && manifest.max_size.length === 2 ? manifest.max_size : [GRID.cols / GRID.per, GRID.rows / GRID.per];
    // The least size is what the widget needs at the large type; finer type needs less room.
    const scale = arguments.length > 3 ? arguments[3] : scaleOf(pageLook());
    const need = (cells) => Math.max(1, Math.ceil(cells * GRID.per * scale - 0.001));
    return cols >= need(least[0]) && rows >= need(least[1]) && cols <= most[0] * GRID.per && rows <= most[1] * GRID.per;
  }

  /// The fewest cells a widget with a least size needs at a type size, or null if it has none.
  function least(manifest, scale) {
    const size = manifest.min_size;
    if (!Array.isArray(size) || size.length !== 2) return null;
    return size.map((cells) => Math.max(1, Math.ceil(cells * GRID.per * scale - 0.001)));
  }

  /// Anything inside the grid is drawn. Which sizes the editor offers is `allowed`'s business;
  /// a widget made small under a fine type setting must not vanish when the setting changes.
  function fits(slot) {
    return slot.col >= 0 && slot.row >= 0 && slot.cols >= 1 && slot.rows >= 1 && slot.col + slot.cols <= GRID.cols && slot.row + slot.rows <= GRID.rows;
  }

  // ---- widgets --------------------------------------------------------------------------------

  // ---- look ----------------------------------------------------------------------------------

  // How the panel looks is part of the layout: how fine the type is, the colours, whether
  // widgets sit on the page or on cards of their own, what the bar shows and where it is, and
  // what appears when nothing is going on. A page may have a look of its own for the first
  // four; the rest belong to the whole panel.
  const LOOK = {
    density: "large", accent: "amber", accent_hue: 200, surface: "flat", background: "black",
    ambient_minutes: 0, ambient_style: "drift", ambient_clock: "large", ambient_figures: true, ambient_quotes: false, ambient_still: false,
    rail: "bottom", wordmark: true, ambient_button: false, theme: "classic", theme_wording: true, effects: true,
    arrival: "theme", arrival_again: 0, continuous_backdrops: true, backdrop_quality: "normal", backdrop_palette: "Theme",
  };
  const PER_PAGE = ["density", "accent", "accent_hue", "surface", "background"];
  const DENSITY = { large: 1, standard: 0.8, fine: 0.66 };
  const ACCENTS = {
    amber: ["#FFB020", "#FFD27A"], cyan: ["#35D0E8", "#9AE9F5"], green: ["#5FD068", "#A9EBAE"],
    violet: ["#A78BFA", "#D3C5FD"], rose: ["#FF6B8B", "#FFB3C3"], white: ["#F4F5F7", "#FFFFFF"],
  };
  // What sits behind the widgets. The last two are drawn by the panel itself, so widgets are
  // made see-through over them.
  const BACKGROUNDS = {
    black: { colour: "#0B0C0E" },
    graphite: { colour: "#17191E" },
    dusk: { colour: "#0B0C0E", paint: "radial-gradient(120% 150% at 12% -10%, #1C2740 0%, #0E1118 48%, #0B0C0E 100%)" },
    glow: { colour: "#0B0C0E", paint: "radial-gradient(85% 130% at 88% 115%, color-mix(in srgb, var(--wm-accent) 26%, #0B0C0E) 0%, #0B0C0E 70%)" },
  };

  // A theme is the panel's colours and lettering chosen in one go. Each has an accent and a
  // background of its own, used while the look says "theme" for either, so choosing a theme
  // gives the whole of it and the accent or the background can still be changed afterwards.
  // The typefaces a theme names are ones macOS has, so none has to be carried with the app.
  const THEMES = {
    // `arrival` is how a theme says an agent has started to need the owner, unless another way
    // is chosen in Look: Classic draws a line of light across the panel to the card.
    classic: { name: "Classic", surface: "flat", accent: ACCENTS.amber, background: BACKGROUNDS.black, vars: {}, arrival: "sweep" },
    midnight: {
      name: "Midnight", surface: "cards", accent: ["#5CC8FF", "#B5E6FF"], arrival: "ping",
      background: { colour: "#090C13", paint: "radial-gradient(120% 150% at 12% -10%, #17233F 0%, #0C111C 50%, #090C13 100%)" },
      vars: { "--wm-surface": "#121826", "--wm-track": "#1A2233", "--wm-line": "#232D42", "--wm-border": "#34415C", "--wm-mark": "#44516C",
              "--wm-dim": "#7A87A1", "--wm-muted": "#A2AEC4", "--wm-fg": "#EEF2FA" },
      cards: { "--wm-bg": "#0E1320", "--wm-surface": "#161D2D", "--wm-track": "#1E273A", "--wm-line": "#27324A" },
    },
    // Gold on dark leather, with lettering cut like an inscription: the look of a quest log
    // in a fantasy role-playing game. It goes further than colours: tokens.css and each widget
    // carry frames, buttons, bars and textures for it under [data-theme="guildhall"], and
    // `wording` says the widgets have a turn of phrase of their own for it as well.
    guildhall: {
      name: "Guildhall", surface: "cards", accent: ["#F2C14E", "#FFE39A"], wording: true, arrival: "sweep",
      background: { colour: "#120E09", paint: "radial-gradient(110% 140% at 50% -20%, #33261A 0%, #1A130C 55%, #120E09 100%)" },
      vars: { "--wm-surface": "#1F1810", "--wm-track": "#2B2116", "--wm-line": "#4A3922", "--wm-border": "#7A5F3A", "--wm-mark": "#A3906F",
              "--wm-dim": "#B09C79", "--wm-muted": "#CCB996", "--wm-fg": "#F4EAD3",
              "--wm-font-text": '"Palatino", "Palatino Linotype", "Book Antiqua", Georgia, serif',
              "--wm-font-label": '"Baskerville", "Palatino", Georgia, serif' },
      cards: { "--wm-bg": "#150F09", "--wm-surface": "#231A11", "--wm-track": "#2E2317", "--wm-line": "#5A4526" },
    },
  };
  const themeOf = (chosen) => THEMES[chosen.theme] || THEMES.classic;
  const themeId = (chosen) => (THEMES[chosen.theme] ? chosen.theme : "classic");
  const behindOf = (chosen) => (chosen.background === "theme" ? themeOf(chosen).background : BACKGROUNDS[chosen.background] || BACKGROUNDS.black);

  /// The look of a layout as a whole, or of one of its pages.
  function lookOf(whole, index) {
    const own = index === undefined || index === null ? {} : ((whole.pages || [])[index] || {}).look || {};
    const kept = {};
    for (const key of PER_PAGE) if (own[key] !== undefined) kept[key] = own[key];
    return Object.assign({}, LOOK, whole.look || {}, kept);
  }
  const look = () => lookOf(layout, null);
  const pageLook = () => lookOf(layout, page);
  const scaleOf = (chosen) => DENSITY[chosen.density] || 1;

  function accentOf(chosen) {
    if (chosen.accent === "theme") return themeOf(chosen).accent;
    if (chosen.accent === "custom") {
      const hue = Math.max(0, Math.min(360, Number(chosen.accent_hue) || 0));
      return [`hsl(${hue} 92% 62%)`, `hsl(${hue} 96% 80%)`];
    }
    return ACCENTS[chosen.accent] || ACCENTS.amber;
  }

  /// The custom properties that differ from tokens.css for a look.
  function lookVars(chosen) {
    const [accent, pressed] = accentOf(chosen);
    const behind = behindOf(chosen);
    const chosenTheme = themeOf(chosen);
    const vars = Object.assign({}, chosenTheme.vars, { "--wm-accent": accent, "--wm-accent-pressed": pressed, "--wm-bg": behind.colour });
    if (chosen.surface === "cards") Object.assign(vars, chosenTheme.cards || { "--wm-bg": "#121419", "--wm-surface": "#1B1E24", "--wm-track": "#23272E", "--wm-line": "#2C3138" });
    else if (behind.paint) vars["--wm-page"] = "transparent";
    return vars;
  }

  let themedVars = [];      // the custom properties the theme on show has set on this page

  /// The page's own share of the look: its accent, what is behind the widgets, where the bar is.
  /// The editor calls this with a layout that is not saved yet, so a choice in the Look sheet
  /// is seen as it is made; closing the editor without saving puts the saved look back.
  function applyLook(whole = look(), here = pageLook()) {
    const behind = behindOf(here);
    const [accent, pressed] = accentOf(here);
    // The theme's own colours and typefaces, for the host's lettering: the editor, the notices.
    // What an earlier theme set and this one does not goes back to tokens.css.
    const themed = themeOf(here).vars;
    for (const name of themedVars) if (!(name in themed)) document.documentElement.style.removeProperty(name);
    themedVars = Object.keys(themed);
    for (const name of themedVars) document.documentElement.style.setProperty(name, themed[name]);
    // Which theme it is, for the rules in the stylesheets that belong to one theme alone.
    document.documentElement.dataset.theme = themeId(here);
    document.body.dataset.surface = here.surface === "cards" ? "cards" : "flat";
    document.body.dataset.rail = whole.rail === "top" ? "top" : "bottom";
    // The type size, for the host's own lettering: the editor, the notices. As for the bar,
    // it is the whole panel's, whatever the page on show has chosen for itself.
    panel.style.setProperty("--k", String(scaleOf(whole)));
    document.documentElement.style.setProperty("--wm-accent", accent);
    document.documentElement.style.setProperty("--wm-accent-pressed", pressed);
    panel.style.background = here.surface === "cards" ? "" : behind.paint || behind.colour;
    // What is left around the stage in a view of another shape takes the background's plain colour.
    if (here.surface === "cards") panel.style.removeProperty("--wm-around"); else panel.style.setProperty("--wm-around", behind.colour);
  }

  function theme(chosen) {
    chosen = chosen || look();
    const style = getComputedStyle(document.documentElement);
    const vars = lookVars(chosen);
    const read = (name) => vars[name] || style.getPropertyValue(name).trim();
    return {
      // The theme by its id, and whether the widgets are to use its own turn of phrase.
      id: themeId(chosen), wording: themeOf(chosen).wording === true && chosen.theme_wording !== false,
      // Whether the short flourishes play: the owner's choice, and never against "reduce motion".
      effects: effectsOn(chosen),
      // The backdrop itself tracks changes to Reduce Motion, even after the panel has loaded.
      backdrops: chosen.effects !== false && chosen.continuous_backdrops !== false,
      backdropMode: chosen.effects === false || chosen.continuous_backdrops === false ? "off" :
        chosen.backdrop_quality === "low" ? "low" : "normal",
      backdropPalette: chosen.backdrop_palette,
      vars, scale: scaleOf(chosen), style: chosen.surface === "cards" ? "cards" : "flat",
      bg: read("--wm-bg"), surface: read("--wm-surface"), track: read("--wm-track"), line: read("--wm-line"), border: read("--wm-border"),
      dim: read("--wm-dim"), muted: read("--wm-muted"), fg: read("--wm-fg"), accent: read("--wm-accent"), accentPressed: read("--wm-accent-pressed"),
      fontText: read("--wm-font-text"), fontLabel: read("--wm-font-label"), fontMono: read("--wm-font-mono"), tap: 96,
    };
  }

  /// What a frame is told about the look. A widget on the grid gets its page's; the bar and
  /// the Ambient widget get the panel's, at full size, with what else they need to know. Any
  /// other widget on the ambient page gets the panel's as a widget on a page would, and where
  /// widgets lie flat it is see-through, so the backdrop shows behind it.
  function themeFor(frame) {
    if (!frame.ambient && (frame.id !== "rail" && frame.id !== "ambient" || frame.element.parentNode === grid)) return theme(pageLook());
    // The editor's picture of the ambient page wears the look being chosen, not the saved one.
    const whole = frame.look || look();
    if (frame.ambient && frame.id !== "ambient") {
      const worn = theme(whole);
      // It is told where it is: the page already has a picture behind it, and takes no touches.
      worn.ambient = true;
      if (worn.style !== "cards") worn.vars = Object.assign({}, worn.vars, { "--wm-page": "transparent" });
      return worn;
    }
    const logo = snapshot.logo ? `/logo?v=${encodeURIComponent(snapshot.logo)}` : null;
    return Object.assign(theme(whole), { scale: 1, type: scaleOf(whole), logo, wordmark: whole.wordmark !== false, ambientButton: whole.ambient_button === true && manifests.has("ambient") });
  }

  function defaults(manifest) {
    const out = {};
    (manifest.settings || []).forEach((setting) => { out[setting.key] = setting.default; });
    return out;
  }

  function mount(container, id, size, settings, box, slot) {
    const manifest = manifests.get(id);
    if (!manifest) return;
    const element = document.createElement("iframe");
    element.className = "widget";
    element.title = manifest.name || id;
    element.dataset.widget = id;
    // Scripts only: no same-origin access, no forms, no popups, no top navigation.
    element.setAttribute("sandbox", "allow-scripts");
    if (box) Object.assign(element.style, { left: box.left + "px", top: box.top + "px", width: box.width + "px", height: box.height + "px" });
    element.src = `/widgets/${encodeURIComponent(id)}/index.html`;
    container.appendChild(element);
    const frame = { id, manifest, element, size, settings: Object.assign(defaults(manifest), settings || {}), topics: new Map(), slot: slot || null };
    frames.set(element.contentWindow, frame);
    return frame;
  }

  function unmount(container) {
    for (const [source, frame] of frames) {
      if (container.contains(frame.element)) frames.delete(source);
    }
    container.replaceChildren();
  }

  function renderPage() {
    unmount(grid);
    applyLook();
    const current = layout.pages[page] || { widgets: [] };
    for (const slot of current.widgets || []) {
      const manifest = manifests.get(slot.widget);
      if (!manifest || !fits(slot)) continue;
      const box = rect(slot);
      // A widget is told its size in the cells its manifest counts in (halves included) and in pixels.
      mount(grid, slot.widget, { cols: slot.cols / GRID.per, rows: slot.rows / GRID.per, width: box.width, height: box.height }, slot.settings, box, slot);
    }
    publish("pages");
  }

  function renderRail() {
    unmount(rail);
    if (manifests.has("rail")) mount(rail, "rail", { cols: GRID.cols / GRID.per, rows: 0, width: GRID.width, height: GRID.railHeight }, {}, null);
  }

  // ---- data -----------------------------------------------------------------------------------

  function value(topic) {
    switch (topic) {
      case "sessions": return snapshot.sessions || [];
      case "pending": return snapshot.pending || [];
      case "usage": return snapshot.usage || { raw: null, tokens: null };
      case "activity": return snapshot.activity || [];
      case "display": return snapshot.display || null;
      case "clock": return { now: new Date().toISOString() };
      // Which widgets each page holds goes with it, so the bar can find the page with the agents on.
      case "pages": return { pages: layout.pages.map((entry, index) => ({ id: entry.id || String(index), name: entry.name || `Page ${index + 1}`, widgets: (entry.widgets || []).map((slot) => slot.widget) })), current: page };
      // When it stopped answering goes too, as a time, so nothing has to be sent again each second.
      case "status": return { online: online === true, offline_since: offlineSince === null ? null : new Date(offlineSince).toISOString() };
      case "cards": return snapshot.cards || [];
      case "connections": return snapshot.connections || null;
      case "tally": return snapshot.tally || null;
      case "hidden": return snapshot.hidden || [];
      default: if (EXTRA.includes(topic)) return (snapshot.extras && snapshot.extras[topic]) || null;
    }
    return null;
  }

  function post(source, message) {
    // Widget frames have an opaque origin, so the target origin cannot be named.
    source.postMessage(Object.assign({ wm: 1 }, message), "*");
  }

  /// What a widget is given for a topic. The whole text of a request, which can be an entire
  /// file, goes only to the built-in widgets that put it in front of the owner; a widget someone
  /// else wrote gets the short summary it always had.
  function valueFor(frame, topic) {
    const all = value(topic);
    if (topic !== "sessions" && topic !== "pending") return all;
    if (frame.manifest.built_in === true) {
      // The owner's own picture for an agent, where there is one, goes with each of that agent's
      // sessions as the address to draw it from. The stamp on the end changes when the file does.
      const icons = snapshot.agent_icons || {};
      if (topic !== "sessions" || Object.keys(icons).length === 0) return all;
      return all.map((session) => (icons[session.agent] ? Object.assign({}, session, { icon: `/agent-icons/${encodeURIComponent(session.agent)}?v=${encodeURIComponent(icons[session.agent])}` }) : session));
    }
    const short = (action) => { const rest = Object.assign({}, action); delete rest.detail; return rest; };
    if (topic === "pending") return all.map(short);
    return all.map((session) => (session.pending_action ? Object.assign({}, session, { pending_action: short(session.pending_action) }) : session));
  }

  // Compare only topics in use, once per snapshot even if several frames want them. The
  // built-in bar counts states and Ambient counts agents and draws a light per id. A change
  // to a tool or a timestamp needn't copy every session into those frames.
  function textFor(topic, frame) {
    if (LOCAL.includes(topic)) return null;
    let key = topic;
    if (topic === "sessions" && frame.manifest.built_in === true) {
      if (frame.id === "ambient") key = "sessionIds";
      if (frame.id === "rail") key = "sessionStates";
    }
    if (!snapshotText.has(key)) {
      let data = value(topic);
      if (key === "sessionIds") data = data.map(s => s.id);
      if (key === "sessionStates") data = data.map(s => s.state);
      if (key === "sessions") data = [data, snapshot.agent_icons || {}];
      snapshotText.set(key, JSON.stringify(data));
    }
    return snapshotText.get(key);
  }

  // Installed widgets keep receiving every change. Keep drawing behind the opening too,
  // and in off-screen pictures, where the document itself can stay hidden throughout.
  function resting(frame) {
    return frame.manifest.built_in === true && frame.seen === false && opening.hidden && !(document.hidden && window.wingmirrorQuiet);
  }

  function sendSnapshot(source, frame) {
    if (resting(frame)) return;
    for (const [topic, last] of frame.topics) {
      if (last === null) continue;  // clock, pages and status are published separately
      const text = textFor(topic, frame);
      if (text === last) continue;
      frame.topics.set(topic, text);
      post(source, { type: "data", topic, value: valueFor(frame, topic) });
    }
  }

  function publish(topic) {
    for (const [source, frame] of frames) {
      if (topic === "clock" && resting(frame)) {
        // The timeline's axis moves with the clock even when its data is unchanged.
        // After missing ticks, redraw it on reveal instead of waiting another 15 seconds.
        if (frame.topics.get("activity")) frame.topics.set("activity", undefined);
        continue;
      }
      if (!frame.topics.has(topic)) continue;
      // The built-in Ambient clock shows minutes. Keep the shared tick for
      // second hands, but avoid waking this frame 59 extra times a minute.
      if (topic === "clock" && frame.id === "ambient" && frame.manifest.built_in === true) {
        const minute = Math.floor(Date.now() / 60000);
        if (frame.clockMinute === minute) continue;
        frame.clockMinute = minute;
      }
      post(source, { type: "data", topic, value: valueFor(frame, topic) });
    }
  }

  // ---- actions --------------------------------------------------------------------------------

  async function call(method, path, body) {
    if (demoMode) return demo.call(method, path, body);
    // The app gives this page a secret that proves a call is the panel's own. It is captured
    // once and removed from the window; widgets are in frames of their own and never had it.
    const headers = { "Content-Type": "application/json" };
    if (panelToken) headers["X-Wingmirror-Panel"] = panelToken;
    const response = await fetch(path, { method, headers, body: method === "GET" ? undefined : JSON.stringify(body || {}) });
    const text = await response.text();
    const result = text ? JSON.parse(text) : {};
    if (!response.ok) throw Object.assign(new Error(result.error || "http_" + response.status), { reason: result.reason });
    return result;
  }

  // ---- diagnostics ---------------------------------------------------------------------------

  // Off, which is how the panel starts, nothing here runs: no listener is added, no message is
  // sent and no line is written. The bus says in each snapshot whether the owner has switched
  // diagnostics on, and the widgets are told at once, so nothing is loaded again. On, the panel
  // says what each tap landed on and what came of it, in a line that carries the short name the
  // app gave the touch. A widget cannot reach the bus, so its lines come here first: a built-in
  // widget's are passed on under its id, and anyone else's are marked as a widget's own, cut
  // short and kept few.
  let touchName = null;          // the app's name for the touch in hand
  let touches = [];              // the last few touches the app has named, and when: { name, at }
  let taps = null;               // the follower of taps on the panel's own page, while it runs
  let notes = [];                // lines waiting to go to the bus
  let notesTimer = null;
  const NOTE_KINDS = ["tap", "again", "error"];
  // The settings area's buttons whose words are always the same. Any other is named for what
  // sort of control it is, since its words can be a page's name.
  const SETTINGS_WORDS = new Set(["Done", "Save", "Cancel", "Close", "Undo", "Remove", "Rename", "Delete", "More", "Back", "Back to Look", "Same as panel", "Play it", "Defaults", "Back to defaults"]);

  function writeNote(kind, text) {
    if (!noting) return;
    notes.push({ kind, text: String(text).slice(0, 200) });
    if (notes.length > 40) notes.shift();
    if (notesTimer === null) notesTimer = setTimeout(sendNotes, 200);
  }
  function sendNotes() {
    notesTimer = null;
    const lines = notes;
    notes = [];
    // A dozen at a time, so that no one request is more than the bus will take.
    for (let from = 0; noting && from < lines.length; from += 12) call("POST", "/api/diagnostics", { lines: lines.slice(from, from + 12) }).catch(() => {});
  }
  /// A line about a tap, from the page itself or from one of its frames, with the touch's name.
  /// The line is written a moment after the finger lifts, and the next touch may have been
  /// named by then, so the name is the one that was current when this touch began, `age`
  /// milliseconds ago.
  function noteFrom(frame, kind, text, age) {
    const who = frame ? frame.id : "panel";
    const holder = frame || pageTaps;
    const began = performance.now() - (Number(age) > 0 ? Number(age) : 0) + 40;
    const then = touches.filter((entry) => entry.at <= began).pop();
    const name = then ? then.name : touchName;
    if (kind === "tap") { holder.earlier = holder.latest; holder.latest = name; }
    writeNote(kind, `${name || "---"} ${who}: ${String(text).replace("{earlier}", holder.earlier || "the last")}`);
  }
  const pageTaps = { earlier: null, latest: null };
  /// A widget's line. Only a built-in widget can say what a tap came to; anyone else's line is
  /// its own note, under its id, and no more than five in any ten seconds.
  function widgetNote(frame, message) {
    if (!noting || typeof message.text !== "string") return;
    // A built-in widget saying its own code failed is an error like any other.
    if (frame.manifest.built_in === true && message.kind === "widget" && message.text.startsWith("error: ")) return writeNote("error", `${frame.id}: ${message.text.slice(7)}`);
    if (frame.manifest.built_in === true && NOTE_KINDS.includes(message.kind)) {
      if (message.kind === "error") return writeNote("error", `${frame.id}: ${message.text}`);
      return noteFrom(frame, message.kind, message.text, message.age);
    }
    const now = Date.now();
    frame.noted = (frame.noted || []).filter((at) => now - at < 10000);
    if (frame.noted.length >= 5) return;
    frame.noted.push(now);
    writeNote("widget", `${frame.id}: ${message.text.slice(0, 120)}`);
  }
  /// What a control on the panel's own page is called: the covers, and the settings area.
  function pageName(element) {
    const within = (id) => { const holder = document.getElementById(id); return holder && holder.contains(element) ? holder : null; };
    for (const [id, label] of [["locked", "lock cover"], ["blank", "blank cover"], ["ambient", "ambient cover"], ["opening", "opening"]]) {
      const holder = within(id);
      if (holder && !holder.hidden) return { node: holder, label, key: id };
    }
    if (within("editor")) {
      const control = element.closest("button, input, select, [role=slider]");
      if (!control) return { node: document.getElementById("editor"), label: "settings: background", key: "", plain: true };
      const words = (control.textContent || "").trim();
      const kind = control.classList.contains("edit-switch") ? "switch" : control.closest(".edit-seg") ? "choice" : control.tagName === "BUTTON" ? "button" : "field";
      return { node: control, label: `settings: ${control.tagName === "BUTTON" && SETTINGS_WORDS.has(words) ? words : kind}`, key: "" };
    }
    return { node: panel, label: "between widgets", key: "", plain: true };
  }
  const fault = (event) => writeNote("error", `panel: ${window.wingmirrorFault(event)}`);
  function followPage() {
    if (!noting || taps || !window.wingmirrorTaps) return;
    taps = window.wingmirrorTaps({ name: pageName, disabled: (node) => (node.disabled ? "not to be pressed just now" : null), write: (kind, text, age) => noteFrom(null, kind, text, age) });
    // For the settings area, which is a script of its own on this page.
    window.wingmirrorDiagnostics = { why: (reason) => taps && taps.why(reason) };
    window.addEventListener("error", fault);
    window.addEventListener("unhandledrejection", fault);
  }
  function setNoting(on) {
    if (on === noting) return;
    noting = on;
    for (const [source, frame] of frames) post(source, { type: "diagnostics", on, taps: frame.manifest.built_in === true });
    if (on) {
      if (window.wingmirrorTaps) return followPage();
      const script = document.createElement("script");
      script.src = "/web/diagnostics.js";
      script.onload = followPage;
      document.head.append(script);
      return;
    }
    if (taps) taps.stop();
    taps = null;
    touchName = null;
    touches = [];
    notes = [];
    window.wingmirrorDiagnostics = null;
    window.removeEventListener("error", fault);
    window.removeEventListener("unhandledrejection", fault);
  }
  /// The bus's answer to something a tap asked of it, and how long it took. Off, the call is
  /// handed back as it came.
  function timed(frame, what, asking) {
    if (!noting) return asking;
    const began = performance.now(), touch = touchName || "---";
    const say = (outcome) => writeNote("action", `${touch} ${frame.id}: ${what}, ${outcome} after ${Math.round(performance.now() - began)} ms`);
    return asking.then((result) => { say("taken"); return result; }, (error) => {
      const reason = String(error.message || error);
      say(reason === "already_resolved" ? "refused: already answered" : reason === "unknown_action" ? "refused: no such request" : `refused: ${reason.replace(/[^a-z0-9_]/gi, "").slice(0, 40)}`);
      throw error;
    });
  }
  /// A request's id, cut to its last four characters.
  const brief = (id) => `act_…${String(id).slice(-4)}`;

  // ---- effects -------------------------------------------------------------------------------

  // A short flourish across the panel when a request is answered, and one when a session starts
  // to need the owner. A widget cannot draw outside its own frame, so the part that crosses the
  // panel is drawn here, in a layer over the widgets that takes no touches and is empty again
  // when it is over. It is decoration only: an answer has already gone to the bus by the time
  // anything is drawn, and nothing here can hold a touch up.
  const effects = document.getElementById("effects");
  const still = window.matchMedia("(prefers-reduced-motion: reduce)");
  const effectsOn = (chosen) => (chosen || look()).effects !== false && !still.matches;
  // A change in System Settings applies to the widgets already on screen, too. In
  // particular a frame opened under Reduce Motion can become lively without a reload.
  still.addEventListener("change", () => {
    if (still.matches) {
      opening.classList.add("still");
      hushArrivals();
      effects.replaceChildren();
      for (const animation of grid.getAnimations()) animation.cancel();
    }
    for (const [source, frame] of frames) {
      if (frame.ready) post(source, { type: "motion", effects: effectsOn(frame.look) });
    }
  });
  // How long each lasts on the panel, in milliseconds.
  const EFFECTS = { granted: 700, refused: 600, answered: 500, arrival: 650 };
  // The ways of saying a session has started to need the owner, and how long each lasts. A look
  // names one, or leaves it to its theme. The banner is drawn by the bar, in the bar.
  const ARRIVALS = { quiet: 650, sweep: 850, beacon: 1400, ping: 1500, banner: 2800 };
  const arrivalOf = (chosen) => (ARRIVALS[chosen.arrival] ? chosen.arrival : themeOf(chosen).arrival || "quiet");
  const played = { granted: 0, refused: 0, answered: 0, arrival: 0, again: 0 };   // for the checks a picture runs
  let posing = null;        // how far through, 0 to 1, while an effect is held still for a picture
  let posed = null;         // and which arrival is being posed, how
  let previewing = null;    // the look the settings area is trying an arrival in, while it does
  let heardAt = null;       // when the bus was first heard from

  /// Where a built-in widget says something is, in its own frame's pixels, as a place on the
  /// panel. Anything that is not four sensible numbers is no place at all, and a place is kept
  /// inside the frame it came from. A widget someone else wrote has no say in this. It goes by
  /// where the frame is laid out, so it holds while the page is drawn small in the settings area.
  function spotOf(frame, from) {
    if (!from || typeof from !== "object" || frame.manifest.built_in !== true || !frame.element.isConnected) return null;
    const given = ["x", "y", "w", "h"].map((key) => Number(from[key]));
    if (!given.every(Number.isFinite)) return null;
    const holder = frame.element.parentNode;
    const left = holder.offsetLeft + frame.element.offsetLeft, top = holder.offsetTop + frame.element.offsetTop;
    const wide = frame.element.offsetWidth, high = frame.element.offsetHeight;
    const x = Math.max(0, Math.min(wide, given[0])), y = Math.max(0, Math.min(high, given[1]));
    return { x: left + x, y: top + y, w: Math.max(0, Math.min(wide - x, given[2])), h: Math.max(0, Math.min(high - y, given[3])) };
  }
  /// Where the bar counts the sessions that need the owner: what an arrival points at when the
  /// card itself is not on the page being shown.
  const barSpot = () => ({ x: 330, y: rail.offsetTop, w: 420, h: GRID.railHeight });

  /// Whether one of the covers that take the whole panel is up: the lock, the blanked panel or
  /// the opening. Nothing under one can be seen, whatever it is.
  const covered = () => !(lockCover.hidden && blank.hidden && opening.hidden);

  /// Whether anything may be drawn now: never with effects off, over the lock, the blanked
  /// panel, the ambient page or the opening, and in the settings area only when it asks.
  function clearToPlay() {
    if (posing !== null) return true;
    const editing = window.wingmirrorEditor && window.wingmirrorEditor.isOpen();
    return effectsOn(previewing || undefined) && (!editing || previewing !== null) && !covered() && ambient.hidden;
  }

  // ---- what can be seen ----------------------------------------------------------------------

  // A widget is told whether its frame can be seen: as it is made, with everything else it is
  // told then, and again each time the answer changes. Whatever moves in it can then rest while
  // it is covered, which may be for hours. A page's widgets are under the ambient page while
  // that is up, and under the settings area except on its Look screen, which shows the page
  // and the bar themselves, small. The ambient page's own widgets are seen while it is up, and
  // so are those in the settings area's picture of it, unless the page itself is over them.
  function seenBy(frame) {
    if (document.hidden || covered() || !frame.element.isConnected) return false;
    if (ambient.contains(frame.element)) return !ambient.hidden;
    if (!ambient.hidden) return false;
    const editor = window.wingmirrorEditor;
    if (!editor || !editor.isOpen()) return true;
    return editor.showsPage() || (frame.element.parentNode !== grid && frame.element.parentNode !== rail);
  }
  /// Tells each widget whose answer has changed. Called wherever a cover goes up or comes down.
  function tellSeen() {
    for (const [source, frame] of frames) {
      if (!frame.ready) continue;
      const seen = seenBy(frame);
      if (seen === frame.seen) continue;
      frame.seen = seen;
      // Bring the widget straight to the latest values before it restarts its timers.
      if (seen && frame.manifest.built_in === true) sendSnapshot(source, frame);
      post(source, { type: "seen", seen });
    }
  }
  document.addEventListener("visibilitychange", tellSeen);

  /// Draws one. `spot` is the card it is about, in panel pixels; `more` says which arrival it
  /// is and whether it is the gentler one that reminds. No more than four play at once.
  function playEffect(kind, spot, more) {
    // It is decoration: whatever goes wrong in drawing it is no concern of the answer it follows.
    try { return drawEffect(kind, spot, more || {}); } catch (error) { return false; }
  }
  function drawEffect(kind, spot, more) {
    if (!EFFECTS[kind] || !spot || !clearToPlay() || (posing === null && effects.childElementCount >= 4)) return false;
    const arrival = kind === "arrival";
    const style = arrival ? (ARRIVALS[more.style] ? more.style : arrivalOf(previewing || look())) : null;
    const lasts = arrival ? ARRIVALS[style] : EFFECTS[kind];
    played[arrival && more.soft ? "again" : kind] += 1;
    const x = spot.x + spot.w / 2, y = spot.y + spot.h / 2;
    const node = document.createElement("div");
    node.className = `fx ${kind}` + (arrival ? ` s-${style}` : "") + (more.soft ? " soft" : "");
    // How far the furthest corner of the panel is: a wave that crosses the panel goes that far.
    const reach = Math.hypot(Math.max(x, GRID.width - x), Math.max(y, GRID.height - y));
    node.style.cssText = `left:${x.toFixed(1)}px;top:${y.toFixed(1)}px;--x:${x.toFixed(1)}px;--y:${y.toFixed(1)}px;--reach:${(reach / 256).toFixed(2)};--ms:${lasts}ms`;
    const part = (cls) => { const piece = document.createElement("i"); piece.className = cls; node.append(piece); return piece; };
    if (kind === "refused") part("dim");
    if (style === "sweep") {
      // The light comes in from whichever side of the panel is further from the card.
      const right = x < GRID.width / 2;
      const from = right ? GRID.width + 400 - x : -400 - x;
      for (const cls of ["sweep", "sweep late"]) part(cls).style.cssText = `--from:${from.toFixed(0)}px;--dir:${right ? -1 : 1}`;
    }
    if (style === "beacon") part("edge");
    if (style === "ping") for (let index = 0; index < 3; index += 1) part("ring").style.animationDelay = `${index * 240}ms`;
    if (!arrival || style === "quiet" || style === "banner") part("wave");
    if (style === "banner") {
      // The words are the bar's to draw, in its own frame: whose session, and what kind of
      // thing it wants. Never the request itself.
      for (const [source, frame] of frames) if (frame.id === "rail" && frame.element.parentNode === rail) post(source, { type: "effect", kind: "banner", who: more.who, what: more.what, soft: more.soft === true, at: posing === null ? undefined : posing });
    }
    if (kind === "granted" && themeId(look()) === "guildhall") {
      part("wave late");
      // Sparks thrown out from the card, further along the panel than up and down it.
      for (let index = 0; index < 26; index += 1) {
        const turn = (index / 26) * 6.283 + (index % 3) * 0.21, far = 260 + ((index * 7919) % 1000) * 1.1;
        const spark = part("spark");
        spark.style.cssText = `--dx:${(Math.cos(turn) * far).toFixed(0)}px;--dy:${(Math.sin(turn) * far * 0.3 - 40).toFixed(0)}px;animation-delay:${(index % 5) * 18}ms`;
      }
    }
    effects.append(node);
    if (posing !== null) {
      // Held where it has got to, for a picture.
      for (const moving of node.getAnimations({ subtree: true })) { moving.pause(); moving.currentTime = posing * lasts; }
    } else {
      setTimeout(() => node.remove(), lasts + 120);
    }
    return true;
  }

  // ---- a session starts to need the owner ------------------------------------------------------

  // The panel says so once, in the way the look chooses, when a request arrives or a session
  // begins to wait for a reply: not again when anything is drawn again, and not for what was
  // already waiting when the panel opened. It is noticed here, from what the bus says, so it is
  // said whichever page is on show. The widgets are then asked where that session's card is,
  // and if none has it on show the bar's count stands in for it.
  const NEEDS = { approval: ["needs approval", "awaits your word"], question: ["has a question", "has a question"], input: ["needs input", "seeks counsel"] };
  const waiting = new Map();    // session id -> the request it was last seen waiting on
  const locating = new Map();   // session id -> an arrival waiting to hear where its card is
  let wereAsking = 0;           // how many sessions needed the owner at the last word from the bus
  let remindedAt = 0;           // when the owner was last told, or told again
  let remindEvery = null;       // seconds between reminders, when a check sets its own
  const asking = () => (snapshot.sessions || []).filter((s) => !s.stale && (s.state === "waiting_permission" || s.state === "needs_input"));

  function noteArrivals() {
    const opened = heardAt === null || Date.now() - heardAt < 1500;
    const here = new Set();
    for (const s of snapshot.sessions || []) {
      if (s.state !== "waiting_permission" && s.state !== "needs_input") continue;
      here.add(s.id);
      const key = s.pending_action ? s.pending_action.id : "waiting";
      const was = waiting.get(s.id);
      if (was === key) continue;
      waiting.set(s.id, key);
      // A session can be said to be waiting a moment before its request is attached, or keep
      // waiting a moment after: that is one thing to say, not two.
      if (was !== undefined && (was === "waiting" || key === "waiting")) continue;
      remindedAt = Date.now();
      if (!opened && !s.stale) announce(s, false, false);
    }
    for (const id of Array.from(waiting.keys())) if (!here.has(id)) waiting.delete(id);
    // Answered, all of them: whatever is still being said stops. Only as the last one goes, so
    // nothing is done while nobody is asking.
    if (here.size === 0 && wereAsking > 0 && posing === null) hushArrivals();
    wereAsking = here.size;
  }

  function hushArrivals() {
    for (const open of locating.values()) clearTimeout(open.timer);
    locating.clear();
    for (const node of Array.from(effects.querySelectorAll(".fx.arrival"))) node.remove();
    for (const [source, frame] of frames) if (frame.id === "rail" && frame.element.parentNode === rail) post(source, { type: "effect", kind: "banner", clear: true });
  }

  /// Says it for one session. `soft` is the reminder; `any` lets a widget point at whichever
  /// card it has, for the settings area trying a style out.
  function announce(s, soft, any) {
    if (!clearToPlay()) return false;
    const chosen = previewing || look();
    const need = s.pending_action && (s.pending_action.choices || []).length ? "question" : s.state === "needs_input" ? "input" : "approval";
    const worded = themeOf(chosen).wording === true && chosen.theme_wording !== false;
    const open = { style: arrivalOf(chosen), soft, who: String(s.project || "An agent").slice(0, 60), what: NEEDS[need][worded ? 1 : 0] };
    const key = String(s.id || "");
    if (locating.has(key)) clearTimeout(locating.get(key).timer);
    // A quarter of a second for a widget to say where the card is.
    open.timer = setTimeout(() => { locating.delete(key); playEffect("arrival", barSpot(), open); }, 250);
    locating.set(key, open);
    for (const [source, frame] of frames) {
      if (frame.manifest.built_in === true && frame.element.parentNode === grid) post(source, { type: "effect", kind: "arrival", session: key, any: any === true });
    }
    return true;
  }

  /// While a request waits unanswered the owner can be told again, more gently, every so often:
  /// one clock for the whole panel, looked at once a second, so reminders can never pile up.
  /// It says nothing with effects off or anything covering the panel, and stops with the last
  /// request.
  function remind() {
    const every = remindEvery !== null ? remindEvery : Number(look().arrival_again) || 0;
    if (!(every > 0) || Date.now() - remindedAt < every * 1000 || !clearToPlay() || previewing !== null) return;
    const left = asking().sort((a, b) => Date.parse((a.pending_action || {}).created_at || a.state_since) - Date.parse((b.pending_action || {}).created_at || b.state_since));
    if (left.length === 0) return;
    remindedAt = Date.now();
    announce(left[0], true, false);
  }

  /// The settings area trying an arrival out on its picture of the page, in a look not saved yet.
  function previewArrival(chosen) {
    if (!effectsOn(chosen)) return;
    hushArrivals();
    previewing = chosen;
    const sample = asking()[0] || (snapshot.sessions || [])[0] || { id: "", project: "orders-api", state: "waiting_permission" };
    announce(sample, false, true);
    setTimeout(() => { previewing = null; }, 400);
  }

  const ACTIONS = {
    async resolve_pending(params, frame) {
      if (typeof params.id !== "string" || !/^act_[a-z0-9]+$/.test(params.id)) throw new Error("bad_id");
      if (params.behavior !== "allow" && params.behavior !== "deny") throw new Error("bad_behavior");
      const result = await timed(frame, `${params.behavior} ${brief(params.id)}`, call("POST", `/api/actions/${params.id}`, { behavior: params.behavior }));
      // Only now that the bus has taken the answer, and only as decoration.
      playEffect(params.behavior === "allow" ? "granted" : "refused", spotOf(frame, params.from));
      return result;
    },
    play_effect(params, frame) {
      // A built-in widget saying a request has just arrived at one of its cards. It draws
      // nothing but the flourish, and from any other widget it is refused.
      if (frame.manifest.built_in !== true) throw new Error("not_allowed");
      // While a picture is being posed the widget names the effect.
      if (posing !== null) return Object.assign({ played: playEffect(String(params.kind), spotOf(frame, params.rect), posed || {}) }, posed ? { style: posed.style, soft: posed.soft === true } : {});
      // Otherwise only an arrival comes this way, since the answers are known here at first
      // hand, and only as the answer to the panel asking where a session's card is.
      if (params.kind !== "arrival") throw new Error("bad_kind");
      const key = String(params.session || "");
      const open = locating.get(key);
      if (!open) return { played: false };
      clearTimeout(open.timer);
      locating.delete(key);
      // The widget is told whether it was drawn and how, and draws its own part to match.
      return { played: playEffect("arrival", spotOf(frame, params.rect) || barSpot(), open), style: open.style, soft: open.soft === true };
    },
    open_terminal(params) {
      if (typeof params.session_id !== "string") throw new Error("bad_session");
      return call("POST", "/api/actions/open_terminal", { session_id: params.session_id });
    },
    hide_session(params) {
      // Takes a session's card off the panel until the session next does something.
      if (typeof params.session_id !== "string") throw new Error("bad_session");
      return call("POST", "/api/actions/hide_session", { session_id: params.session_id });
    },
    show_hidden(params) {
      // Brings back the cards that were hidden: the one named, or all of them.
      if (params.session_id !== undefined && typeof params.session_id !== "string") throw new Error("bad_session");
      return call("POST", "/api/actions/show_hidden", params.session_id === undefined ? {} : { session_id: params.session_id });
    },
    end_session(params) {
      // Stops the session's own process on the Mac.
      if (typeof params.session_id !== "string") throw new Error("bad_session");
      return call("POST", "/api/actions/end_session", { session_id: params.session_id });
    },
    show_page(params, frame) {
      const index = Number(params.index);
      if (!Number.isInteger(index) || index < 0 || index >= layout.pages.length) throw new Error("bad_page");
      if (index !== page) {
        page = index;
        renderPage();
        // A short fade on the grid alone. The rail stays anchored and the new
        // page takes taps in its final position from its very first frame.
        // A snapshot selects a page directly, without a widget or a running animation clock.
        if (frame && clearToPlay()) grid.animate([{ opacity: 0.42 }, { opacity: 1 }],
          { duration: 180, easing: "cubic-bezier(0.18, 0.68, 0.25, 1)" });
      }
      return {};
    },
    async answer_pending(params, frame) {
      // An agent's question, answered with one of the choices it came with, by its place.
      if (typeof params.id !== "string" || !/^act_[a-z0-9]+$/.test(params.id)) throw new Error("bad_id");
      if (!Number.isInteger(params.index) || params.index < 0 || params.index > 3) throw new Error("bad_choice");
      const result = await timed(frame, `answer ${params.index + 1} ${brief(params.id)}`, call("POST", `/api/actions/${params.id}`, { choice: params.index }));
      playEffect("answered", spotOf(frame, params.from));
      return result;
    },
    dismiss_card(params) {
      if (typeof params.id !== "string" || params.id.length > 120) throw new Error("bad_id");
      return call("POST", "/api/actions/dismiss_card", { id: params.id });
    },
    run_action(params) {
      // One of the owner's own actions, by its id. What it does is defined on the Mac.
      if (typeof params.id !== "string" || !/^[a-z0-9][a-z0-9-]{0,39}$/.test(params.id)) throw new Error("bad_id");
      return call("POST", "/api/actions/run_action", { id: params.id });
    },
    show_ambient() {
      showAmbient(true);
      return {};
    },
    set_display(params) {
      const change = {};
      if (params.brightness !== undefined) {
        if (!Number.isInteger(params.brightness)) throw new Error("bad_brightness");
        change.brightness = params.brightness;
      }
      if (params.power !== undefined) {
        if (!["on", "blank", "standby"].includes(params.power)) throw new Error("bad_power");
        change.power = params.power;
      }
      return call("PUT", "/api/display", change);
    },
    edit_layout() {
      window.wingmirrorEditor.open();
      return {};
    },
    async remember(params, frame) {
      // Something small a widget wants back the next time it is drawn, such as the order its
      // cards were left in. It is kept with the widget's own place in the layout and nowhere
      // else, and comes back to it as `settings.remembered`.
      if (!frame.slot) throw new Error("no_place");
      if (window.wingmirrorEditor && window.wingmirrorEditor.isOpen()) throw new Error("editing");
      const text = JSON.stringify(params.value === undefined ? null : params.value);
      if (text.length > 4000) throw new Error("too_large");
      const value = JSON.parse(text);
      const previous = frame.slot.settings;
      const proposed = Object.assign({}, previous, { remembered: value });
      frame.slot.settings = proposed;
      try {
        await call("PUT", "/api/layout", layout);
        frame.settings.remembered = value;
      } catch (error) {
        if (frame.slot.settings === proposed) frame.slot.settings = previous;
        throw error;
      }
      return {};
    },
  };

  window.addEventListener("message", async (event) => {
    // Only frames this page created are heard, and each only within its own manifest.
    const frame = frames.get(event.source);
    const message = event.data;
    if (!frame || !message || message.wm !== 1) return;
    switch (message.type) {
      case "ready":
        frame.seen = seenBy(frame);
        post(event.source, { type: "init", size: frame.size, settings: frame.settings, theme: themeFor(frame), seen: frame.seen, diagnostics: { on: noting, taps: frame.manifest.built_in === true } });
        frame.ready = true;
        settleOpening();
        break;
      case "subscribe":
        if (!(TOPICS.includes(message.topic) || EXTRA.includes(message.topic)) || !(frame.manifest.data || []).includes(message.topic)) return;
        frame.topics.set(message.topic, textFor(message.topic, frame));
        post(event.source, { type: "data", topic: message.topic, value: valueFor(frame, message.topic) });
        break;
      case "note":
        widgetNote(frame, message);
        break;
      case "action": {
        const reply = (extra) => post(event.source, Object.assign({ type: "action_result", request: message.request }, extra));
        // On the ambient page a widget is there to be looked at. It is granted nothing at all,
        // whatever its manifest lists and whoever wrote it: not an answer, not a page, not a note
        // to itself. The same goes for the settings area's picture of that page.
        if (frame.ambient) {
          reply({ ok: false, error: "not_allowed" });
          return;
        }
        const listed = Object.prototype.hasOwnProperty.call(ACTIONS, message.name) && (frame.manifest.actions || []).includes(message.name);
        // Actions that reach outside the panel are for built-in widgets only. A widget someone
        // dropped into the widgets folder cannot approve a command just by listing the action.
        const granted = !GUARDED.includes(message.name) || frame.manifest.built_in === true || (frame.manifest.granted || []).includes(message.name);
        if (!listed || !granted) {
          reply({ ok: false, error: "not_allowed" });
          return;
        }
        try {
          // An editor preview may outlive a revoked grant. Ask the bus about
          // this exact widget revision even when its frame has not redrawn.
          if (GUARDED.includes(message.name) && !frame.manifest.built_in) {
            await call("POST", "/api/widgets/" + encodeURIComponent(frame.id) + "/check",
              { action: message.name, revision: frame.manifest.revision });
            if (frames.get(event.source) !== frame || frame.manifest !== manifests.get(frame.id)) throw new Error("not_allowed");
          }
          reply({ ok: true, result: await ACTIONS[message.name](message.params || {}, frame) });
        } catch (error) {
          reply({ ok: false, error: String(error.message || error) });
        }
        break;
      }
    }
  });

  // ---- the ambient page ----------------------------------------------------------------------

  // After the chosen number of quiet minutes (no session at work, none needing you) the ambient
  // page takes the whole panel. A touch sends it away for another such stretch; a session
  // starting work or needing you sends it away at once.
  //
  // The default Ambient widget draws the whole scene in a single frame. Arranged pages
  // can place the clock anywhere, so they get a separate full-size backdrop beneath the
  // widgets the owner has placed. The widgets go on the same 24 by 8 cells
  // as any page, set in the middle of the panel's height since there is no bar here. One that
  // covers every cell is drawn to the panel's edges. None of them can be touched, and none is
  // granted any action.
  let quietSince = null;
  let asked = false;   // shown because someone asked for it, not because the time came
  const ambientSize = () => ({ cols: GRID.cols / GRID.per, rows: GRID.rows / GRID.per, width: GRID.width, height: GRID.height });
  const ambientSettings = (chosen) => ({ style: chosen.ambient_style, clock: chosen.ambient_clock, figures: chosen.ambient_figures !== false, quotes: chosen.ambient_quotes === true, still: chosen.ambient_still === true });
  const fullPanel = slot => slot.col === 0 && slot.row === 0 && slot.cols === GRID.cols && slot.rows === GRID.rows;
  const ambientRect = (slot) => {
    if (fullPanel(slot)) return { left: 0, top: 0, width: GRID.width, height: GRID.height };
    const box = rect(slot);
    // The cells are the ones a page has above its bar; with no bar they stand half its height lower.
    return Object.assign(box, { top: box.top + GRID.railHeight / 2 });
  };
  /// Draws the ambient page of a layout into `container`: the backdrop, then what is placed.
  /// `whole` may be a layout that is not saved yet, which is how the settings area shows the
  /// page as it will be.
  function drawAmbient(container, whole) {
    unmount(container);
    if (!manifests.has("ambient")) return false;
    const chosen = lookOf(whole, null);
    const sheet = document.createElement("div");
    sheet.className = "ambient-page";
    sheet.dataset.surface = chosen.surface === "cards" ? "cards" : "flat";
    container.append(sheet);
    const put = (id, size, settings, box) => {
      const frame = mount(sheet, id, size, settings, box, null);
      if (!frame) return null;
      // Nothing here takes a touch or the keyboard, and nothing here may ask for an action.
      frame.ambient = true;
      frame.look = chosen;
      frame.element.setAttribute("tabindex", "-1");
      frame.element.inert = true;
      return frame;
    };
    // Avoid a second transparent 2560 × 720 web surface, a second SDK and duplicate
    // deliveries when there is just the standard full-panel clock over the artwork.
    const slots = ambientOf(whole).widgets;
    const single = slots.length === 1 && slots[0].widget === "ambient" && fullPanel(slots[0]);
    const settings = single ? ambientSettings(chosen) : Object.assign(ambientSettings(chosen), { layer: "backdrop" });
    put("ambient", ambientSize(), settings, null).element.classList.add("layer");
    if (single) return true;
    for (const slot of slots) {
      if (!manifests.has(slot.widget) || slot.widget === "rail" || !fits(slot)) continue;
      const box = ambientRect(slot);
      const size = { cols: slot.cols / GRID.per, rows: slot.rows / GRID.per, width: box.width, height: box.height };
      // The Ambient widget's own choices are the look's, set under Display, wherever it stands.
      put(slot.widget, size, slot.widget === "ambient" ? Object.assign(ambientSettings(chosen), { layer: "face" }) : slot.settings, box);
    }
    return true;
  }
  /// `whole` is a layout that is not saved yet: the editor showing the ambient page as it will be.
  function showAmbient(byRequest, whole) {
    if (byRequest === true) asked = true;
    if (!ambient.hidden || !drawAmbient(ambient, whole || layout)) return;
    const cover = document.createElement("div");
    cover.className = "cover";
    for (const kind of ["mousedown", "pointerdown", "touchstart"]) {
      cover.addEventListener(kind, (event) => { event.preventDefault(); event.stopPropagation(); if (taps) taps.why("sent the ambient page away"); quietSince = Date.now(); hideAmbient(); });
    }
    ambient.append(cover);
    ambient.hidden = false;
    tellSeen();
  }
  function hideAmbient() {
    asked = false;
    if (ambient.hidden) return;
    ambient.hidden = true;
    unmount(ambient);
    tellSeen();
  }
  function checkAmbient() {
    const live = (snapshot.sessions || []).filter((s) => !s.stale);
    const needed = live.some((s) => ["waiting_permission", "needs_input"].includes(s.state));
    const busy = needed || live.some((s) => s.state === "running");
    // The command-line request is consumed once. Never cover a pending decision
    // or open the clock later because the panel was locked or disconnected.
    if (window.wingmirrorStartAmbient && opening.hidden) {
      window.wingmirrorStartAmbient = false;
      if (online && !needed && !snapshot.pending?.length && !covered() && !document.hidden
          && !window.wingmirrorEditor?.isOpen()) showAmbient(true);
    }
    // A session at work sends away a page that came by itself, but not one that was asked for:
    // that one stays until it is touched or an agent needs the owner.
    if (needed || online !== true || (busy && !asked)) { quietSince = null; return hideAmbient(); }
    if (busy) { quietSince = null; return; }
    if (quietSince === null) quietSince = Date.now();
    const minutes = Number(look().ambient_minutes) || 0;
    const editing = window.wingmirrorEditor && window.wingmirrorEditor.isOpen();
    if (minutes > 0 && !editing && Date.now() - quietSince >= minutes * 60000) showAmbient();
    // One that was asked for stays until it is touched, the editor's own "Show ambient now" included.
    else if (!asked && (editing || minutes <= 0)) hideAmbient();
  }

  // ---- the Mac is locked ---------------------------------------------------------------------

  // The app says when the Mac locks and unlocks. While it is locked a black cover sits over
  // everything and swallows every touch; the app also stops delivering touches at all.
  const lockCover = document.getElementById("locked");
  function setLocked(now) { lockCover.hidden = !now; tellSeen(); }
  for (const kind of ["mousedown", "pointerdown", "touchstart", "click"]) {
    lockCover.addEventListener(kind, (event) => { event.preventDefault(); event.stopPropagation(); if (taps) taps.why("ignored: the Mac is locked"); });
  }
  if (window.wingmirrorLocked) setLocked(true);

  // ---- bus ------------------------------------------------------------------------------------

  // While the app on the Mac cannot be reached the cover says so in plain words: that the panel
  // is trying again and for how long it has had no answer, and, after a minute, what to do.
  // The page's own faces are fetched as it opens, not when lettering first asks for them. The
  // first to ask is often this cover, at the one moment the app cannot serve a file, and a
  // face that failed is not tried again: the cover, and the settings area after it, would be
  // set in whatever the Mac has until the panel was loaded afresh.
  if (document.fonts) for (const face of Array.from(document.fonts)) if (face.status === "unloaded") face.load().catch(() => {});
  let offlineSince = null;      // when the bus stopped answering
  let offlineTimer = null;
  const lasted = (seconds) => (seconds < 60 ? `${seconds} second${seconds === 1 ? "" : "s"}` : `${Math.floor(seconds / 60)} minute${seconds < 120 ? "" : "s"}`);
  function sayOffline() {
    if (offlineSince === null) return;
    const seconds = Math.max(0, Math.round((Date.now() - offlineSince) / 1000));
    document.getElementById("offline-for").textContent = seconds < 3 ? "Trying again" : `Trying again · no answer for ${lasted(seconds)}`;
    document.getElementById("offline-open").hidden = seconds < 60;
  }
  function setOnline(next) {
    if (online === next) return;
    online = next;
    offline.hidden = online;
    clearInterval(offlineTimer);
    offlineTimer = null;
    offlineSince = online ? null : Date.now();
    if (!online) { sayOffline(); offlineTimer = setInterval(sayOffline, 1000); }
    publish("status");
  }

  function showSnapshot(state) {
    setOnline(true);
    const logoBefore = snapshot.logo;
    const displayBefore = snapshot.display;
    snapshot = state;
    snapshotText.clear();
    if (!heardFromBus) { heardFromBus = true; heardAt = Date.now(); settleOpening(); }
    // The rail may have finished loading before the first snapshot supplied a saved logo.
    if ((snapshot.logo || null) !== (logoBefore || null)) { renderRail(); if (logoWatcher) logoWatcher(); }
    // A widget was added, changed or removed, or a grant changed: load the list again and redraw.
    if (!demoMode && snapshot.widgets_version !== loadedVersion) reloadWidgets();
    if (displayBefore?.power !== snapshot.display?.power) {
      blank.hidden = !(snapshot.display && snapshot.display.power !== "on");
      tellSeen();
    }
    setNoting(snapshot.diagnostics === true);
    for (const [source, frame] of frames) sendSnapshot(source, frame);
    if (displayWatcher && JSON.stringify(displayBefore) !== JSON.stringify(snapshot.display)) displayWatcher(value("display"));
    checkAmbient();
    noteArrivals();
  }

  let retry = 500;
  function connect() {
    // The stream carries what the agents are asking to run, so it opens only for the panel:
    // a page cannot set a header on a WebSocket, and the secret goes as a subprotocol instead.
    const socket = panelToken ? new WebSocket(`ws://${location.host}/api/stream`, ["wingmirror", panelToken]) : new WebSocket(`ws://${location.host}/api/stream`);
    // A half-open stream can miss both updates and the close event. The
    // bus sends a tick every five seconds even with no session activity.
    let watchdog;
    function arm() {
      clearTimeout(watchdog);
      watchdog = setTimeout(() => {
        setOnline(false);
        socket.close();
      }, 20000);
    }
    arm();
    socket.onmessage = (event) => {
      const frame = JSON.parse(event.data);
      if (frame.type !== "snapshot" && frame.type !== "tick") return;
      arm();
      if (frame.type !== "snapshot") return;
      retry = 500;
      showSnapshot(frame.state);
    };
    socket.onclose = () => {
      clearTimeout(watchdog);
      setOnline(false);
      setTimeout(connect, retry);
      retry = Math.min(retry * 2, 5000);
    };
    socket.onerror = () => socket.close();
  }

  // Any touch or click on the black page wakes the panel and goes no further.
  let waking = false;
  for (const kind of ["mousedown", "pointerdown", "touchstart"]) {
    blank.addEventListener(kind, (event) => {
      event.preventDefault();
      event.stopPropagation();
      if (taps) taps.why("woke the panel");
      if (waking) return;
      waking = true;
      call("PUT", "/api/display", { power: "on" }).catch(() => {}).finally(() => { waking = false; });
    });
  }

  // ---- the opening ----------------------------------------------------------------------------

  // The panel opens behind its mark. The mark stays for as long as it takes to draw, and then
  // until every widget on show has loaded and the first word from the bus has arrived, so the
  // page is whole when it is first seen. It never waits long: a widget that will not load does
  // not hold the rest of the panel back.
  const opening = document.getElementById("opening");
  const openedAt = Date.now();
  let openingHeld = false;      // kept up, for a picture of it
  let heardFromBus = false;
  function endOpening() {
    if (opening.hidden || opening.classList.contains("leaving") || openingHeld) return;
    opening.classList.add("leaving");
    const finish = () => {
      if (openingHeld) return;
      opening.hidden = true; tellSeen();
    };
    if (opening.classList.contains("still")) finish();
    else setTimeout(finish, 500);
  }
  function settleOpening() {
    if (opening.hidden || openingHeld) return;
    const all = Array.from(frames.values());
    if (!heardFromBus || all.length === 0 || !all.every((frame) => frame.ready)) return;
    // A moment for the widgets to draw what they were just given.
    setTimeout(endOpening, Math.max(250, 2000 - (Date.now() - openedAt)));
  }
  // A check or a picture of the panel wants the panel, not its opening.
  if (window.wingmirrorQuiet) opening.hidden = true;
  else setTimeout(endOpening, 5000);

  let loadedVersion;
  let loadingWidgets = false;
  async function loadWidgets() {
    const listed = await call("GET", "/api/widgets");
    manifests.clear();
    for (const manifest of listed.widgets || []) manifests.set(manifest.id, manifest);
    loadedVersion = listed.widgets_version;
  }

  async function reloadWidgets() {
    if (loadingWidgets) return;
    loadingWidgets = true;
    try {
      await loadWidgets();
      // No older frame inherits new grants. Defer the redraw while editing.
      if (window.wingmirrorEditor && window.wingmirrorEditor.isOpen()) stagedDrawn = true;
      else renderPage();
    } catch (_) {
      // A transient failure must not leave a stale list for the whole run.
      setTimeout(reloadWidgets, 2000);
      return;
    } finally { loadingWidgets = false; }
    if (snapshot.widgets_version > loadedVersion) reloadWidgets();
  }

  async function loadLiveLayout() {
    await loadWidgets();
    const saved = await (await fetch("/api/layout")).json();
    if (Array.isArray(saved.pages) && saved.pages.length > 0) layout = onThisGrid(saved);
    // A look chosen, or an ambient page arranged, before any page was still counts, over the
    // pages the panel starts with.
    else if (saved.look || saved.ambient) {
      const kept = onThisGrid(saved);
      layout = Object.assign({}, DEFAULT_LAYOUT, kept.look ? { look: kept.look } : {}, kept.ambient ? { ambient: kept.ambient } : {});
    }
  }

  async function loadDemo() {
    // Only packaged resources. In particular, never load a saved layout, an
    // installed widget, the owner's pictures or the session stream here.
    const script = document.createElement("script");
    script.src = "/web/demo-data.js";
    await new Promise((resolve, reject) => {
      script.onload = resolve;
      script.onerror = reject;
      document.head.appendChild(script);
    });
    const response = await fetch("/api/widgets/demo");
    if (!response.ok) throw new Error("demo_unavailable");
    const { widgets } = await response.json();
    for (const widget of widgets) {
      if (widget.built_in === true) manifests.set(widget.id, widget);
    }
    const data = window.WingmirrorDemo.create();
    const hidden = new Set();
    const ended = new Set();
    const dismissed = new Set();
    const slot = (widget, col, cols, settings = {}) => ({ widget, col, row: 0, cols, rows: 8, settings });
    layout = {
      grid: GRID.cols,
      pages: DEFAULT_LAYOUT.pages.concat([
        { id: "store", name: "Store", widgets: [slot("shopify", 0, 12), slot("agents", 12, 12, { columns: 3 })] },
        { id: "desk", name: "Desk", widgets: [slot("git", 0, 10), slot("system", 10, 7), slot("figures", 17, 7)] },
      ]),
    };

    function refresh() {
      const state = data.snapshot(Date.now());
      state.hidden = state.sessions.filter(s => hidden.has(s.id));
      state.sessions = state.sessions.filter(s => !hidden.has(s.id) && !ended.has(s.id));
      const pending = new Set(state.sessions.map(s => s.pending_action?.id));
      state.pending = state.pending.filter(action => pending.has(action.id));
      state.cards = (state.cards || []).filter(card => !dismissed.has(card.id));
      showSnapshot(state);
    }

    // Demo decisions change only our in-memory examples. Nothing, including
    // unknown future actions, passes through to the app or to a physical display.
    function act(method, path, body) {
      if (method === "PUT" && path === "/api/layout") return JSON.parse(JSON.stringify(body));
      if (method !== "POST") throw new Error("unavailable_in_demo");
      const match = /^\/api\/actions\/(act_[a-z0-9]+)$/.exec(path);
      if (match) {
        const ok = Number.isInteger(body.choice) ? data.answer(match[1], body.choice, Date.now())
          : data.resolve(match[1], body.behavior, Date.now());
        if (!ok) throw new Error("no_longer_pending");
      } else if (path === "/api/actions/hide_session") hidden.add(body.session_id);
      else if (path === "/api/actions/show_hidden") {
        if (body.session_id === undefined) hidden.clear();
        else hidden.delete(body.session_id);
      } else if (path === "/api/actions/end_session") ended.add(body.session_id);
      else if (path === "/api/actions/dismiss_card") dismissed.add(body.id);
      else throw new Error("unavailable_in_demo");
      refresh();
      return {};
    }
    demo = { call: act, refresh };
  }

  async function start() {
    if (demoMode) await loadDemo();
    else await loadLiveLayout();
    applyLook();
    // The owner's own name or logo is on the bar; the opening then shows the mark alone.
    opening.classList.toggle("plain", look().wordmark === false);
    if (!effectsOn()) opening.classList.add("still");
    renderRail();
    renderPage();
    if (demoMode) {
      demo.refresh();
      setInterval(demo.refresh, 2000);
    } else connect();
    setInterval(() => { publish("clock"); checkAmbient(); remind(); }, 1000);
  }

  // Kept for the checks the app runs against the page; widgets cannot reach it.
  // For the layout editor, which is part of this page. Widgets are sandboxed and cannot see it.
  window.wingmirrorHost = {
    grid: GRID,
    manifests,
    rect,
    layout: () => (saved ? saved.layout : layout),
    page: () => (saved ? saved.page : page),
    redraw: () => renderPage(),
    preview: (draft, index) => applyLook(lookOf(draft, null), lookOf(draft, index)),
    previewArrival: (draft) => previewArrival(lookOf(draft, null)),
    /// Draws a page of a layout that is not saved, bar and all, with real widgets: the editor's
    /// Look screen, which shows the page as it will be. Nothing is sent to the bus.
    stage(draft, index) {
      if (!saved) saved = { layout, page };
      layout = draft;
      page = Math.max(0, Math.min(index, draft.pages.length - 1));
      stagedDrawn = true;
      renderRail();
      renderPage();
    },
    /// Puts the saved layout back in charge. The widgets are drawn again only if a draft was.
    restoreLook() {
      if (saved) { layout = saved.layout; page = saved.page; saved = null; }
      applyLook();
      if (stagedDrawn) { stagedDrawn = false; renderRail(); renderPage(); }
    },
    /// What a look puts behind the widgets, for the editor's small picture of the page.
    behind(chosen) {
      const behind = behindOf(chosen);
      return chosen.surface === "cards" ? "#050607" : behind.paint || behind.colour;
    },
    /// The ambient page in a box of the editor's, from a layout that is not saved yet.
    ambientPreview(container, draft) {
      if (draft) drawAmbient(container, draft); else unmount(container);
    },
    showAmbient: (draft) => showAmbient(true, draft),
    /// The settings area has covered the page or let it be seen again: the widgets are told.
    tellSeen,
    ambientOf,
    ambientDefault: AMBIENT_PAGE,
    // The Edge itself: its brightness and power, and the two rules the menu also has. These go
    // to the bus at once; they are no part of the layout.
    display: {
      now: () => snapshot.display || null,
      read: () => call("GET", "/api/display"),
      set: (change) => call("PUT", "/api/display", change),
      reset: () => call("POST", "/api/display/reset"),
      rules: () => call("GET", "/api/display/rules"),
      setRules: (change) => call("PUT", "/api/display/rules", change),
      watch(fn) { displayWatcher = fn; },
    },
    // The owner's logo. The panel cannot pick a file, so it asks the app: the chooser opens on
    // the Mac, as it does from the menu. These are the settings area's alone; no widget has them.
    logo: {
      now: () => (snapshot.logo ? `/logo?v=${encodeURIComponent(snapshot.logo)}` : null),
      choose: () => call("POST", "/api/actions/choose_logo"),
      remove: () => call("POST", "/api/actions/remove_logo"),
      watch(fn) { logoWatcher = fn; },
    },
    allowed,
    least,
    lookOf,
    scaleOf,
    perPage: PER_PAGE,
    accents: ACCENTS,
    themes: THEMES,
    lookDefaults: LOOK,
    async save(next, showing) {
      const kept = onThisGrid(await call("PUT", "/api/layout", next));
      saved = null;
      stagedDrawn = false;
      layout = kept;
      page = Math.max(0, Math.min(showing, layout.pages.length - 1));
      applyLook();
      renderRail();
      renderPage();
    },
  };

  /// For a picture of an effect, which is otherwise gone before one can be taken: plays it held
  /// at `at`, from 0 to 1 of its length. With a place (`x`, `y`, `w`, `h` in panel pixels) only
  /// the panel's part is drawn there; without one the built-in widgets are asked to pose theirs
  /// on a card, and say where it is. Only this page can call it; a widget cannot.
  function showEffect(kind, more) {
    const options = more || {};
    posing = Math.max(0, Math.min(1, Number(options.at) || 0));
    posed = null;
    if (kind === "arrival") {
      const style = ARRIVALS[options.style] ? options.style : arrivalOf(look());
      posed = { style, soft: options.soft === true, who: String(options.who || (asking()[0] || {}).project || "orders-api").slice(0, 60), what: NEEDS[NEEDS[options.need] ? options.need : "approval"][theme().wording ? 1 : 0] };
    }
    if (Number.isFinite(options.x)) return playEffect(kind, { x: options.x, y: options.y, w: options.w || 0, h: options.h || 0 }, posed || {});
    for (const [source, frame] of frames) {
      if (frame.manifest.built_in === true) post(source, Object.assign({ type: "effect", kind, at: posing, card: options.card || 0 }, posed ? { style: posed.style, soft: posed.soft, ms: ARRIVALS[posed.style] } : {}));
    }
  }

  /// For the app, while diagnostics are on. `touch` is the app's name for a touch, told just
  /// before the press arrives; `health` is the page's share of the once-a-minute line.
  function touch(name) {
    if (!noting || !/^[0-9a-f]{1,4}$/.test(String(name))) return;
    touchName = String(name);
    touches.push({ name: touchName, at: performance.now() });
    if (touches.length > 6) touches.shift();
  }
  function health() {
    const all = Array.from(frames.values()).filter((frame) => frame.element.parentNode === grid || frame.element.parentNode === rail);
    const editing = window.wingmirrorEditor && window.wingmirrorEditor.isOpen();
    return `${all.map((frame) => frame.id).join("+") || "no widgets"}, ${all.filter((frame) => frame.ready).length} of ${all.length} ready, ${online === true ? "online" : "offline"}`
      + (ambient.hidden ? "" : ", ambient page up") + (editing ? ", settings open" : "") + (blank.hidden ? "" : " [blanked]");
  }

  window.wingmirror = { touch, health, ambientVisible: () => !document.hidden && !covered() && !ambient.hidden, showEffect, effectsPlayed: () => Object.assign({}, played), remindEvery: (seconds) => { remindEvery = seconds === null ? null : Number(seconds) || 0; }, showOpening: () => { openingHeld = true; opening.hidden = false; opening.classList.remove("leaving"); opening.classList.add("still"); tellSeen(); }, setLocked, showAmbient: () => showAmbient(true), hideAmbient, grid: GRID, editLayout: () => ACTIONS.edit_layout(), showPage: (index) => ACTIONS.show_page({ index }), frames: () => Array.from(frames.values()).map((frame) => ({ id: frame.id, size: frame.size })) };

  start().catch(() => { setOnline(false); setTimeout(() => location.reload(), 3000); });
})();
