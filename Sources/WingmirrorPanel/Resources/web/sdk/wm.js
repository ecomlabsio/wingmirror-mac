// The Wingmirror widget SDK. A widget runs in a sandboxed frame and reaches the panel only
// through this object: it cannot call the bus itself.
//
//   const { size, settings, theme } = await wm.ready();
//   wm.subscribe("sessions", (sessions) => { ... });        // current value, then every change
//   await wm.action("resolve_pending", { id, behavior: "allow" });
//   wm.onResize((size) => { ... });
//   wm.onSettings((settings) => { ... });
//   wm.onSeen((seen) => { ... });                            // covered, or on show again; wm.seen() says which
//   wm.effect("granted", wm.spot(card), { button: wm.spot(button), label: "Granted" });   // a short flourish
//   wm.note("sync", "fell back to the cache");               // a line in the log, while diagnostics are on
//
// Topics and actions must be listed in the widget's manifest; anything else is refused.
window.wm = (() => {
  "use strict";
  const subscribers = new Map();   // topic -> [fn]
  const latest = new Map();        // topic -> last value seen
  const waiting = new Map();       // request id -> { resolve, reject }
  let nextRequest = 1;
  let resizeHandler = null;
  let settingsHandler = null;
  let effectHandler = null;
  let seenHandler = null;
  let seen = true;                 // whether the frame can be seen on the panel, as last told
  let glass = null;                // the frame's size in pixels on the glass
  let info = null;
  let resolveReady;
  const whenReady = new Promise((resolve) => { resolveReady = resolve; });

  const send = (message) => parent.postMessage(Object.assign({ wm: 1 }, message), "*");

  // ---- diagnostics ----
  // Off, which is how the panel starts, none of this does anything: no listener is added and
  // nothing is sent. On, a widget's `wm.note` reaches the log, and a built-in widget also says
  // what each tap landed on and what came of it. The panel says which, and says again when the
  // owner switches it.
  let noting = false;
  let taps = null;                 // the follower of taps, in a built-in widget, while it runs
  let naming = null;               // how this widget names its controls
  let whyDisabled = null;          // and why one of them cannot be pressed
  const fault = (event) => { if (window.wingmirrorFault) send({ type: "note", kind: "error", text: window.wingmirrorFault(event) }); };
  function follow() {
    if (!noting || taps || !window.wingmirrorTaps) return;
    taps = window.wingmirrorTaps({
      name: (element) => (naming ? naming(element) : null) || plainName(element),
      disabled: (node) => (node.disabled ? (whyDisabled && whyDisabled(node)) || "not to be pressed just now" : null),
      write: (kind, text, age) => send({ type: "note", kind, text, age }),
    });
    window.addEventListener("error", fault);
    window.addEventListener("unhandledrejection", fault);
  }
  /// A control with no name of its own: a button is a button, anything else is nothing to press.
  function plainName(element) {
    const button = element.closest ? element.closest("button") : null;
    return button ? { node: button, label: "button", key: "" } : { node: document.body, label: "background", key: "", plain: true };
  }
  function diagnose(state) {
    const on = !!state && state.on === true;
    if (on === noting) return;
    noting = on;
    if (!on) {
      if (taps) taps.stop();
      taps = null;
      window.removeEventListener("error", fault);
      window.removeEventListener("unhandledrejection", fault);
      return;
    }
    if (state.taps !== true) return;
    if (window.wingmirrorTaps) return follow();
    const script = document.createElement("script");
    script.src = "/web/diagnostics.js";
    script.onload = follow;
    document.head.append(script);
  }

  window.addEventListener("message", (event) => {
    // Only the panel that framed this widget may talk to it.
    if (event.source !== parent || !event.data || event.data.wm !== 1) return;
    const message = event.data;
    switch (message.type) {
      case "init": {
        // The look the owner chose: colours as custom properties, and how fine the type is. A
        // finer look draws the widget smaller in the same frame, so it has more room. Buttons
        // get smaller with it, but only so far: the smallest is never under 64 px on the glass,
        // about nine millimetres on the Edge, which a finger still finds without aiming.
        const look = message.theme || {};
        const page = document.documentElement;
        for (const [name, value] of Object.entries(look.vars || {})) page.style.setProperty(name, value);
        const scale = Number(look.scale) > 0 ? Number(look.scale) : 1;
        const size = Object.assign({}, message.size);
        glass = { width: Number(message.size && message.size.width) || window.innerWidth, height: Number(message.size && message.size.height) || window.innerHeight };
        const button = Math.max(0.67, 0.85 * scale);
        page.style.setProperty("--wm-button-zoom", String(button / scale));
        if (message.theme) message.theme.button = button;
        if (scale !== 1) {
          page.style.zoom = String(scale);
          page.style.setProperty("--wm-unzoom", String(1 / scale));
          size.width = Math.round(size.width / scale);
          size.height = Math.round(size.height / scale);
        }
        if (look.style) page.dataset.surface = look.style;
        // The theme by its id, so a stylesheet can carry rules for one theme alone.
        if (look.id) page.dataset.theme = look.id;
        seen = message.seen !== false;
        info = { size, settings: message.settings, theme: message.theme };
        resolveReady(info);
        diagnose(message.diagnostics);
        break;
      }
      case "diagnostics":
        diagnose(message);
        break;
      case "motion":
        if (info && info.theme) info.theme.effects = message.effects === true;
        if (!lively()) document.getElementById("wm-fx")?.replaceChildren();
        break;
      case "data":
        latest.set(message.topic, message.value);
        (subscribers.get(message.topic) || []).forEach((fn) => fn(message.value));
        break;
      case "action_result": {
        const request = waiting.get(message.request);
        if (!request) return;
        waiting.delete(message.request);
        if (message.ok) request.resolve(message.result); else request.reject(new Error(message.error || "action_failed"));
        break;
      }
      case "effect":
        // The panel asking for an effect: where a session's card is, when the session starts to
        // need the owner, or one posed for a picture of it.
        if (effectHandler) effectHandler(Object.assign({}, message));
        break;
      case "seen": {
        // The panel saying the frame has been covered, or can be seen again.
        const now = message.seen !== false;
        if (now === seen) return;
        seen = now;
        if (seenHandler) seenHandler(seen);
        break;
      }
      case "resize":
        if (info) info.size = message.size;
        if (resizeHandler) resizeHandler(message.size);
        break;
      case "settings":
        if (info) info.settings = message.settings;
        if (settingsHandler) settingsHandler(message.settings);
        break;
    }
  });

  // ---- effects ----
  // A short flourish over a card: a stamp when a request is granted, a slash when it is refused,
  // and so on. It is drawn in a layer of its own over the widget, which takes no touches and is
  // not part of what the widget lays out, so a card can be drawn again underneath while one
  // plays. What each kind looks like is in tokens.css, theme by theme.
  const still = window.matchMedia("(prefers-reduced-motion: reduce)");
  const lively = () => !!info && !!info.theme && info.theme.effects === true && !still.matches;
  const LASTS = { granted: 900, refused: 800, answered: 600, arrival: 1500, finish: 900 };   // milliseconds
  function layer() {
    let node = document.getElementById("wm-fx");
    if (!node) {
      node = document.createElement("div");
      node.id = "wm-fx";
      node.setAttribute("aria-hidden", "true");
      document.body.append(node);
    }
    return node;
  }
  /// Where an element is in the frame, in pixels on the glass whatever the type size: what the
  /// panel is told, and what `effect` is given back.
  function spot(element) {
    const all = layer().getBoundingClientRect(), box = element.getBoundingClientRect();
    const kx = glass.width / all.width, ky = glass.height / all.height;
    return { x: (box.left - all.left) * kx, y: (box.top - all.top) * ky, w: box.width * kx, h: box.height * ky };
  }
  /// Plays one over `card`, a place from `spot`. `more.button` is the button that was pressed,
  /// `more.others` the ones that were not, `more.label` a word for it, `more.style` and
  /// `more.soft` which arrival it is as the panel gave them back, and `more.at` (0 to 1) holds
  /// it still part way through, for a picture.
  function effect(kind, card, more) {
    // Decoration: nothing that goes wrong in drawing one is the caller's concern.
    try { draw(kind, card, more); } catch (error) { /* no effect, and nothing else changes */ }
  }
  function draw(kind, card, more) {
    const options = more || {};
    const posed = typeof options.at === "number";
    if (!LASTS[kind] || !card || (!posed && !lively())) return;
    const over = layer();
    const kx = over.offsetWidth / glass.width, ky = over.offsetHeight / glass.height;
    const set = document.createElement("div");
    // A card too short for a word to be read on it gets the rest of the effect without one.
    set.className = `wm-fx-set ${kind}` + (Math.min(card.w, card.h) < 180 ? " short" : "") + (/^[a-z]+$/.test(options.style || "") ? ` st-${options.style}` : "") + (options.soft ? " soft" : "");
    const put = (place, cls) => {
      const node = document.createElement("div");
      node.className = cls;
      node.style.cssText = `left:${place.x * kx}px;top:${place.y * ky}px;width:${place.w * kx}px;height:${place.h * ky}px;--s:${Math.min(place.w * kx, place.h * ky)}px`;
      set.append(node);
      return node;
    };
    const on = put(card, "wm-fx-card");
    if (options.label) { const word = document.createElement("span"); word.className = "wm-fx-word"; word.textContent = options.label; on.append(word); }
    for (const other of options.others || []) put(other, "wm-fx-other");
    if (options.button) put(options.button, "wm-fx-button");
    over.append(set);
    if (posed) {
      for (const moving of set.getAnimations({ subtree: true })) { moving.pause(); moving.currentTime = options.at * (Number(options.ms) || LASTS[kind]); }
    } else {
      setTimeout(() => set.remove(), LASTS[kind] + 120);
    }
  }

  send({ type: "ready" });

  return {
    ready: () => whenReady,
    subscribe(topic, fn) {
      if (!subscribers.has(topic)) {
        subscribers.set(topic, []);
        send({ type: "subscribe", topic });
      } else if (latest.has(topic)) {
        fn(latest.get(topic));
      }
      subscribers.get(topic).push(fn);
    },
    action(name, params) {
      const request = nextRequest++;
      return new Promise((resolve, reject) => {
        waiting.set(request, { resolve, reject });
        send({ type: "action", name, params: params || {}, request });
      });
    },
    onResize(fn) { resizeHandler = fn; },
    onSettings(fn) { settingsHandler = fn; },
    onEffect(fn) { effectHandler = fn; },
    /// Called with false when the panel covers the widget (the ambient page, the settings area,
    /// a blanked or locked panel) and with true when it can be seen again. A widget with a
    /// timer or a frame loop of its own stops it on false. `seen()` is how things stand now,
    /// true unless the panel has said otherwise; ask it once `ready()` has resolved, since a
    /// widget can be made already covered and `onSeen` is called only for a change.
    onSeen(fn) { seenHandler = fn; },
    seen: () => seen,
    lively, spot, effect,
    /// A line for the app's log, while the owner has diagnostics switched on; nothing otherwise.
    /// `kind` is a word for what it is about and `text` what happened, in a few words. Never
    /// put a command, a path or anything from a request in one.
    note(kind, text) {
      if (noting) send({ type: "note", kind: "widget", text: `${String(kind).slice(0, 24)}: ${String(text).slice(0, 160)}` });
    },
    /// Whether diagnostics are on. Ask before building a line, so nothing is built for nothing.
    noting: () => noting,
    /// For the built-in widgets: what a tap came to, said where the code decides it, and how
    /// this widget's controls are named. A widget someone else wrote has no use for either.
    why(reason) { if (taps) taps.why(reason); },
    naming(name, disabled) { naming = name; whyDisabled = disabled || null; },
  };
})();
