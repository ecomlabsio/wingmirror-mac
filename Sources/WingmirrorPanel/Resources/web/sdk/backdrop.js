// The slow pictures of the ambient page, for any widget that wants one behind it. Load it after
// the SDK, from the panel, and give it somewhere to draw:
//
//   <script src="/web/sdk/backdrop.js"></script>
//
//   const { theme } = await wm.ready();
//   const backdrop = wmBackdrop(document.getElementById("sky"), "stars", theme, { intensity: 0.6 });
//   wm.subscribe("sessions", (sessions) => backdrop.update({ sessions }));
//
// wmBackdrop(target, style, theme, options) draws at once and keeps moving until it is stopped.
//
//   target    a canvas the page has sized with CSS, or any other element, which is then given a
//             canvas of its own that fills it (the element has to be positioned)
//   style     "drift", "flow" or "stars"; anything else is drift. Under Guildhall, drift is
//             drawn as embers rising from a hearth
//   theme     what wm.ready() gave: the accent, the theme's id and the type scale are read
//   options   sessions    the sessions topic's value, or a list of ids: drift has one light each
//             intensity   0 to 1, how bright; 1 unless given
//             still       true for one frame and no movement
//             ground      false to draw the lights alone, on a canvas that is otherwise clear,
//                         for a widget the page shows through; with it, as it is unless
//                         told, the picture has its own black behind it. Read once, when
//                         the picture is made
//
// It gives back { start(), stop(), update(options), destroy() }. `update` takes the same options
// and changes only the ones it is given. `stop` ends the frame loop and leaves the last frame
// up; `destroy` also lets go of everything, and takes away a canvas it made.
//
// The picture is drawn at the size the canvas really is, and again when that changes. How much
// is in it goes by area, so a small canvas shows a piece of what the whole panel would show,
// not the whole of it squeezed. Nothing moves while the document is hidden, and where the Mac
// is set to reduce motion it is one still frame.
window.wmBackdrop = (() => {
  "use strict";
  // The whole panel, which is what the numbers below were chosen for.
  const FULL_W = 2560, FULL_H = 720;
  const TURN = 6.283;
  // The light these are drawn in. They are not the theme's: a sky is the same sky whatever
  // the panel wears, and only the accent among them changes with it.
  const ACCENT = "#FFB020", GLOW = "#8A93A6", THREAD = "#9AA3B5", STAR = "#DDE2EC", NIGHT = "#000";
  const COALS = [[0.5, 120, 1100, 0.62], [0.2, 180, 820, 0.4], [0.82, 160, 880, 0.44]];   // where along the bottom, how far below it, how wide, how strong
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)");

  function hash(text) { let h = 2166136261; for (let i = 0; i < text.length; i++) { h ^= text.charCodeAt(i); h = Math.imul(h, 16777619); }
    // Names that differ by one character must still land far apart.
    h ^= h >>> 16; h = Math.imul(h, 0x85ebca6b); h ^= h >>> 13; h = Math.imul(h, 0xc2b2ae35); h ^= h >>> 16;
    return (h >>> 0) / 4294967295; }

  return function backdrop(target, style, theme, options) {
    const made = !(target instanceof HTMLCanvasElement);
    const canvas = made ? document.createElement("canvas") : target;
    if (made) {
      canvas.setAttribute("aria-hidden", "true");
      canvas.style.cssText = "position:absolute;left:0;top:0;width:100%;height:100%;display:block";
      target.prepend(canvas);
    }
    const ctx = canvas.getContext("2d");
    const look = theme || {};
    // Under Guildhall the drifting lights are embers rising from a hearth.
    const kind = style === "flow" || style === "stars" ? style : look.id === "guildhall" ? "embers" : "drift";
    // A finer type setting draws the page smaller in its frame; the picture is counted in
    // pixels on the glass all the same.
    const zoom = Number(look.scale) > 0 ? Number(look.scale) : 1;
    const accent = rgb(look.accent) || rgb(ACCENT);
    // Whether the picture has its own night behind it, or is the lights alone over whatever
    // the page has there.
    const ground = !(options && options.ground === false);
    function night() {
      ctx.globalCompositeOperation = "source-over";
      if (ground) { ctx.fillStyle = NIGHT; ctx.fillRect(0, 0, W, H); } else ctx.clearRect(0, 0, W, H);
    }
    const glow = rgb(GLOW), thread = rgb(THREAD);

    let W = 0, H = 0;            // the canvas in pixels on the glass, which is what is drawn in
    let sessions = [], dim = 1, still = false;
    let wanted = true;           // start() and stop()
    let timer = 0;              // exactly one timer while visible and moving
    let gone = false;

    /// A colour as the canvas reads it, as three numbers, so one can be drawn at any strength.
    /// The accent may be any colour CSS can name, not only six hex digits.
    function rgb(colour) {
      if (typeof colour !== "string" || !colour) return null;
      const read = (first) => { ctx.fillStyle = first; ctx.fillStyle = colour; return ctx.fillStyle; };
      const value = read("#000000");
      // One that is no colour at all leaves whatever was there before it.
      if (value !== read("#ffffff")) return null;
      if (value[0] === "#") { const n = parseInt(value.slice(1), 16); return `${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}`; }
      const parts = value.match(/[\d.]+/g);
      return parts && parts.length >= 3 ? parts.slice(0, 3).map((part) => Math.round(Number(part))).join(", ") : null;
    }
    const tint = (colour, alpha) => `rgba(${colour}, ${alpha})`;
    /// How many of something there are, when the whole panel has `full` of them.
    const share = (full) => Math.max(1, Math.round(full * (W * H) / (FULL_W * FULL_H)));

    // ---- drift: one slow light for each session, on a path of its own ----
    // That is on the whole panel. A smaller canvas has its share of them by area and never
    // fewer than one, each as large as it would be on the panel and keeping to the canvas, so
    // there is always a light to see and never a crowd of them.
    function lights() {
      const names = (sessions.length ? sessions : ["a", "b", "c", "d", "e"]).slice(0, 12);
      return names.slice(0, Math.min(names.length, share(names.length))).map((name, index) => {
        const seed = hash(name);
        return { seed, hue: index % 3 === 0, radius: 260 + seed * 260, fx: 0.011 + seed * 0.013, fy: 0.008 + hash(name + "y") * 0.011, px: seed * TURN, py: hash(name + "p") * TURN };
      });
    }
    function drift(t) {
      night();
      ctx.globalCompositeOperation = "lighter";
      for (const light of lights()) {
        const x = W / 2 + Math.sin(t * light.fx + light.px) * Math.max(0, W / 2 - 80);
        const y = H / 2 + Math.cos(t * light.fy + light.py) * Math.max(0, H / 2 - 40);
        const halo = ctx.createRadialGradient(x, y, 0, x, y, light.radius);
        const colour = light.hue ? accent : glow;
        halo.addColorStop(0, tint(colour, 0.30 * dim));
        halo.addColorStop(0.5, tint(colour, 0.09 * dim));
        halo.addColorStop(1, tint(colour, 0));
        ctx.fillStyle = halo;
        ctx.fillRect(x - light.radius, y - light.radius, light.radius * 2, light.radius * 2);
      }
    }

    // ---- flow: fine lines following a field that turns over slowly ----
    let motes = [];
    const newMote = () => ({ x: Math.random() * W, y: Math.random() * H, age: Math.random() * 200 });
    function angle(x, y, t) {
      return Math.sin(x * 0.0021 + t * 0.05) * 1.7 + Math.cos(y * 0.0048 - t * 0.04) * 1.5 + Math.sin((x + y) * 0.0012 + t * 0.03);
    }
    function flow(t) {
      // What was drawn before fades a little each step: under a veil of the night, or, with
      // no ground, by being rubbed thinner.
      ctx.globalCompositeOperation = ground ? "source-over" : "destination-out";
      ctx.fillStyle = "rgba(0, 0, 0, 0.045)";
      ctx.fillRect(0, 0, W, H);
      ctx.globalCompositeOperation = "source-over";
      ctx.lineWidth = 1.5;
      ctx.lineCap = "round";
      // Batch the two colours. In particular, the first picture builds up 160 steps
      // of trails and used to send up to 67,200 separate strokes to WebKit.
      const bright = new Path2D(), faint = new Path2D();
      for (const mote of motes) {
        const a = angle(mote.x, mote.y, t);
        const nx = mote.x + Math.cos(a) * 3.2, ny = mote.y + Math.sin(a) * 3.2;
        const path = mote.age % 5 < 1 ? bright : faint;
        path.moveTo(mote.x, mote.y);
        path.lineTo(nx, ny);
        mote.x = nx; mote.y = ny; mote.age += 1;
        if (mote.age > 260 || nx < -10 || nx > W + 10 || ny < -10 || ny > H + 10) { mote.x = Math.random() * W; mote.y = Math.random() * H; mote.age = 0; }
      }
      ctx.strokeStyle = tint(thread, 0.7 * dim);
      ctx.stroke(faint);
      ctx.strokeStyle = tint(accent, 0.7 * dim);
      ctx.stroke(bright);
    }

    // ---- stars: a slow starfield, the brighter ones nearer and so a little quicker ----
    let stars = [];
    function newStar(index) {
      // Squared, so most are faint and far and only a few are near.
      const depth = Math.random() ** 2;
      return { x: Math.random(), y: Math.random(), depth, gold: index % 14 === 0, rate: 0.3 + Math.random() * 0.9, phase: Math.random() * TURN };
    }
    function starfield(t) {
      night();
      // A margin all round, so a star leaves one edge whole before it comes in at the other.
      const edge = 6, wide = W + edge * 2, high = H + edge * 2;
      for (const star of stars) {
        const speed = 1.5 + star.depth * 4.5;
        const x = (((star.x * wide - t * speed) % wide) + wide) % wide - edge;
        const y = (star.y * high + t * speed * 0.12) % high - edge;
        ctx.globalAlpha = (0.25 + star.depth * 0.75) * (0.78 + 0.22 * Math.sin(t * star.rate + star.phase)) * dim;
        ctx.fillStyle = star.gold ? `rgb(${accent})` : STAR;
        ctx.beginPath();
        ctx.arc(x, y, 0.7 + star.depth * 1.5, 0, TURN);
        ctx.fill();
      }
      ctx.globalAlpha = 1;
    }

    // ---- embers: a low glow along the bottom, as from a hearth, and sparks rising out of it ----
    // Guildhall's way of drawing Drift. A spark sways as it climbs, cools from yellow through
    // orange to red, and is gone before the top. The coals lie along the bottom of a field as
    // wide as the whole panel, and a narrower canvas stands over the middle of it.
    let sparks = [];
    const newSpark = (anywhere) => ({ x: Math.random() * W, y: anywhere ? Math.random() * H : H + 8, rise: 10 + Math.random() * 24, sway: 6 + Math.random() * 20,
      rate: 0.3 + Math.random() * 0.9, phase: Math.random() * TURN, size: 1 + Math.random() ** 2 * 2.6 });
    let emberAt = null;
    function embers(t) {
      const step = emberAt === null ? 0 : Math.max(0, Math.min(0.2, t - emberAt));
      emberAt = t;
      ctx.globalAlpha = 1;
      night();
      ctx.globalCompositeOperation = "lighter";
      const flicker = (0.84 + 0.1 * Math.sin(t * 1.7) + 0.06 * Math.sin(t * 4.3 + 1)) * dim;
      const wide = Math.max(W, FULL_W);
      for (const [at, below, radius, strength] of COALS) {
        const x = (W - wide) / 2 + wide * at + Math.sin(t * 0.07 + at * 9) * 60, y = H + below;
        const halo = ctx.createRadialGradient(x, y, 0, x, y, radius);
        halo.addColorStop(0, `rgba(255, 138, 48, ${strength * flicker})`);
        halo.addColorStop(0.55, `rgba(170, 52, 14, ${strength * 0.32 * flicker})`);
        halo.addColorStop(1, "rgba(120, 30, 8, 0)");
        ctx.fillStyle = halo;
        ctx.fillRect(x - radius, y - radius, radius * 2, radius * 2);
      }
      for (const spark of sparks) {
        spark.y -= spark.rise * step;
        if (spark.y < -8) Object.assign(spark, newSpark(false));
        const high = 1 - spark.y / H;   // 0 at the bottom, 1 at the top
        const x = spark.x + Math.sin(t * spark.rate + spark.phase) * spark.sway;
        const alpha = Math.max(0, Math.min(1, high * 9) * (1 - high) ** 1.1 * (0.75 + 0.25 * Math.sin(t * spark.rate * 3 + spark.phase))) * dim;
        const colour = high < 0.25 ? "255, 214, 130" : high < 0.6 ? "242, 135, 74" : "196, 70, 30";
        ctx.fillStyle = `rgba(${colour}, ${alpha})`;
        ctx.beginPath();
        ctx.arc(x, spark.y, spark.size, 0, TURN);
        ctx.fill();
        if (spark.size > 2) {
          ctx.fillStyle = `rgba(${colour}, ${alpha * 0.2})`;
          ctx.beginPath();
          ctx.arc(x, spark.y, spark.size * 3.4, 0, TURN);
          ctx.fill();
        }
      }
    }

    const draw = kind === "flow" ? flow : kind === "stars" ? starfield : kind === "embers" ? embers : drift;
    // The lights and stars move only a few pixels a second. Wake for a new
    // picture instead of every refresh of a 60 or 120 Hz display.
    const interval = kind === "drift" ? 200 : kind === "stars" ? 125 : 100;
    let time = 400;        // seconds, advancing only while the picture is running

    /// Something to look at at once, without waiting for a frame to come round: a frame as it
    /// is at `t`, or for flow, whose lines are drawn a step at a time, a few seconds' worth.
    function picture(t) {
      if (!W || !H) return;
      if (kind !== "flow") return draw(t);
      night();
      for (let i = 159; i >= 0; i--) flow(t - i * interval / 1000);
    }

    /// Makes the canvas as many pixels as it is on the glass, and fills it for that size. True
    /// if the size was new. A canvas of the whole panel's area or more is drawn one to one
    /// however fine the screen, and a smaller one no finer than comes to as many pixels.
    function fit() {
      const w = Math.round(canvas.clientWidth * zoom), h = Math.round(canvas.clientHeight * zoom);
      if (w === W && h === H) return false;
      W = w; H = h;
      if (!W || !H) return true;
      const ratio = Math.max(1, Math.min(window.devicePixelRatio || 1, Math.sqrt(FULL_W * FULL_H / (W * H))));
      canvas.width = Math.round(W * ratio);
      canvas.height = Math.round(H * ratio);
      ctx.setTransform(canvas.width / W, 0, 0, canvas.height / H, 0, 0);
      // A star is kept as a place between 0 and 1 each way, so the ones there are stay; a mote
      // and a spark are kept in pixels, and are thrown afresh.
      if (kind === "flow") motes = Array.from({ length: share(420) }, newMote);
      if (kind === "stars") { stars.length = Math.min(stars.length, share(360)); while (stars.length < share(360)) stars.push(newStar(stars.length)); }
      if (kind === "embers") { sparks = Array.from({ length: share(170) }, () => newSpark(true)); emberAt = null; }
      return true;
    }

    // Use elapsed time for motion, but never replay missed frames on wake.
    let last = 0;
    function frame() {
      const now = performance.now();
      time += Math.max(0, Math.min(2 * interval, now - last)) / 1000;
      last = now;
      draw(time);
    }
    function sync() {
      const run = !gone && wanted && !still && !document.hidden && !calm.matches && W > 0 && H > 0;
      if (run && !timer) { last = performance.now(); timer = setInterval(frame, interval); }
      if (!run && timer) { clearInterval(timer); timer = 0; }
    }
    function take(next) {
      const given = next || {};
      if (Array.isArray(given.sessions)) sessions = given.sessions.map((session) => (session && typeof session === "object" ? session.id : session)).filter((id) => typeof id === "string" && id);
      if (typeof given.intensity === "number" && given.intensity >= 0) dim = Math.min(1, given.intensity);
      if (typeof given.still === "boolean") still = given.still;
    }
    function resized() {
      if (gone || !fit()) return;
      picture(time);
      sync();
    }

    take(options);
    fit();
    picture(time);
    const watcher = new ResizeObserver(resized);
    watcher.observe(canvas);
    document.addEventListener("visibilitychange", sync);
    calm.addEventListener("change", sync);
    sync();

    return {
      start() { wanted = true; sync(); },
      stop() { wanted = false; sync(); },
      update(next) {
        if (gone) return;
        const before = dim;
        const previous = sessions;
        take(next);
        // Only what shows is drawn again: a light for a session that came or went, a new
        // brightness. Flow's lines take a new brightness as they go, unless nothing is moving.
        const lit = dim !== before;
        const changed = kind === "drift" && previous !== sessions &&
          (previous.length !== sessions.length || previous.some((id, i) => id !== sessions[i]));
        if (kind === "flow" ? lit && !timer : lit || changed) picture(time);
        sync();
      },
      destroy() {
        gone = true;
        sync();
        watcher.disconnect();
        document.removeEventListener("visibilitychange", sync);
        calm.removeEventListener("change", sync);
        if (made) canvas.remove();
      },
    };
  };
})();
