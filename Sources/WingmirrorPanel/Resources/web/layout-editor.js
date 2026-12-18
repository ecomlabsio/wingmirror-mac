// The settings area. It runs in the host page, on the panel itself, and is built for a finger:
// no control is under 64 px, and it has a keyboard of its own for the few things that are
// typed. It has five sections, all on one page: the sections down the left, and a bar with Undo,
// Cancel and Done in the same place whichever is open. Layout and Widgets give the rest to the
// board, the page covered by tiles that can be dragged around the grid, with a panel of
// controls that slides in over it and away again. Look, Display and Pages are three columns:
// the sections, the thing being changed, and its controls. Nothing of the layout is saved until Done, and Undo takes back
// one change at a time until then.
(() => {
  "use strict";
  const host = window.wingmirrorHost;
  const GRID = host.grid;
  const panel = document.getElementById("panel");

  let draft = null;     // the layout being edited
  let page = 0;         // the page being worked on: its place among the pages, or AMBIENT
  let root = null;      // the editor's own element
  let section = "layout";
  let chosen = null;    // the tile that was last tapped or moved
  let side = null;      // the panel over the board: { kind: "tile" | "add" | "keys", at: "left" | "right", fresh, sheet }
  let adding = null;    // the widget picked in the add list, and where it will land
  let typing = null;    // what the keyboard is being used for, and what has been typed
  let named = 0;        // the page the Pages screen's keyboard is naming
  let original = "";    // the layout as it was when the editor opened, to tell if anything changed
  let namesThen = {};   // each page's name when the editor opened, by id
  let armed = null;     // the button that has asked "are you sure" and is waiting for a second tap
  let armedTimer = null;
  let earlier = [];     // the draft as it was before each change, newest last, for Undo
  let last = null;      // the draft as last seen, with the page and tile that went with it
  let did = null;       // a few words for the change being made, kept with its Undo step
  let lastSaid = null;  // the words for the latest change, shown beside Undo
  let notice = null;    // something that has to be read: the layout could not be saved
  let hushed = { until: 0, control: null };   // taps on anything but this are ignored until then
  let reasonTimer = null;
  let lookForPage = false;
  let lookPane = "look";     // which of the Look section's two sets of controls is on show: "look" or "effects"
  let stagedAs = "";    // what the Look screen's picture of the page was last drawn from
  let stageTimer = null;
  let ambientBox = null;   // where the Display screen's picture of the ambient page is
  let finger = false;   // a finger is down somewhere on the editor
  let owed = false;     // the Display screen has news to draw once the finger is up
  let logoOwed = false; // and the Look screen's logo row likewise
  const disp = { state: null, rules: null, reason: null, wanted: null, flying: false };
  const UNDO_MOST = 30;
  const NAME_MOST = 24;   // letters in a page's name; the layout itself sets no limit
  const TEXT_MOST = 60;   // letters in a widget's text setting
  const PAGES_MOST = 6;
  const SIDE_COLS = 8;    // how many columns of the board the panel over it covers, wholly or in part
  const NOT_ANSWERING = "Not available: the Edge is not answering";
  // The app says whether an Edge is attached. With none, that its controls do not answer is no
  // fault, and the Display screen says what they need in place of showing controls that do nothing.
  const NEEDS_EDGE = "Brightness, blanking and sleep need a Xeneon Edge. The ambient page and everything else here work on any display.";
  const RULES_NEED_EDGE = "Dimming when calm and waking for a request need a Xeneon Edge.";
  const noEdge = () => window.wingmirrorEdge === false;
  // The ambient page is arranged on the same board as the others. It is no numbered page: it has
  // no tab on the panel's bar and no look of its own, and its entry here comes after the pages.
  const AMBIENT = -1;
  const SECTIONS = [["layout", "Layout"], ["widgets", "Widgets"], ["look", "Look"], ["display", "Display"], ["pages", "Pages"]];
  const SUGGESTED = ["Work", "Overview", "Focus", "System"];

  // ---- small helpers --------------------------------------------------------------------------

  function el(tag, attrs, ...children) {
    const node = document.createElement(tag);
    for (const [key, val] of Object.entries(attrs || {})) {
      if (key === "class") node.className = val;
      else if (key === "text") node.textContent = val;
      else if (key.startsWith("on")) node.addEventListener(key.slice(2), val);
      else if (val !== null && val !== undefined && val !== false) node.setAttribute(key, val);
    }
    for (const child of children) if (child) node.append(child);
    return node;
  }
  const copy = (value) => JSON.parse(JSON.stringify(value));
  const onAmbient = () => page === AMBIENT;
  const widgets = () => (onAmbient() ? draft.ambient.widgets : draft.pages[page] ? draft.pages[page].widgets : []);
  const keep = (list) => { if (onAmbient()) draft.ambient.widgets = list; else draft.pages[page].widgets = list; };
  const manifest = (id) => host.manifests.get(id);
  const nameOf = (slot) => (manifest(slot.widget) || {}).name || slot.widget;
  const pageName = (index) => (index === AMBIENT ? "Ambient" : (draft.pages[index] && draft.pages[index].name) || `Page ${index + 1}`);
  /// A page there really is, for the screens that are about the numbered pages alone.
  const numbered = () => Math.max(0, Math.min(host.page(), draft.pages.length - 1));
  const inGrid = (s) => s.col >= 0 && s.row >= 0 && s.col + s.cols <= GRID.cols && s.row + s.rows <= GRID.rows;
  const overlap = (a, b) => a.col < b.col + b.cols && b.col < a.col + a.cols && a.row < b.row + b.rows && b.row < a.row + a.rows;
  const free = (slot, except) => inGrid(slot) && !widgets().some((other) => other !== except && overlap(slot, other));
  const board = () => section === "layout" || section === "widgets";

  // Drawn as strokes, in the colour of the lettering beside them.
  const ICONS = {
    layout: '<rect x="3" y="3" width="8" height="18"></rect><rect x="14" y="3" width="7" height="8"></rect><rect x="14" y="14" width="7" height="7"></rect>',
    widgets: '<rect x="3" y="3" width="7" height="7"></rect><rect x="14" y="3" width="7" height="7"></rect><rect x="3" y="14" width="7" height="7"></rect><path d="M17.5 14v7M14 17.5h7"></path>',
    look: '<circle cx="12" cy="12" r="9"></circle><path d="M12 3v18M12 3a9 9 0 0 1 0 18" fill="currentColor"></path>',
    display: '<circle cx="12" cy="12" r="4"></circle><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2"></path>',
    pages: '<rect x="3" y="6" width="14" height="14"></rect><path d="M7 6V3h14v14h-4"></path>',
    undo: '<path d="M9 7 4 12l5 5M4 12h11a5 5 0 0 1 0 10h-2"></path>',
    left: '<path d="M15 5l-7 7 7 7"></path>',
    right: '<path d="M9 5l7 7-7 7"></path>',
    plus: '<path d="M12 5v14M5 12h14"></path>',
    minus: '<path d="M5 12h14"></path>',
    shift: '<path d="M12 4l8 9h-5v7H9v-7H4z"></path>',
    back: '<path d="M9 5h12v14H9l-6-7zM12 9l6 6M18 9l-6 6"></path>',
    clear: '<path d="M6 6l12 12M18 6 6 18"></path>',
  };
  function icon(name, width) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    for (const [key, val] of Object.entries({ viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": width || 2, "aria-hidden": "true" })) svg.setAttribute(key, val);
    svg.innerHTML = ICONS[name];
    return svg;
  }

  /// How many pixels of the window one of the board's own pixels takes: the panel's fit to its
  /// window, times the board's fit to the room beside the sections.
  function boardScale() {
    const tiles = root && root.querySelector(".edit-board");
    return (tiles || panel).getBoundingClientRect().width / GRID.width;
  }

  /// The first place a widget of this size fits, reading across then down. With `avoid`, a
  /// place clear of those columns is taken first: the ones a panel over the board is covering.
  function findSpot(cols, rows, except, avoid) {
    let hidden = null;
    for (let row = 0; row + rows <= GRID.rows; row++) {
      for (let col = 0; col + cols <= GRID.cols; col++) {
        const slot = { col, row, cols, rows };
        if (!free(slot, except)) continue;
        if (!avoid || col + cols <= avoid.from || col >= avoid.to) return slot;
        hidden = hidden || slot;
      }
    }
    return hidden;
  }

  /// The columns the panel over the board covers on the side it is on.
  const covered = (at) => (at === "left" ? { from: 0, to: SIDE_COLS } : { from: GRID.cols - SIDE_COLS, to: GRID.cols });

  /// For a moment, a touch on anything but `control` goes nowhere. Used whenever what is under
  /// the finger has just changed: a second touch meant for the button that was there must not
  /// land on whatever took its place.
  function hush(control) { hushed = { until: Date.now() + 400, control: control || null }; }

  /// Lettering that does not fit its button is made smaller until it does. The widest faces a
  /// theme can bring are wider than the ones the sizes were worked out with. It is never made
  /// smaller than the least the panel's lettering goes to at the text size chosen, 22 px at
  /// Large: what still does not fit then is for the layout to give room to. A label on one
  /// line is measured across only, since its line is shorter than its letters are tall and
  /// that is no reason to shrink it; one that may take several lines is measured both ways.
  const LEAST = 22;
  function fit(scope) {
    const least = LEAST * (parseFloat(getComputedStyle(panel).getPropertyValue("--k")) || 1);
    scope.querySelectorAll(".fit").forEach((node) => {
      const style = getComputedStyle(node);
      let size = parseFloat(style.fontSize);
      const lines = style.whiteSpace !== "nowrap" && style.maxHeight !== "none";
      for (let step = 0; step < 8 && size > least && (node.scrollWidth > node.clientWidth + 1 || (lines && node.scrollHeight > node.clientHeight + 1)); step++) {
        size = Math.max(least, size * 0.93);
        node.style.fontSize = `${size}px`;
      }
    });
  }

  // ---- the controls ----------------------------------------------------------------------------

  function button(text, onclick, more) {
    const options = more || {};
    return el("button", { type: "button", class: "edit-btn fit" + (options.primary ? " primary" : "") + (options.cls ? " " + options.cls : ""), disabled: options.disabled, "aria-label": options.label || null, "aria-pressed": options.pressed === undefined ? null : String(options.pressed), onclick },
      options.icon ? icon(options.icon, 2.5) : null, text ? el("span", { text }) : null);
  }

  /// A row: what it is in small capitals, then the control. `stacked` puts the name above, for
  /// a control that needs the whole width.
  function row(label, control, more) {
    const options = more || {};
    return el("div", { class: "edit-row" + (options.stacked ? " stacked" : "") + (options.cls ? " " + options.cls : "") },
      el("span", { class: "edit-lab" }, el("span", { class: "fit", text: label }), options.under ? el("small", { text: options.under }) : null), control);
  }

  /// One choice out of a few: a dark track with the one in force filled light. Each choice is
  /// the full height of the track to the finger; only the fill is drawn smaller.
  function seg(label, options, value, pick, more) {
    const most = (more && more.most) || options.length;
    const lines = Math.ceil(options.length / most);
    const group = el("div", { class: "edit-seg" + (more && more.cls ? " " + more.cls : ""), role: "group", "aria-label": label, style: `--n:${Math.ceil(options.length / lines)}` });
    for (const [key, text, size] of options) {
      const choice = el("button", { type: "button", class: "fit", "aria-pressed": String(key === value), disabled: more && more.disabled, style: size ? `--size:${size}` : null, onclick: () => pick(key, choice) }, el("span", { text }));
      group.append(choice);
    }
    return group;
  }

  /// A switch: the words, then a track with a knob, in the accent when on.
  function toggle(label, on, flip, more) {
    const options = more || {};
    const node = el("button", { type: "button", class: "edit-switch" + (options.cls ? " " + options.cls : ""), role: "switch", "aria-checked": String(Boolean(on)), disabled: options.disabled, onclick: () => flip(!on, node) },
      el("span", { class: "edit-switch-text fit" }, el("span", { text: label }), options.under ? el("small", { text: options.under }) : null),
      el("i", { class: "edit-switch-track", "aria-hidden": "true" }, el("i", {})));
    return node;
  }

  /// A slider for a finger: the whole bar is the place to press, and it follows from wherever
  /// it is touched. `input` is called as it moves and `change` once, when the finger lifts.
  function slider({ label, min, max, step, value, input, change, cls, disabled, mark }) {
    const fill = el("i", { class: "edit-slider-fill" });
    const knob = el("i", { class: "edit-slider-knob" });
    const node = el("div", { class: "edit-slider" + (cls ? " " + cls : ""), role: "slider", "aria-label": label, "aria-valuemin": min, "aria-valuemax": max, "aria-disabled": disabled ? "true" : null }, fill,
      mark !== undefined && mark !== null ? el("i", { class: "edit-slider-mark", style: `left:${((mark - min) / (max - min)) * 100}%` }) : null, knob);
    let current = value;
    const show = () => {
      node.style.setProperty("--at", String((current - min) / (max - min || 1)));
      node.setAttribute("aria-valuenow", current);
    };
    show();
    node.set = (next) => { current = Math.max(min, Math.min(max, next)); show(); };
    if (disabled) return node;
    node.addEventListener("pointerdown", (event) => {
      event.preventDefault();
      node.setPointerCapture(event.pointerId);
      const box = node.getBoundingClientRect();
      const at = (e) => {
        const part = Math.max(0, Math.min(1, (e.clientX - box.left) / box.width));
        const next = Math.max(min, Math.min(max, min + Math.round((part * (max - min)) / step) * step));
        if (next === current) return;
        current = next;
        show();
        input(current);
      };
      const end = () => {
        node.removeEventListener("pointermove", at);
        node.removeEventListener("pointerup", end);
        node.removeEventListener("pointercancel", end);
        if (change) change(current);
      };
      at(event);
      node.addEventListener("pointermove", at);
      node.addEventListener("pointerup", end);
      node.addEventListener("pointercancel", end);
    });
    return node;
  }

  // ---- tiles ----------------------------------------------------------------------------------

  /// The sizes a manifest lists, in this grid's cells.
  const listed = (info) => (info.sizes || []).map((size) => [size[0] * GRID.per, size[1] * GRID.per]);

  /// A widget made small under a fine type setting is too small once the type is larger. Each
  /// one is grown to what it needs where there is room; where there is not, its tile says so.
  function cramped(slot) {
    const info = manifest(slot.widget);
    const type = host.scaleOf(host.lookOf(draft, page));
    const need = info ? host.least(info, type) : null;
    if (!need || host.allowed(info, slot.cols, slot.rows, type)) return false;
    const cols = Math.max(slot.cols, need[0]), rows = Math.max(slot.rows, need[1]);
    const grown = { col: Math.min(slot.col, GRID.cols - cols), row: Math.min(slot.row, GRID.rows - rows), cols, rows };
    if (grown.col < 0 || grown.row < 0 || !free(grown, slot)) return true;
    Object.assign(slot, grown);
    return false;
  }

  function tile(slot, tight) {
    const info = manifest(slot.widget) || { name: slot.widget, sizes: [], settings: [] };
    const box = host.rect(slot);
    const node = el("div", { class: "edit-tile" + (slot === chosen ? " chosen" : "") + (tight ? " blocked" : "") + (slot.rows < 2 ? " short" : ""), style: `left:${box.left}px;top:${box.top}px;width:${box.width}px;height:${box.height}px` },
      el("div", { class: "edit-name" }, el("span", { text: info.name || slot.widget }), el("small", { text: tight ? "too small" : `${slot.cols} × ${slot.rows}` })));
    drag(node, slot, slot, (moved, stuck) => {
      chosen = slot;
      // A touch that did not move asks for the tile's panel; one that carried it does not.
      if (!moved && section === "widgets") { section = "layout"; adding = null; side = null; }
      if (!moved) openTile(slot);
      else if (!stuck) did = `Moved ${nameOf(slot)}`;
      draw();
      if (stuck) say("No room there · put back", 3000);
    });
    if (slot === chosen) {
      const corner = el("div", { class: "edit-corner", "aria-label": "Resize" });
      stretch(corner, node, slot, info);
      node.append(corner);
    }
    return node;
  }

  /// A touch that does not move chooses; one that does carries the tile, or the outline of a
  /// widget about to be added. It follows the finger in whole cells. Where it cannot be dropped
  /// it takes the accent colour and the bar says why; letting go there puts it back where it
  /// was, and the bar says that too. The panel over the board slides away as the carrying starts.
  function drag(node, slot, except, done) {
    node.addEventListener("pointerdown", (event) => {
      if (event.target.closest(".edit-corner")) return;
      event.preventDefault();
      node.setPointerCapture(event.pointerId);
      // The board is drawn smaller than the panel, so a finger's travel is brought back to
      // the board's own pixels before it is counted in cells. How far it must go before it
      // counts as a drag at all is measured on the glass.
      const scale = boardScale();
      const glass = panel.getBoundingClientRect().width / GRID.width;
      const start = { x: event.clientX, y: event.clientY, col: slot.col, row: slot.row };
      let target = { col: slot.col, row: slot.row };
      let moved = false;
      const move = (e) => {
        const dx = (e.clientX - start.x) / scale, dy = (e.clientY - start.y) / scale;
        if (!moved && (Math.abs(e.clientX - start.x) + Math.abs(e.clientY - start.y)) / glass <= 12) return;
        if (!moved && except) dismissSide();
        moved = true;
        target = {
          col: Math.max(0, Math.min(GRID.cols - slot.cols, start.col + Math.round(dx / (GRID.cellWidth + GRID.gutter)))),
          row: Math.max(0, Math.min(GRID.rows - slot.rows, start.row + Math.round(dy / (GRID.cellHeight + GRID.gutter)))),
        };
        const box = host.rect(Object.assign({}, slot, target));
        node.style.left = box.left + "px";
        node.style.top = box.top + "px";
        node.classList.add("dragging");
        const stuck = !free(Object.assign({}, slot, target), except);
        node.classList.toggle("blocked", stuck);
        say(stuck ? "No room here" : null);
      };
      const end = () => {
        node.removeEventListener("pointermove", move);
        node.removeEventListener("pointerup", end);
        node.removeEventListener("pointercancel", end);
        const stuck = moved && !free(Object.assign({}, slot, target), except);
        if (moved && !stuck) Object.assign(slot, target);
        done(moved, stuck);
      };
      node.addEventListener("pointermove", move);
      node.addEventListener("pointerup", end);
      node.addEventListener("pointercancel", end);
    });
  }

  /// The corner of the chosen tile pulls it to another size: any size its widget allows, in
  /// whole cells, where there is room. Where it cannot go the tile takes the accent colour, the
  /// bar says why, and the tile stays as it was.
  function stretch(corner, node, slot, info) {
    corner.addEventListener("pointerdown", (event) => {
      event.preventDefault();
      event.stopPropagation();
      corner.setPointerCapture(event.pointerId);
      dismissSide();
      const scale = boardScale();
      const start = { x: event.clientX, y: event.clientY, cols: slot.cols, rows: slot.rows };
      let target = { cols: slot.cols, rows: slot.rows };
      // What is allowed goes by the type size this page will have once saved.
      const type = host.scaleOf(host.lookOf(draft, page));
      const fine = (next) => host.allowed(info, next.cols, next.rows, type) && free(Object.assign({}, slot, next), slot);
      const why = (next) => (fine(next) ? null : host.allowed(info, next.cols, next.rows, type) ? "No room here" : "Not a size this widget takes");
      const move = (e) => {
        const dx = (e.clientX - start.x) / scale, dy = (e.clientY - start.y) / scale;
        target = {
          cols: Math.max(1, Math.min(GRID.cols - slot.col, start.cols + Math.round(dx / (GRID.cellWidth + GRID.gutter)))),
          rows: Math.max(1, Math.min(GRID.rows - slot.row, start.rows + Math.round(dy / (GRID.cellHeight + GRID.gutter)))),
        };
        const box = host.rect(Object.assign({}, slot, target));
        node.style.width = box.width + "px";
        node.style.height = box.height + "px";
        const size = node.querySelector("small");
        size.textContent = `${target.cols} × ${target.rows}`;
        size.hidden = false;
        size.hidden = size.scrollWidth > size.clientWidth;
        node.classList.toggle("blocked", !fine(target));
        say(why(target));
      };
      const end = () => {
        corner.removeEventListener("pointermove", move);
        corner.removeEventListener("pointerup", end);
        corner.removeEventListener("pointercancel", end);
        const reason = why(target);
        if (!reason && (target.cols !== slot.cols || target.rows !== slot.rows)) {
          Object.assign(slot, target);
          did = `${nameOf(slot)} is now ${slot.cols} × ${slot.rows}`;
        }
        draw();
        if (reason) say(`${reason} · left as it was`, 3000);
      };
      corner.addEventListener("pointermove", move);
      corner.addEventListener("pointerup", end);
      corner.addEventListener("pointercancel", end);
    });
  }

  /// Where a tile would be at another of its sizes: where it is if there is room, or else the
  /// first place that has it.
  function atSize(slot, cols, rows) {
    const here = { col: Math.min(slot.col, GRID.cols - cols), row: Math.min(slot.row, GRID.rows - rows), cols, rows };
    return here.col >= 0 && here.row >= 0 && free(here, slot) ? here : findSpot(cols, rows, slot);
  }

  // ---- the panel over the board ------------------------------------------------------------------

  /// Opens the chosen tile's panel. It comes in from the right, unless the tile reaches under
  /// where it would be: then it comes from the left, so the tile's corner, which is how it is
  /// resized, is never covered. The side is settled here, once, and kept while the panel is open,
  /// so nothing done in the panel can take it out from under the finger.
  function openTile(slot) {
    const at = slot.col + slot.cols > GRID.cols - SIDE_COLS ? "left" : "right";
    // A second tap on the tile sends its panel away again: a tile that fills the page leaves
    // no board beside it to tap.
    if (side && side.kind === "tile" && side.slot === slot) { side = null; hush(); return; }
    side = { kind: "tile", slot, at, fresh: true, sheet: 0 };
    hush();
  }

  /// The list of widgets to add comes in over whichever end of the board has less empty room,
  /// so the outline of the new widget can nearly always be shown beside it.
  function openAdd() {
    const empty = (range) => {
      let count = 0;
      for (let col = range.from; col < range.to; col++) for (let rowAt = 0; rowAt < GRID.rows; rowAt++) if (free({ col, row: rowAt, cols: 1, rows: 1 }, null)) count++;
      return count;
    };
    side = { kind: "add", at: empty(covered("left")) < empty(covered("right")) ? "left" : "right", fresh: true, sheet: 0 };
    adding = null;
    chosen = null;
  }

  /// Takes the panel away at once, with the board left as it is: a drag or a resize has begun.
  function dismissSide() {
    if (!side || side.kind === "add") return;
    side = null;
    typing = null;
    const node = root && root.querySelector(".edit-side.over");
    if (!node) return;
    node.classList.remove("settled");
    node.classList.add("leaving");
    setTimeout(() => node.remove(), 200);
  }

  function sidePanel() {
    const body = side.kind === "add" ? addPanel() : side.kind === "keys" ? keysPanel() : tilePanel(side.slot);
    const node = el("aside", { class: `edit-side over ${side.at}` + (side.fresh ? " arriving" : ""), "aria-label": side.kind === "add" ? "Widgets to add" : "Widget settings" }, ...body);
    if (side.fresh) {
      // It starts beyond the edge and is let go a moment later, so it is seen to come in. The
      // second timer puts it in its place whether or not the movement was ever drawn: a panel
      // left outside the glass by a page that was not being painted would be no panel at all.
      setTimeout(() => node.classList.remove("arriving"), 20);
      setTimeout(() => node.classList.add("settled"), 260);
    } else {
      node.classList.add("settled");
    }
    side.fresh = false;
    return node;
  }

  /// Everything about the chosen widget: what it is, Remove, its own settings, its sizes.
  function tilePanel(slot) {
    const info = manifest(slot.widget) || { name: slot.widget, sizes: [], settings: [] };
    slot.settings = slot.settings || {};
    const values = slot.settings;
    // On the ambient page the Ambient widget's choices are the look's, the very ones the Display
    // screen has, so there is one of each and not two that could disagree.
    const shared = onAmbient() && slot.widget === "ambient";
    const held = (key, otherwise) => (shared ? host.lookOf(draft, null)[`ambient_${key}`] : values[key] !== undefined ? values[key] : otherwise);
    const hold = (key, next) => { if (shared) { draft.look = draft.look || {}; draft.look[`ambient_${key}`] = next; } else values[key] = next; };
    const name = info.name || slot.widget;
    const remove = () => {
      keep(widgets().filter((other) => other !== slot));
      did = `Removed ${name} from ${onAmbient() ? "the ambient page" : pageName(page)}`;
      chosen = null;
      side = null;
      draw();
      hush();
    };
    const head = el("div", { class: "edit-head" },
      el("div", { class: "edit-title" }, el("h1", { text: name }), el("span", { text: info.description || (info.built_in ? "" : "A widget of your own") })),
      button("Remove", remove));

    // The choices and the typed things first, each on a row; then the switches, two across.
    // A setting may say in a line what it changes: `description` in the manifest. A switch that
    // has one takes the whole width with the line under its name, as the Display rules do; any
    // other has it under its row.
    const rows = [];
    const switches = [];
    const said = (setting) => (typeof setting.description === "string" && setting.description.trim() ? setting.description.trim().slice(0, 120) : null);
    const under = (setting, unit) => (said(setting) ? el("div", { class: "edit-described" }, unit, el("p", { class: "edit-note", text: said(setting) })) : unit);
    for (const setting of info.settings || []) {
      const label = setting.label || setting.key;
      const value = held(setting.key, setting.default);
      const set = (next, words) => { hold(setting.key, next); did = words || `${label} set to ${next}`; draw(); };
      if (setting.type === "toggle") {
        switches.push(toggle(label, Boolean(value), (next) => set(next, `${label} ${next ? "on" : "off"}`), said(setting) ? { under: said(setting), cls: "wide" } : null));
      } else if (setting.type === "select") {
        const options = (setting.options || []).map((option) => [option, String(option)]);
        // Beside its name a track has room for seven choices of a finger's width; more go under it.
        rows.push(under(setting, row(label, seg(label, options, value, (next) => set(next), { most: 10 }), { stacked: options.length > 7 })));
      } else if (setting.type === "slider") {
        const least = setting.min !== undefined ? setting.min : 0, most = setting.max !== undefined ? setting.max : 100;
        const shown = el("span", { class: "edit-value", text: String(value) });
        rows.push(under(setting, row(label, el("div", { class: "edit-line" },
          slider({ label, min: least, max: most, step: setting.step || 1, value: Number(value) || least, input: (next) => { hold(setting.key, next); shown.textContent = String(next); }, change: (next) => set(next) }), shown))));
      } else if (setting.type === "colour") {
        rows.push(...colourRows(setting, value, set));
        if (said(setting)) rows.push(el("p", { class: "edit-note", text: said(setting) }));
      } else {
        // Text: a button holding what is there now, which brings the keyboard into this panel.
        const text = value === undefined || value === null ? "" : String(value);
        const field = el("button", { type: "button", class: "edit-field", "aria-label": `${label}: ${text}`, onclick: () => {
          typing = { title: label, under: `For ${name}`, text, most: TEXT_MOST, use: "Use text", upper: text.length === 0,
            done: (typed) => { side = { kind: "tile", slot, at: side.at, sheet: 0 }; typing = null; set(typed, `${label} changed`); },
            back: () => { side = { kind: "tile", slot, at: side.at, sheet: 0 }; typing = null; draw(); } };
          side = { kind: "keys", slot, at: side.at };
          draw();
          hush();
        } }, el("span", { class: text ? null : "edit-unset", text: text || "Tap to type" }));
        rows.push(under(setting, row(label, field)));
      }
    }
    // Six places to a block, three rows of two; a switch with a line under it takes a whole row.
    let block = [], places = 0;
    for (const one of switches) {
      const takes = one.classList.contains("wide") ? 2 : 1;
      if (places + takes > 6) { rows.push(el("div", { class: "edit-switches" }, ...block)); block = []; places = 0; }
      // A wide one starts a row of its own, so the place beside a single switch before it is spent.
      if (takes === 2 && places % 2 === 1) places += 1;
      block.push(one);
      places += takes;
    }
    if (block.length) rows.push(el("div", { class: "edit-switches" }, ...block));
    if (rows.length === 0) rows.push(el("p", { class: "edit-note", text: "This widget has no settings of its own." }));
    if (shared) rows.push(el("p", { class: "edit-note", text: "The same choices as under Display. The backdrop is the page's own and stays if this is removed." }));

    // The sizes it was designed at, and the one it has if that is none of them.
    const sizes = listed(info);
    if (!sizes.some((size) => size[0] === slot.cols && size[1] === slot.rows)) sizes.unshift([slot.cols, slot.rows]);
    const chips = sizes.map(([cols, rows]) => {
      const now = cols === slot.cols && rows === slot.rows;
      const spot = now ? slot : atSize(slot, cols, rows);
      return button(`${cols} × ${rows}`, () => {
        if (now) return;
        Object.assign(slot, spot);
        did = `${name} is now ${cols} × ${rows}`;
        draw();
      }, { cls: "chip mono", pressed: now, disabled: !spot });
    });
    return [head, el("div", { class: "edit-rows" }, ...rows), el("div", { class: "edit-foot" }, el("span", { class: "edit-lab" }, el("span", { text: "Size" })), el("div", { class: "edit-chips" }, ...chips))];
  }

  // A colour setting is kept as "#rrggbb", which is what the Mac's colour picker gave when that
  // was the control, and so what widgets already read.
  const twoHex = (part) => Math.round(part * 255).toString(16).padStart(2, "0");
  /// The colour the hue slider stands for, at the strength the accent's own slider uses.
  function hexOfHue(hue) {
    const saturation = 0.92, light = 0.62;
    const spread = saturation * Math.min(light, 1 - light);
    const part = (n) => { const k = (n + hue / 30) % 12; return light - spread * Math.max(-1, Math.min(k - 3, 9 - k, 1)); };
    return `#${twoHex(part(0))}${twoHex(part(8))}${twoHex(part(4))}`;
  }
  function hueOfHex(hex) {
    const [r, g, b] = [1, 3, 5].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255);
    const most = Math.max(r, g, b), spread = most - Math.min(r, g, b);
    if (spread === 0) return 0;
    const sixth = most === r ? ((g - b) / spread) % 6 : most === g ? (b - r) / spread + 2 : (r - g) / spread + 4;
    return Math.round(((sixth * 60) + 360) % 360);
  }
  const asHex = (value) => (typeof value === "string" && /^#[0-9a-f]{6}$/i.test(value) ? value.toLowerCase() : null);
  const hueColour = (hue) => `hsl(${hue} 92% 62%)`;

  /// A colour: the widget's own default and the accent colours to tap, and under them a slider
  /// for any other hue. The Mac's colour picker opens a window of its own, which a finger on
  /// the panel cannot reach.
  function colourRows(setting, value, set) {
    const label = setting.label || setting.key;
    const current = asHex(value) || asHex(setting.default) || "#f4f5f7";
    const first = asHex(setting.default);
    const offered = (first ? [first] : []).concat(Object.keys(host.accents).map((name) => host.accents[name][0].toLowerCase()).filter((colour) => colour !== first));
    const shown = el("i", { class: "edit-hue", style: `background:${current}` });
    const swatches = el("div", { class: "edit-swatches" }, ...offered.map((colour) =>
      el("button", { type: "button", class: "edit-swatch", "aria-label": colour, "aria-pressed": String(colour === current), style: `--swatch:${colour}`, onclick: () => set(colour, `${label} changed`) })));
    let hue = hueOfHex(current);
    const hueSlider = slider({ label: `${label}: hue`, cls: "hue", min: 0, max: 360, step: 4, value: hue,
      input: (next) => { hue = next; shown.style.background = hexOfHue(next); }, change: () => set(hexOfHue(hue), `${label} changed`) });
    return [row(label, swatches), row("Any hue", el("div", { class: "edit-line" }, hueSlider, shown))];
  }

  // ---- adding a widget ---------------------------------------------------------------------------

  /// The largest empty rectangle on the page, as [cols, rows], or null if it is full.
  function room() {
    let best = null;
    for (let row = 0; row < GRID.rows; row++) {
      for (let col = 0; col < GRID.cols; col++) {
        let widest = GRID.cols - col;
        for (let rows = 1; row + rows <= GRID.rows && widest > 0; rows++) {
          let cols = 0;
          while (cols < widest && free({ col: col + cols, row: row + rows - 1, cols: 1, rows: 1 }, null)) cols++;
          widest = cols;
          if (widest > 0 && (!best || widest * rows > best[0] * best[1])) best = [widest, rows];
        }
      }
    }
    return best;
  }

  /// The list of what can be added. Tapping one shows, as a dashed outline on the board, where
  /// it will go, which can be dragged elsewhere; the sizes it comes in are under the list, and
  /// the last button adds it.
  function addPanel() {
    const avoid = covered(side.at);
    // The Ambient widget, with its clock and figures, is for the ambient page alone.
    const choices = Array.from(host.manifests.values()).filter((info) => info.id !== "rail" && (info.id !== "ambient" || onAmbient())).map((info) => {
      const sizes = listed(info).map((size) => ({ size, spot: findSpot(size[0], size[1], null, avoid) }));
      return { info, sizes, here: widgets().some((slot) => slot.widget === info.id), fits: sizes.find((entry) => entry.spot) || null };
    });
    const biggest = room();
    // A widget there is no room for here can go on a page of its own, while there may be another.
    const elsewhere = !onAmbient() && draft.pages.length < PAGES_MOST;
    // On the ambient page the usual thing in the way is the Ambient widget, which starts as large as the page.
    const filled = onAmbient() && widgets().some((slot) => slot.widget === "ambient" && slot.cols * slot.rows >= GRID.cols * GRID.rows / 2);
    const head = el("div", { class: "edit-head" },
      el("div", { class: "edit-title" }, el("h1", { text: `Add to ${pageName(page)}` }),
        el("span", { text: biggest ? `Room for ${biggest[0]} × ${biggest[1]}` : "No room on this page" })));

    // Twelve to a sheet; more than that, which takes widgets of the owner's own, turn over.
    const PER = 12;
    const sheets = Math.ceil(choices.length / PER);
    side.sheet = Math.min(side.sheet, sheets - 1);
    const list = el("div", { class: "edit-choices" }, ...choices.slice(side.sheet * PER, side.sheet * PER + PER).map(({ info, here, fits }) => {
      // A widget can be on a page more than once: two clocks, two grids of actions. One that is
      // there already says so, and can still be added while there is room.
      const full = !fits ? (elsewhere ? "Goes on a new page" : "No room on this page") : null;
      const state = full || (here ? "On this page · add another" : null);
      const picked = adding && adding.id === info.id;
      const first = listed(info)[0];
      return el("button", { type: "button", class: "edit-choice", "aria-pressed": String(Boolean(picked)), disabled: !fits && !(elsewhere && first), onclick: () => {
        // With no room here it is picked for a new page, where it has the top left corner.
        adding = fits ? { id: info.id, spot: Object.assign({}, fits.spot) } : { id: info.id, fresh: true, spot: { col: 0, row: 0, cols: first[0], rows: first[1] } };
        draw();
      } }, el("span", { text: info.name || info.id }), el("small", { text: state || info.description || (info.built_in ? `${fits.size[0]} × ${fits.size[1]}` : "A widget of your own") }));
    }));
    const turn = sheets > 1 ? button(`More · ${side.sheet + 1} of ${sheets}`, () => { side.sheet = (side.sheet + 1) % sheets; draw(); hush(); }, { cls: "chip" }) : null;

    const picked = adding ? choices.find((entry) => entry.info.id === adding.id) : null;
    // The sizes it can go in at, of those there is room for: the first three, which is what
    // fits beside the button. Once added it can be pulled to any size it takes.
    const chips = picked ? picked.sizes.filter((entry) => adding.fresh || entry.spot).slice(0, 3).map(({ size, spot }) => {
      const now = adding.spot.cols === size[0] && adding.spot.rows === size[1];
      return button(`${size[0]} × ${size[1]}`, () => { if (!now) { adding.spot = adding.fresh ? { col: 0, row: 0, cols: size[0], rows: size[1] } : Object.assign({}, spot); draw(); } }, { cls: "chip mono", pressed: now });
    }) : [];
    const add = () => {
      const info = picked.info;
      const settings = {};
      (info.settings || []).forEach((setting) => { settings[setting.key] = setting.default; });
      const added = Object.assign({ widget: info.id, settings }, adding.spot);
      // The new page and the widget on it are one change, and one step for Undo.
      if (adding.fresh) page = newPage();
      widgets().push(added);
      did = adding.fresh ? `Added ${info.name || info.id} on a new page, ${pageName(page)}` : `Added ${info.name || info.id} to ${onAmbient() ? "the ambient page" : pageName(page)}`;
      adding = null;
      // Straight to the new widget's own panel, on the board, where it can be moved and resized.
      section = "layout";
      chosen = added;
      side = null;
      openTile(added);
      draw();
    };
    const foot = el("div", { class: "edit-foot" },
      picked ? el("div", { class: "edit-chips", role: "group", "aria-label": "Size" }, ...chips) : // A full page says what to do about it, not only that every choice is out of reach.
        el("span", { class: "edit-note", text: !biggest && filled ? "No room. Make the Ambient widget smaller, or remove it." : onAmbient() && biggest ? "For looking at only: any touch sends this page away." : biggest ? "Tap a widget to see where it will go." : elsewhere ? "This page is full. Tap a widget to put it on a new page." : "This page is full. Remove a widget or make one smaller." }),
      turn,
      button(!picked ? "Add" : adding.fresh ? "Add to a new page" : `Add ${picked.info.name || picked.info.id}`, add, { primary: true, cls: "last", disabled: !picked || (!adding.fresh && !free(adding.spot, null)) }));
    return [head, list, foot];
  }

  /// The dashed outline of the widget about to be added, where it will land.
  function ghost() {
    const info = manifest(adding.id) || {};
    const box = host.rect(adding.spot);
    const under = covered(side.at);
    const hidden = adding.spot.col < under.to && adding.spot.col + adding.spot.cols > under.from;
    const node = el("div", { class: "edit-ghost", style: `left:${box.left}px;top:${box.top}px;width:${box.width}px;height:${box.height}px` },
      el("span", { text: info.name || adding.id }), el("small", { text: `${adding.spot.cols} × ${adding.spot.rows}` }));
    drag(node, adding.spot, null, (moved, stuck) => {
      draw();
      if (stuck) say("No room there · put back", 3000);
    });
    if (hidden) queueMicrotask(() => say("The only room is behind this list · drag the outline, or add it and move it", 6000));
    return node;
  }

  // ---- the keyboard ----------------------------------------------------------------------------

  // The panel has no keyboard, so the editor brings its own, in the panel of controls: for a
  // page's name, or a widget's text setting. Ten keys across is as many as fit at a finger's
  // width, so the digits and the marks are a second set, behind the key marked 123.
  const LETTERS = [["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"], ["a", "s", "d", "f", "g", "h", "j", "k", "l"], ["shift", "z", "x", "c", "v", "b", "n", "m", "back"]];
  const MARKS = [["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], ["!", "@", "#", "$", "%", "&", "*", "(", ")", "?"], ["-", "_", "'", "\"", ".", ":", ",", "/", "back"]];

  /// The field, the count and the keys for whatever `typing` holds. A key changes what is shown
  /// in place; nothing else on the screen is drawn again until the text is used or given up.
  function keyboard() {
    const state = typing;
    const typed = el("span", { class: "edit-typed" });
    const field = el("div", { class: "edit-field typing" }, typed, el("i", { class: "edit-caret" }));
    const count = el("span", { class: "edit-count" });
    const keys = el("div", { class: "edit-keys", role: "group", "aria-label": "Keyboard" });
    const show = () => {
      typed.textContent = state.text;
      count.textContent = `${state.text.length} / ${state.most}`;
      // A text longer than the field shows its end, where the typing is.
      field.classList.remove("long");
      field.classList.toggle("long", field.scrollWidth > field.clientWidth);
    };
    const type = (character) => {
      if (state.text.length >= state.most) return;
      state.text += character;
      // Shift holds for one character.
      if (state.upper) { state.upper = false; lay(); }
      show();
    };
    const rub = () => {
      state.text = state.text.slice(0, -1);
      // An empty field starts with a capital.
      const upper = state.text.length === 0;
      if (upper !== state.upper) { state.upper = upper; lay(); }
      show();
    };
    const key = (name) => {
      if (name === "back") return el("button", { type: "button", class: "other", "aria-label": "Delete the last character", onclick: rub }, icon("back", 2.5));
      if (name === "shift") return el("button", { type: "button", class: "other" + (state.upper ? " held" : ""), "aria-label": "Shift", "aria-pressed": String(state.upper), onclick: () => { state.upper = !state.upper; lay(); } }, icon("shift", 2.5));
      const character = state.upper && !state.marks ? name.toUpperCase() : name;
      return el("button", { type: "button", text: character, onclick: () => type(character) });
    };
    function lay() {
      const set = state.marks ? MARKS : LETTERS;
      keys.replaceChildren(
        ...set.map((line, index) => el("div", { class: `edit-key-row r${index}` + (state.marks ? " marks" : "") }, ...line.map(key))),
        el("div", { class: "edit-key-row last" },
          el("button", { type: "button", class: "other mono", text: state.marks ? "abc" : "123", "aria-label": state.marks ? "Letters" : "Digits and marks", onclick: () => { state.marks = !state.marks; lay(); } }),
          el("button", { type: "button", "aria-label": "Space", onclick: () => type(" ") }),
          el("button", { type: "button", class: "use fit", onclick: () => state.done(state.text) }, el("span", { text: state.use }))));
      fit(keys);
    }
    // Shown in a window on the Mac, the Mac's own keyboard types here too.
    state.pressed = (event) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return;
      if (event.key === "Enter") state.done(state.text);
      else if (event.key === "Escape") state.back();
      else if (event.key === "Backspace") rub();
      else if (event.key.length === 1) type(event.key);
      else return;
      event.preventDefault();
    };
    const clear = el("button", { type: "button", class: "edit-btn edit-clear", "aria-label": "Clear the field", onclick: () => { state.text = ""; state.upper = true; state.marks = false; lay(); show(); } }, icon("clear", 2.5));
    lay();
    show();
    // Whether the text is longer than the field can be told only once the field is on screen.
    queueMicrotask(show);
    return { field: el("div", { class: "edit-line" }, field, clear), count, keys };
  }

  /// The keyboard in the panel over the board, for a widget's text setting.
  function keysPanel() {
    const { field, count, keys } = keyboard();
    return [
      el("div", { class: "edit-head" }, el("div", { class: "edit-title" }, el("h1", { text: typing.title }), el("span", { text: typing.under })), count, button("Cancel", () => typing.back())),
      field, el("div", { class: "edit-space" }), keys,
    ];
  }

  // ---- the look -------------------------------------------------------------------------------

  // Which of the look's choices a page may have for itself is the host's to say; the theme,
  // where the bar is and what it shows belong to the whole panel.
  const LOOK_KEYS = ["theme", "density", "accent", "accent_hue", "surface", "background", "rail", "wordmark", "theme_wording", "effects", "arrival", "arrival_again", "continuous_backdrops", "backdrop_quality", "backdrop_palette"];
  const ACCENT_NAMES = { amber: "Amber", cyan: "Cyan", green: "Green", violet: "Violet", rose: "Rose", white: "White" };

  function lookMain() {
    const chips = draft.pages.map((entry, index) => button(pageName(index), () => { page = index; draw(); }, { cls: "page", pressed: index === page }));
    // The picture itself is the real page and the real bar, drawn at three fifths of their
    // size above this box by the host; the box gives them what is behind the widgets.
    const here = host.lookOf(draft, page);
    const stage = el("div", { class: "edit-stage", "aria-label": "The page as it will look" }, el("i", { style: `background:${host.behind(here)}` }));
    // Where the bar is goes under the picture that shows it; it belongs to the whole panel.
    const bar = row("Bar", seg("Where the bar is", [["bottom", "Along the bottom"], ["top", "Along the top"]], draft.look.rail === "top" ? "top" : "bottom", (next) => { draft.look.rail = next; did = `Bar moved to the ${next}`; draw(); hush(); }), { under: lookForPage ? "whole panel" : null, cls: "under" });
    // Beside it, the short effects: a button that says how they stand and brings their own
    // controls to the right-hand column, in place of the look's. They are the whole panel's.
    const on = draft.look.effects !== false;
    bar.append(el("button", { type: "button", class: "edit-btn edit-fx fit", "aria-pressed": String(lookPane === "effects"), onclick: () => { lookPane = lookPane === "effects" ? "look" : "effects"; draw(); hush(); } },
      el("span", { text: "Effects" }), el("small", { text: on ? arrivalName(draft.look) : "Off" })));
    bar.append(el("p", { class: "edit-hint", text: "This is the page as it will look. Nothing is saved until Done." }));
    return el("main", { class: "edit-main look" },
      el("div", { class: "edit-pages" }, ...chips),
      stage,
      bar);
  }

  /// The owner's logo: what is there now, and the two things that can be done about it. The
  /// panel cannot pick a file, so Choose asks the app to open its chooser on the Mac, as the
  /// menu does. Neither is part of the layout: each happens at once, and Undo and Cancel leave
  /// it be. Choose is the same size and in the same place whether or not Remove is beside it.
  function logoRow() {
    const now = host.logo.now();
    const failed = (error) => say(String(error.message || error) === "no_logo_in_this_run" ? "This copy of Wingmirror keeps no logo" : "The Mac did not answer · try again", 5000);
    const preview = el("span", { class: "edit-logo" + (now ? "" : " none"), "aria-label": now ? "The logo in use" : "No logo" }, now ? el("img", { src: now, alt: "" }) : el("span", { text: "None" }));
    const choose = button("Choose on the Mac…", () => {
      host.logo.choose().then(() => say("The file chooser is open on the Mac", 8000), failed);
    }, { cls: "chip" });
    const remove = now ? button("Remove", () => {
      host.logo.remove().then(() => {
        // Without a logo the bar would be left with the mark and no name, so the name comes
        // back, as a change like any other: Undo takes it away again.
        if (!root || !draft || draft.look.wordmark !== false) return say("Logo removed", 5000);
        draft.look.wordmark = true;
        did = "Logo removed · name on the bar shown again";
        draw();
        hush();
      }, failed);
    }, { cls: "chip" }) : null;
    const node = row("Logo", el("div", { class: "edit-line" }, choose, remove), { cls: "logo" });
    node.firstElementChild.append(preview);
    return node;
  }

  /// Draws the logo's row again when the logo has changed: chosen on the Mac, or removed.
  /// Never under a finger, and for a moment afterwards no touch counts: Remove has come or gone.
  function paintLogo() {
    if (!root || section !== "look") return;
    if (finger) { logoOwed = true; return; }
    logoOwed = false;
    const old = root.querySelector(".edit-row.logo");
    if (!old) return;
    const next = logoRow();
    old.replaceWith(next);
    fit(next);
    hush();
  }

  /// Draws the Look screen's picture again if what it shows has changed.
  function stage() {
    clearTimeout(stageTimer);
    // How an arrival is said is nothing the widgets are drawn from, so choosing it leaves the
    // picture as it is: the style can then be played on it at once.
    const key = JSON.stringify([page, draft.pages, Object.assign({}, draft.look, { arrival: null, arrival_again: null })]);
    if (key === stagedAs) return;
    stagedAs = key;
    host.stage(draft, page);
  }

  // ---- the effects ----
  // How a session starting to need the owner is said. "theme" leaves it to the theme.
  const ARRIVALS = [["theme", "Theme's own"], ["quiet", "Quiet"], ["sweep", "Sweep"], ["beacon", "Beacon"], ["ping", "Ping"], ["banner", "Banner"]];
  const ARRIVAL_SAYS = {
    quiet: "A ring draws in to the card.", sweep: "A band of light crosses the panel to the card.", beacon: "The panel's edge lights twice, and the card with it.",
    ping: "Rings go out from the card.", banner: "A strip over the bar's count names the project.",
  };
  const AGAIN = [[0, "Off"], [30, "30 s"], [60, "1 min"], [120, "2 min"]];
  const themesOwn = (chosen) => (host.themes[chosen.theme] || host.themes.classic).arrival || "quiet";
  const arrivalIs = (chosen) => (ARRIVAL_SAYS[chosen.arrival] ? chosen.arrival : themesOwn(chosen));
  const arrivalName = (chosen) => ARRIVALS.find((entry) => entry[0] === arrivalIs(chosen))[1];

  // Display and Effects edit the same saved motion setting for the whole panel.
  function backdropMotion() {
    const look = draft.look;
    const enabled = look.effects !== false;
    const mode = !enabled || look.continuous_backdrops === false ? "off" :
      look.backdrop_quality === "low" ? "low" : "normal";
    const choices = [["normal", "Normal"], ["low", "Low Power"], ["off", "Off"]];
    const hint = !enabled ? "Effects are off" : mode === "off" ? "Still background" :
      mode === "low" ? "Fewer frames" : "Full detail";
    return row("Motion", seg("Backdrop motion", choices, mode, (next) => {
      // Retain the original switch so older installations also honour Off.
      look.continuous_backdrops = next !== "off";
      if (next !== "off") look.backdrop_quality = next;
      did = "Backdrop motion · " + choices.find(c => c[0] === next)[1];
      draw();
    }, { disabled: !enabled }), { under: hint });
  }

  /// The right-hand column while Effects is chosen under the picture: the switch for all of
  /// them, the way a session starting to need the owner is said, and whether it is said again
  /// while the request waits. Choosing a way plays it once on the picture of the page.
  function effectsSide() {
    const on = draft.look.effects !== false;
    const chosen = ARRIVAL_SAYS[draft.look.arrival] ? draft.look.arrival : "theme";
    const own = ARRIVALS.find((entry) => entry[0] === themesOwn(draft.look))[1];
    const play = () => host.previewArrival(draft);
    const styles = seg("When an agent needs you", ARRIVALS, chosen, (next) => {
      draft.look.arrival = next;
      did = next === "theme" ? `An agent needing you is said the theme's own way: ${own}` : `An agent needing you is said with ${ARRIVALS.find((entry) => entry[0] === next)[1]}`;
      draw();
      play();
    }, { most: 3, disabled: !on });
    const again = seg("Say it again", AGAIN, AGAIN.some((entry) => entry[0] === Number(draft.look.arrival_again)) ? Number(draft.look.arrival_again) : 0, (next) => {
      draft.look.arrival_again = next;
      did = next ? `Said again every ${AGAIN.find((entry) => entry[0] === next)[1]} while a request waits` : "Said once only";
      draw();
    }, { disabled: !on });
    return el("aside", { class: "edit-side look", "aria-label": "Effects" },
      el("div", { class: "edit-head" }, el("div", { class: "edit-title" }, el("h1", { text: "Effects" })),
        button("Back to Look", () => { lookPane = "look"; draw(); hush(); }, { cls: "last" })),
      toggle("Effects", on, (next) => { draft.look.effects = next; did = `Effects ${next ? "on" : "off"}`; draw(); hush(); }, { cls: "tall", under: "When you answer a request, and when an agent needs you" }),
      el("hr", {}),
      row("When an agent needs you", styles, { stacked: true }),
      el("p", { class: "edit-note", text: !on ? "Effects are off." : (chosen === "theme" ? `${own}, which is this theme's own. ` : "") + ARRIVAL_SAYS[arrivalIs(draft.look)] }),
      row("Remind", again, { under: "while it waits" }),
      backdropMotion(),
      el("div", { class: "edit-space" }),
      el("div", { class: "edit-foot" },
        el("p", { class: "edit-note", text: "Said again more gently. None of it plays while the Mac is set to reduce motion." }),
        button("Play it", play, { disabled: !on, cls: "last" })));
  }

  function lookSide() {
    if (lookPane === "effects") return effectsSide();
    const current = draft.pages[page];
    // A page's own look starts as the panel's and keeps only what is then changed.
    const own = Object.assign({}, draft.look, current.look || {});
    const values = lookForPage ? own : draft.look;
    const set = (key, value, words) => {
      if (lookForPage && host.perPage.includes(key)) { current.look = current.look || {}; current.look[key] = value; } else { draft.look[key] = value; }
      did = words;
      draw();
      // A choice of text size makes every letter on this screen larger or smaller. The buttons
      // keep their places, and for a moment a tap goes nowhere all the same.
      if (key === "density") hush();
    };
    const scope = seg("Applies to", [[false, "Whole panel"], [true, `${pageName(page)} only`]], lookForPage, (next) => { lookForPage = next; draw(); hush(); }, { cls: "scope" });

    const themes = Object.keys(host.themes).map((id) => [id, host.themes[id].name]);
    const theme = seg("Theme", themes, draft.look.theme, (id) => {
      // A theme is taken whole: its accent, its background and its way with widgets. Each of
      // those can then be changed again on the rows below.
      Object.assign(draft.look, { theme: id, accent: "theme", background: "theme", surface: host.themes[id].surface });
      did = `Theme set to ${host.themes[id].name}`;
      draw();
      hush();
    });
    // A theme with a turn of phrase of its own can keep its look and give the plain words back.
    // The switch for that is there only under such a theme, and the button beside it says less
    // to make room.
    const themed = host.themes[draft.look.theme] || {};
    const wording = themed.wording ? toggle(`${themed.name} wording`, draft.look.theme_wording !== false, (next) => { draft.look.theme_wording = next; did = `${themed.name}'s own wording ${next ? "on" : "off"}`; draw(); }) : null;

    const accents = el("div", { class: "edit-swatches" },
      el("button", { type: "button", class: "edit-swatch theme", "aria-pressed": String(values.accent === "theme"), style: `--swatch:${host.themes[draft.look.theme] ? host.themes[draft.look.theme].accent[0] : host.themes.classic.accent[0]}`, onclick: () => set("accent", "theme", "Accent set to the theme's own") }, el("span", { class: "fit", text: "Theme" })),
      ...Object.keys(host.accents).map((name) => el("button", { type: "button", class: "edit-swatch", "aria-label": ACCENT_NAMES[name] || name, "aria-pressed": String(values.accent === name), style: `--swatch:${host.accents[name][0]}`, onclick: () => set("accent", name, `Accent set to ${ACCENT_NAMES[name] || name}`) })));

    const ownHue = el("button", { type: "button", class: "edit-swatch own", "aria-label": "Your own colour", "aria-pressed": String(values.accent === "custom"), style: `--swatch:${hueColour(values.accent_hue)}`, onclick: () => set("accent", "custom", "Accent set to your own colour") });
    const hue = slider({ label: "Hue of your own accent", cls: "hue", min: 0, max: 360, step: 4, value: Number(values.accent_hue) || 0,
      input: (next) => {
        // Moving it chooses Own. The editor's own colours follow at once; the picture of the
        // page, whose widgets have to be drawn again, a moment after the finger stops.
        const target = lookForPage ? (current.look = current.look || {}) : draft.look;
        target.accent_hue = next;
        target.accent = "custom";
        ownHue.style.setProperty("--swatch", hueColour(next));
        ownHue.setAttribute("aria-pressed", "true");
        accents.querySelectorAll("button").forEach((other) => other.setAttribute("aria-pressed", "false"));
        host.preview(draft, page);
        clearTimeout(stageTimer);
        stageTimer = setTimeout(stage, 250);
      },
      change: () => { did = "Accent set to your own colour"; draw(); } });

    const reset = lookForPage
      ? button("Same as panel", () => { delete current.look; did = `${pageName(page)} looks as the panel does`; draw(); hush(); }, { disabled: !current.look, cls: wording ? "chip" : null })
      : button(wording ? "Defaults" : "Back to defaults", () => { for (const key of LOOK_KEYS) draft.look[key] = host.lookDefaults[key]; did = "Look back to defaults"; draw(); hush(); }, { cls: wording ? "chip" : null });

    return el("aside", { class: "edit-side look", "aria-label": "Look" },
      el("div", { class: "edit-head" }, el("div", { class: "edit-title" }, el("h1", { text: "Look" })), scope),
      row("Theme", theme, { under: lookForPage ? "whole panel" : null }),
      row("Text size", seg("Text size", [["large", "Large", 1.12], ["standard", "Standard", 1], ["fine", "Fine", 0.86]], values.density, (next) => set("density", next, `Text size set to ${next[0].toUpperCase()}${next.slice(1)}`))),
      row("Accent", accents, { cls: "accent" }),
      row("Own colour", el("div", { class: "edit-line" }, hue, ownHue)),
      row("Widget style", seg("Widget style", [["flat", "Flat, with rules"], ["cards", "Cards"]], values.surface, (next) => set("surface", next, `Widget style set to ${next === "cards" ? "Cards" : "Flat"}`))),
      row("Background", seg("Background", [["theme", "Theme"], ["black", "Black"], ["graphite", "Graphite"], ["dusk", "Dusk"], ["glow", "Glow"]], values.background, (next) => set("background", next, `Background set to ${next === "theme" ? "the theme's own" : next[0].toUpperCase() + next.slice(1)}`))),
      logoRow(),
      el("div", { class: "edit-foot" },
        // With the theme's own switch beside it there is room for fewer words.
        toggle(wording ? "Name on the bar" : "“wingmirror” on the bar", draft.look.wordmark !== false, (next) => { draft.look.wordmark = next; did = `Name on the bar ${next ? "shown" : "hidden"}`; draw(); }),
        wording, reset));
  }

  // ---- the display -----------------------------------------------------------------------------

  // The Edge's brightness and power, and the two rules that move them, are not part of the
  // layout: each goes to the bus as it is touched, and Undo and Cancel leave it alone. What the
  // ambient page shows is part of the layout, and is saved with Done like every other choice.

  function loadDisplay() {
    host.display.read().then((state) => { disp.state = state; disp.reason = null; }, () => { disp.state = null; disp.reason = NOT_ANSWERING; }).then(paintDisplay);
    host.display.rules().then((rules) => { disp.rules = rules; }, () => { disp.rules = null; }).then(paintDisplay);
  }

  /// One write at a time: while one is on its way the newest level waits, and any between are
  /// dropped, so a finger drawn along the slider does not queue a hundred of them.
  function displayFailed(error) {
    if (error.message === "display_recovery_not_saved") {
      say("Could not save wake brightness · check disk space and permissions", 8000);
      loadDisplay();
    } else {
      disp.state = null;
      disp.reason = NOT_ANSWERING;
    }
  }

  function sendBrightness(level) {
    disp.wanted = level;
    if (disp.flying) return;
    const fly = () => {
      const next = disp.wanted;
      disp.wanted = null;
      disp.flying = true;
      host.display.set({ brightness: next }).then((state) => { disp.state = state; disp.reason = null; }, displayFailed).then(() => {
        disp.flying = false;
        if (disp.wanted !== null) fly(); else paintDisplay();
      });
    };
    fly();
  }

  const act = (work) => work.then((state) => { if (state && state.max) { disp.state = state; disp.reason = null; } }, displayFailed).then(paintDisplay);

  function brightBlock() {
    const state = disp.state;
    if (!state && noEdge()) {
      return el("section", { class: "edit-bright off", "aria-label": "Brightness" },
        el("div", { class: "edit-bright-head" }, el("h1", { text: "Brightness" })),
        el("p", { class: "edit-hint", text: NEEDS_EDGE }));
    }
    const most = state ? (state.max && state.max.brightness) || 100 : 100;
    const percentOf = (level) => Math.round((level / most) * 100);
    const calm = disp.rules && typeof disp.rules.calm_brightness === "number" ? Math.min(disp.rules.calm_brightness, most) : null;
    const value = el("span", { class: "edit-figure", text: state ? `${percentOf(state.brightness)}%` : "" });
    const bar = slider({ label: "Brightness", cls: "bright", min: 0, max: most, step: 1, value: state ? state.brightness : 0, disabled: !state, mark: state ? calm : null,
      input: (level) => { value.textContent = `${percentOf(level)}%`; sendBrightness(level); }, change: (level) => sendBrightness(level) });
    const stepBy = Math.max(1, Math.round(most * 0.05));
    const nudge = (by) => { const level = Math.max(0, Math.min(most, disp.state.brightness + by)); disp.state = Object.assign({}, disp.state, { brightness: level }); bar.set(level); value.textContent = `${percentOf(level)}%`; sendBrightness(level); };
    return el("section", { class: "edit-bright" + (state ? "" : " off"), "aria-label": "Brightness" },
      el("div", { class: "edit-bright-head" }, el("h1", { text: "Brightness" }), value, el("div", { class: "edit-space" }),
        el("span", { class: state ? "edit-hint" : "edit-reason", text: state ? (calm !== null ? `Dims to ${percentOf(calm)}% when nothing needs you` : "") : disp.reason || "Asking the Edge…" })),
      el("div", { class: "edit-bright-line" },
        button("", () => nudge(-stepBy), { icon: "minus", label: "Dimmer", cls: "square", disabled: !state || state.brightness <= 0 }), bar,
        button("", () => nudge(stepBy), { icon: "plus", label: "Brighter", cls: "square", disabled: !state || state.brightness >= most })));
  }

  function nowBlock() {
    const off = !disp.state;
    const here = !(off && noEdge());   // blanking and the picture are the Edge's, and are left out without one
    const big = (title, under, work, disabled) => el("button", { type: "button", class: "edit-now-button", disabled, onclick: work }, el("span", { class: "fit", text: title }), el("small", { text: under }));
    return el("section", { class: "edit-now", "aria-label": "Now" },
      here && big("Blank now", "Goes dark. A tap wakes it.", () => act(host.display.set({ power: "blank" })), off),
      big("Show ambient now", "Until a touch, or an agent needs you.", () => host.showAmbient(draft), !host.manifests.has("ambient")),
      here && big("Reset picture", "Contrast and colour back to fixed values.", () => act(host.display.reset()), off));
  }

  function rulesBlock() {
    const rules = disp.rules;
    if (!disp.state && noEdge()) return el("div", { class: "edit-rules" }, el("p", { class: "edit-hint", text: RULES_NEED_EDGE }));
    const off = !disp.state || !rules;
    const put = (change) => host.display.setRules(change).then((next) => { disp.rules = next; }, (error) => {
      say(error.message === "display_rules_not_saved" ? "Rules unchanged · check disk space and permissions" : "Could not change rules · try again", 8000);
    }).then(paintDisplay);
    const dims = Boolean(rules) && typeof rules.calm_brightness === "number";
    const wakes = Boolean(rules) && rules.wake_on_attention === true;
    // The same two rules as the menu's, written the same way: dimming goes to 30 while nothing
    // needs you and comes back to the level it has now, or 60 if that is higher.
    const level = disp.state ? disp.state.brightness : 95;
    return el("div", { class: "edit-rules" },
      toggle("Dim when calm, brighten when needed", dims, () => put(dims ? { calm_brightness: null, attention_brightness: null } : { calm_brightness: 30, attention_brightness: Math.max(level, 60) }), { cls: "tall", disabled: off, under: "Down to 30% until something needs you" }),
      toggle("Wake when an agent needs you", wakes, () => put({ wake_on_attention: !wakes }), { cls: "tall", disabled: off, under: "A blanked panel lights for a request" }));
  }

  /// Draws again the parts of the Display screen that show the Edge's own state. Never while a
  /// finger is down: the state can change several times a second, and a button replaced between
  /// the touch and the lift loses the tap.
  function paintDisplay() {
    if (!root || section !== "display") return;
    if (finger) { owed = true; return; }
    owed = false;
    for (const [name, build] of [[".edit-bright", brightBlock], [".edit-now", nowBlock], [".edit-rules", rulesBlock]]) {
      const old = root.querySelector(name);
      if (!old) continue;
      const next = build();
      old.replaceWith(next);
      fit(next);
    }
  }

  function paletteRow() {
    const palettes = window.wmBackdrop.palettes;
    const selected = Object.hasOwn(palettes, draft.look.backdrop_palette) ? draft.look.backdrop_palette : "Theme";
    const group = el("div", { class: "edit-palettes", role: "group", "aria-label": "Backdrop colours" });
    for (const [name, colours] of Object.entries(palettes)) {
      const stops = colours.map(ink => ink === "currentColor" ? "var(--wm-accent)" : ink);
      const swatch = el("i", { "aria-hidden": "true", style: `background:linear-gradient(110deg,${stops.join(",")})` });
      group.append(el("button", { type: "button", "aria-pressed": String(name === selected), onclick: () => {
        if (name === selected) return;
        draft.look.backdrop_palette = name;
        did = `Backdrop colours · ${name} on Agents and Ambient`;
        draw();
        hush();
      } }, swatch, el("span", { text: name })));
    }
    return row("Colours", group, { under: "Agents + Ambient", cls: "palette" });
  }

  function displayMain() {
    const minutes = Number(draft.look.ambient_minutes) || 0;
    ambientBox = el("div", { class: "edit-ambient-frame" });
    return el("main", { class: "edit-main display" },
      brightBlock(),
      el("div", { class: "edit-display-lower" },
        el("section", { class: "edit-ambient", "aria-label": "The ambient page" },
          el("span", { class: "edit-lab" }, el("span", { text: minutes > 0 ? `Ambient page, shown after ${minutes} quiet minutes` : "Ambient page, not shown by itself" })),
          ambientBox, paletteRow()),
        nowBlock()));
  }

  function displaySide() {
    const look = draft.look;
    const set = (key, value, words) => { look[key] = value; did = words; draw(); };
    // The clock, the line and the figures are the Ambient widget's. With it taken off the
    // ambient page there is nothing for these four to change.
    const off = !draft.ambient.widgets.some((slot) => slot.widget === "ambient");
    return el("aside", { class: "edit-side display", "aria-label": "Rules and ambient" },
      el("div", { class: "edit-head short" }, el("div", { class: "edit-title" }, el("h1", { text: "By itself" }))),
      rulesBlock(),
      el("hr", {}),
      row("Ambient after", seg("Ambient after", [[0, "Never"], [2, "2 min"], [5, "5 min"], [15, "15 min"]], Number(look.ambient_minutes) || 0, (next) => set("ambient_minutes", next, next ? `Ambient page after ${next} minutes` : "Ambient page not shown by itself"))),
      row("Backdrop", seg("Backdrop", [["drift", "Drift"], ["flow", "Flow"], ["stars", "Stars"], ["silk", "Silk"]], look.ambient_style, (next) => set("ambient_style", next, `Ambient backdrop set to ${next[0].toUpperCase()}${next.slice(1)}`))),
      backdropMotion(),
      row("Clock", seg("Clock", [["large", "Large"], ["small", "Small"], ["off", "Off"]], look.ambient_clock, (next) => set("ambient_clock", next, `Ambient clock ${next}`), { disabled: off })),
      el("div", { class: "edit-switches" },
        toggle("Quotes under the clock", look.ambient_quotes === true, (next) => set("ambient_quotes", next, `Ambient quotes ${next ? "on" : "off"}`), { disabled: off }),
        toggle("Agent and quota figures", look.ambient_figures !== false, (next) => set("ambient_figures", next, `Ambient figures ${next ? "shown" : "hidden"}`), { disabled: off }),
        toggle("Ambient button on the bar", look.ambient_button === true, (next) => set("ambient_button", next, `Ambient button ${next ? "on" : "off"}`)),
        // Off unless asked for: the clock wanders so that it does not sit on the same pixels all day.
        toggle("Keep the clock still", look.ambient_still === true, (next) => set("ambient_still", next, `Ambient clock ${next ? "kept still" : "left to wander"}`), { disabled: off })),
      el("div", { class: "edit-space" }),
      el("p", { class: "edit-note", text: off ? "The Ambient widget is not on the ambient page, so there is no clock or figure to set. Layout, Ambient puts it back." : (!disp.state && noEdge() ? "The ambient page is arranged under Layout and saved with Done." : "Brightness, Blank, Reset and both rules apply immediately. Tap Done to save the other settings.") }));
  }

  // ---- pages ----------------------------------------------------------------------------------

  /// What the Pages screen's keyboard is on: the name of the page chosen there.
  function nameTyping() {
    const index = named;
    const current = draft.pages[index];
    return { text: current.name || "", most: NAME_MOST, use: "Use name", upper: !current.name, marks: false,
      // A name of nothing but spaces is no name: the page keeps the one it had.
      done: (text) => {
        const before = pageName(index);
        if (text.trim() && text.trim() !== current.name) { current.name = text.trim(); did = `Renamed ${before} to ${current.name}`; }
        typing = nameTyping();
        draw();
      },
      back: () => { typing = nameTyping(); draw(); } };
  }

  /// Puts an empty page after the others and says where it is in the list.
  function newPage() {
    let number = draft.pages.length + 1;
    const taken = new Set(draft.pages.map((entry) => entry.id));
    while (taken.has(`page-${number}`)) number++;
    draft.pages.push({ id: `page-${number}`, name: `Page ${number}`, widgets: [] });
    return draft.pages.length - 1;
  }

  function pagesMain() {
    const count = draft.pages.length;
    const move = (index, by) => {
      const other = pageName(index + by);
      draft.pages.splice(index + by, 0, draft.pages.splice(index, 1)[0]);
      if (page === index) page += by; else if (page === index + by) page -= by;
      if (named === index) named += by; else if (named === index + by) named -= by;
      did = `Moved ${pageName(index + by)} ${by < 0 ? "before" : "after"} ${other}`;
      typing = nameTyping();
      draw();
      // The cards have changed places, and with them the buttons under the finger.
      hush();
    };
    // No question asked, however much is on the page: Undo brings it back, and the bar says so.
    const remove = (index) => {
      did = `Deleted ${pageName(index)} · Undo brings it back`;
      draft.pages.splice(index, 1);
      page = Math.max(0, Math.min(page > index ? page - 1 : page, draft.pages.length - 1));
      named = Math.max(0, Math.min(named > index ? named - 1 : named, draft.pages.length - 1));
      typing = nameTyping();
      draw();
      hush();
    };
    const cards = draft.pages.map((entry, index) => {
      const name = pageName(index);
      const facts = [`${entry.widgets.length} widget${entry.widgets.length === 1 ? "" : "s"}`];
      if (index === 0) facts.push("shown first");
      if (entry.id && namesThen[entry.id] !== undefined && namesThen[entry.id] !== name) facts.push(`was “${namesThen[entry.id]}”`);
      if (entry.look) facts.push("its own look");
      const mini = el("div", { class: "edit-mini", "aria-hidden": "true" }, ...entry.widgets.map((slot) =>
        el("i", { style: `grid-column:${slot.col + 1} / span ${slot.cols};grid-row:${slot.row + 1} / span ${slot.rows}` })));
      const selected = index === named;
      return el("article", { class: "edit-card" + (selected ? " chosen" : "") },
        mini,
        el("div", { class: "edit-card-name" }, el("span", { text: name }), el("small", { text: facts.join(" · ") })),
        el("div", { class: "edit-card-buttons" },
          button("", () => move(index, -1), { icon: "left", label: `Move ${name} left`, disabled: index === 0 }),
          button("", () => move(index, 1), { icon: "right", label: `Move ${name} right`, disabled: index >= count - 1 }),
          // The card being named offers Delete where the others offer Rename.
          selected ? button("Delete", () => remove(index), { cls: "wide", disabled: count <= 1 })
            : button("Rename", () => { named = index; page = index; typing = nameTyping(); draw(); hush(); }, { cls: "wide" })));
    });
    const add = () => {
      page = named = newPage();
      did = `Added ${pageName(page)}`;
      typing = nameTyping();
      draw();
      hush();
    };
    if (count < PAGES_MOST) cards.push(el("button", { type: "button", class: "edit-card add", onclick: add }, icon("plus", 1.5), el("span", { text: "Add a page" }), el("small", { text: "Starts empty" })));
    return el("main", { class: "edit-main pages" },
      el("div", { class: "edit-bright-head" }, el("h1", { text: "Pages" }), el("span", { class: "edit-hint", text: `In the order of their tabs on the bar. ${count >= PAGES_MOST ? "Six is the most." : "Six at most."}` })),
      el("div", { class: "edit-cards" + (cards.length > 4 ? " narrow" : ""), style: `--n:${Math.max(4, cards.length)}` }, ...cards));
  }

  function pagesSide() {
    const { field, count, keys } = keyboard();
    return el("aside", { class: "edit-side pages", "aria-label": "Rename page" },
      el("div", { class: "edit-head short" }, el("div", { class: "edit-title" }, el("h1", { text: "Name this page" })), count),
      el("span", { class: "edit-lab" }, el("span", { text: `Shown on its tab · page ${named + 1} of ${draft.pages.length}` })),
      field,
      el("div", { class: "edit-chips" }, ...SUGGESTED.map((name) => button(name, () => typing.done(name), { cls: "chip round" }))),
      el("div", { class: "edit-space" }),
      keys);
  }

  // ---- the bar and the sections ------------------------------------------------------------------

  /// A button that throws work away for good asks first, in its own place: the first tap turns
  /// it into the question, a second within a few seconds is the answer, and a tap anywhere else
  /// or no tap at all withdraws it. It asks only when there is something to lose. Only Cancel
  /// is such a button; whatever else is taken away, Undo brings back.
  function arm(key) {
    clearTimeout(armedTimer);
    armed = key;
    if (key) armedTimer = setTimeout(() => { armed = null; if (root) draw(); }, 4000);
  }
  function sure(key, text, question, losing, act) {
    const asking = armed === key;
    return el("button", { type: "button", class: "edit-act fit" + (asking ? " edit-sure" : ""), onclick: () => {
      if (!asking && losing()) { arm(key); draw(); return; }
      arm(null);
      act();
    } }, el("span", { text: asking ? question : text }));
  }

  /// Moves to another section. What was under the finger is something else afterwards, so for
  /// a moment no touch counts.
  function go(name) {
    if (name === section && name !== "widgets") return;
    if (section === "display" && ambientBox) { host.ambientPreview(ambientBox, null); ambientBox = null; }
    // Look and Pages are about the numbered pages; from the ambient page they open on the one on show.
    if (onAmbient() && (name === "look" || name === "pages")) page = numbered();
    section = name;
    side = null;
    adding = null;
    typing = null;
    if (name === "widgets") openAdd();
    if (name === "pages") { named = page; typing = nameTyping(); }
    if (name === "display") loadDisplay();
    draw();
    hush();
  }

  /// What the bar says: why a tile cannot go where it is held, or else the last change made,
  /// or else what can be done here.
  function usual() {
    if (lastSaid) return lastSaid;
    if (section === "layout" && onAmbient() && widgets().length === 0) return "Only the backdrop is shown · tap Widgets to add to it";
    if (section === "layout") return widgets().length ? "Drag a widget to move it. Tap it for its settings; drag its corner to resize." : "Nothing on this page · tap Widgets to add one";
    if (section === "widgets" && adding && adding.fresh) return "There is no room on this page, so it will go on a new one, after the others.";
    if (section === "widgets") return "The outline shows where a new widget will go. Drag it to put it elsewhere.";
    return "";
  }

  /// A few words in the bar: why a tile cannot go where it is being held, or that it was put
  /// back. With `forMs` they go again by themselves; `null` brings back what was there.
  function say(text, forMs) {
    const label = root && root.querySelector(".edit-status");
    if (!label) return;
    clearTimeout(reasonTimer);
    label.textContent = text === null ? usual() : text;
    label.classList.toggle("edit-reason", text !== null);
    if (text !== null && forMs) reasonTimer = setTimeout(() => { if (label.isConnected) say(null); }, forMs);
  }

  /// Undo, Cancel and Done: the same three, in the same place on the glass, in every section.
  function actions() {
    return [
      el("button", { type: "button", class: "edit-act fit", onclick: undo, disabled: earlier.length === 0 }, icon("undo", 2.5), el("span", { text: "Undo" })),
      sure("cancel", "Cancel", "Discard?", () => signature() !== original, () => { close(); host.redraw(); }),
      el("button", { type: "button", class: "edit-act edit-done fit", onclick: save }, el("span", { text: "Done" })),
    ];
  }

  function sectionButton([name, text]) {
    return el("button", { type: "button", class: "edit-sec", "aria-current": name === section ? "page" : null, onclick: () => go(name) }, icon(name), el("span", { class: "fit", text }));
  }

  /// The bar, in the same place and of the same size in every section. With the board on show
  /// it carries a tab for each page, and the few words go beside it, under the board's far end;
  /// on the other screens the words are in it.
  function bar() {
    if (!board()) return [el("div", { class: "edit-bar" }, el("span", { class: "edit-status", text: usual() }), ...actions())];
    const tabs = draft.pages.map((entry, index) =>
      // The name is in an element of its own so that a long one can be cut short.
      el("button", { type: "button", class: "edit-tab", "aria-current": index === page ? "page" : null, onclick: () => {
        if (index === page) return;
        page = index;
        chosen = null;
        side = null;
        if (section === "widgets") openAdd();
        draw();
        hush();
      } }, el("span", { text: pageName(index) })));
    // After the pages, and set apart from them: the ambient page, which is no page of the bar's.
    const turn = (index) => {
      if (index === page) return;
      page = index;
      chosen = null;
      side = null;
      if (section === "widgets") openAdd();
      draw();
      hush();
    };
    tabs.push(el("button", { type: "button", class: "edit-tab ambient", "aria-current": onAmbient() ? "page" : null, "aria-label": "The ambient page", onclick: () => turn(AMBIENT) }, el("span", { text: pageName(AMBIENT) })));
    return [
      el("div", { class: "edit-bar" }, el("nav", { class: "edit-tabs", "aria-label": "Pages" }, ...tabs), el("div", { class: "edit-space" }), ...actions()),
      // On the ambient page a line stays under the words whatever they say: it is up for hours,
      // and that is the thing to know about what is put on it.
      el("div", { class: "edit-words" + (onAmbient() ? " two" : "") }, el("span", { class: "edit-status", text: usual() }),
        onAmbient() ? el("span", { class: "edit-quiet", text: "Things placed here stay put · only the Ambient clock wanders" }) : null),
    ];
  }

  /// The sections, down the left of every screen.
  function column() {
    const mark = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    for (const [key, val] of Object.entries({ viewBox: "0 -500 894 505", "aria-hidden": "true" })) mark.setAttribute(key, val);
    mark.innerHTML = '<path fill="var(--wm-fg)" d="M5 -495h90v90h-90zM405 -495h90v90h-90zM5 -395h90v90h-90zM405 -395h90v90h-90zM5 -295h90v90h-90zM205 -295h90v90h-90zM405 -295h90v90h-90zM5 -195h90v90h-90zM205 -195h90v90h-90zM405 -195h90v90h-90zM105 -95h90v90h-90zM305 -95h90v90h-90z"></path><rect fill="var(--wm-accent)" x="678" y="-496" width="211" height="496"></rect>';
    return el("nav", { class: "edit-column", "aria-label": "Sections" }, el("div", { class: "edit-column-head" }, mark, el("span", { class: "fit", text: "Settings" })), ...SECTIONS.map(sectionButton));
  }

  // ---- undo ----------------------------------------------------------------------------------

  /// Looks at the draft and, if it is not as it was last time, keeps how it was. Called after
  /// everything that can change it, so no change has to remember to say so. Returns whether
  /// there was one.
  function note() {
    const text = signature();
    const changed = last !== null && text !== last.text;
    if (changed) {
      last.what = did || "A change";
      lastSaid = last.what;
      earlier.push(last);
      if (earlier.length > UNDO_MOST) earlier.shift();
    }
    did = null;
    // The page and the tile go with the state they were seen with, so Undo comes back to them.
    // What is kept is the draft itself, not the filled-in text it is compared by.
    last = { text, draft: JSON.stringify(draft), page, chosen: widgets().indexOf(chosen) };
    return changed;
  }

  function undo() {
    const from = signature();
    let what = null;
    // A step that only grew a tile to fit the type grows it again when drawn, and would look
    // like a tap that did nothing; such a step is passed over for the one before it.
    while (earlier.length > 0) {
      const back = earlier.pop();
      what = back.what;
      draft = JSON.parse(back.draft);
      page = Math.min(back.page, draft.pages.length - 1);
      chosen = widgets()[back.chosen] || null;
      // The panel over the board belonged to a tile of the draft that has just been replaced.
      side = section === "widgets" ? side : null;
      adding = null;
      named = Math.min(named, draft.pages.length - 1);
      if (onAmbient() && (section === "look" || section === "pages")) page = numbered();
      if (section === "pages") typing = nameTyping(); else typing = null;
      if (section === "widgets") openAdd();
      // This state is the new starting point; drawing it must not count as a change.
      last = null;
      draw();
      if (signature() !== from) break;
    }
    lastSaid = what ? `Taken back: ${what}` : null;
    say(null);
    hush();
  }

  // ---- open, draw, save -------------------------------------------------------------------------

  function draw() {
    // A change of type size may have left widgets on this page too small; each is grown where
    // there is room, before the draft is looked at, so the change and the growing it caused
    // are one step for Undo.
    const tight = new Set(widgets().filter(cramped));
    // The screens that set the look show every choice, made or not. They are filled in only
    // there, so a layout saved after some other change keeps the look it came with, no more.
    if (section === "look" || section === "display") draft.look = Object.assign({}, host.lookDefaults, draft.look || {});
    note();
    const parts = [];
    if (board()) {
      const tiles = el("div", { class: "edit-board" }, ...widgets().map((slot) => tile(slot, tight.has(slot))));
      // A touch on the board itself, between the tiles, sends the panel away.
      tiles.addEventListener("pointerdown", (event) => {
        if (event.target !== tiles && !event.target.closest(".edit-empty")) return;
        if (!side && !chosen) return;
        side = null;
        adding = null;
        typing = null;
        chosen = null;
        if (section === "widgets") section = "layout";
        draw();
        hush();
      });
      if (widgets().length === 0 && !adding) tiles.append(el("div", { class: "edit-empty" }, el("span", { class: "edit-lab" }, el("span", { text: onAmbient() ? "Only the backdrop is shown · tap Widgets to add to it" : "Nothing on this page · tap Widgets to add one" }))));
      if (section === "widgets" && adding && !adding.fresh) tiles.append(ghost());
      parts.push(tiles);
      if (side) parts.push(sidePanel());
    } else {
      if (section === "look") parts.push(lookMain(), lookSide());
      else if (section === "display") parts.push(displayMain(), displaySide());
      else parts.push(pagesMain(), pagesSide());
    }
    parts.push(column(), ...bar());
    if (notice) parts.push(notice);
    // The picture of the ambient page that was on show is taken down with its frame.
    const stale = root.querySelector(".edit-ambient-frame");
    if (stale) host.ambientPreview(stale, null);
    if (section !== "display") ambientBox = null;
    root.replaceChildren(...parts);
    root.dataset.section = section;
    document.body.dataset.edit = section;
    // The editor wears the colours of the page being worked on, as they will be once saved.
    host.preview(draft, page);
    if (section === "look") stage();
    if (section === "display" && ambientBox) host.ambientPreview(ambientBox, draft);
    // Which section it is decides whether the page's own widgets can be seen.
    host.tellSeen();
    settle();
  }

  /// What can only be done once the screen is laid out: lettering made to fit, and a panel of
  /// settings too long for its room turned into sheets.
  function settle() {
    fit(root);
    // A tile too narrow for its name and its size shows the name alone.
    root.querySelectorAll(".edit-name small").forEach((size) => { if (size.scrollWidth > size.clientWidth) size.hidden = true; });
    const rows = root.querySelector(".edit-side.over .edit-rows");
    if (!rows || rows.scrollHeight <= rows.clientHeight + 1) return;
    const gap = parseFloat(getComputedStyle(rows).rowGap) || 0;
    const most = rows.clientHeight - 64 - gap;
    const sheets = [[]];
    let used = 0;
    for (const unit of Array.from(rows.children)) {
      const height = unit.offsetHeight + gap;
      if (used + height > most && sheets[sheets.length - 1].length) { sheets.push([]); used = 0; }
      sheets[sheets.length - 1].push(unit);
      used += height;
    }
    side.sheet = Math.min(side.sheet || 0, sheets.length - 1);
    sheets.forEach((units, index) => units.forEach((unit) => { unit.hidden = index !== side.sheet; }));
    rows.append(el("div", { class: "edit-space" }), el("div", { class: "edit-foot plain" },
      el("span", { class: "edit-hint", text: `Settings, ${side.sheet + 1} of ${sheets.length}` }),
      button("More", () => { side.sheet = (side.sheet + 1) % sheets.length; draw(); hush(); }, { cls: "chip" })));
  }

  /// The draft as text, for telling whether anything has been changed. The Look and Display
  /// screens fill in the choices of look never made, so they are filled in here too and do not count.
  const signature = () => JSON.stringify(Object.assign({}, draft, { look: Object.assign({}, host.lookDefaults, draft.look || {}) }));

  function pressed(event) {
    if (!root || !typing || !typing.pressed) return;
    if (section !== "pages" && !(side && side.kind === "keys")) return;
    typing.pressed(event);
  }
  function lifted() {
    finger = false;
    // After the click that follows the lift has been handled.
    if (owed) setTimeout(paintDisplay, 30);
    if (logoOwed) setTimeout(paintLogo, 30);
  }

  function open() {
    if (root) return;
    draft = copy(host.layout());
    // The ambient page is always there to be arranged, as it stands when none has been saved.
    draft.ambient = copy(host.ambientOf(draft));
    section = "layout";
    chosen = null;
    side = null;
    adding = null;
    typing = null;
    notice = null;
    lookForPage = false;
    lookPane = "look";
    stagedAs = "";
    arm(null);
    earlier = [];
    last = null;
    did = null;
    lastSaid = null;
    page = Math.min(host.page(), draft.pages.length - 1);
    namesThen = {};
    draft.pages.forEach((entry, index) => { if (entry.id) namesThen[entry.id] = pageName(index); });
    root = el("div", { id: "editor" });
    // For a moment after the screen has changed under the finger, a touch on anything but the
    // button that was tapped goes nowhere. First in line, so nothing else hears such a touch.
    for (const kind of ["pointerdown", "mousedown", "touchstart", "click"]) {
      root.addEventListener(kind, (event) => {
        if (Date.now() >= hushed.until || (hushed.control && hushed.control.contains(event.target))) return;
        if (window.wingmirrorDiagnostics) window.wingmirrorDiagnostics.why("ignored: settling after a change");
        event.stopImmediatePropagation();
        event.preventDefault();
      }, { capture: true, passive: false });
    }
    root.addEventListener("pointerdown", () => { finger = true; }, true);
    window.addEventListener("pointerup", lifted, true);
    window.addEventListener("pointercancel", lifted, true);
    document.addEventListener("keydown", pressed);
    // A question left unanswered is withdrawn by a touch anywhere but on the button asking it.
    // A tile draws the editor again itself when the touch ends; after a button, it is done here.
    root.addEventListener("pointerdown", (event) => { if (armed && event.target.closest(".edit-tile")) arm(null); }, true);
    root.addEventListener("click", (event) => {
      if (!armed || event.target.closest(".edit-sure")) return;
      arm(null);
      queueMicrotask(() => { if (root) draw(); });
    }, true);
    host.display.watch((value) => {
      if (value) { disp.state = value; disp.reason = null; } else { disp.state = null; disp.reason = NOT_ANSWERING; }
      paintDisplay();
    });
    host.logo.watch(paintLogo);
    panel.append(root);
    document.body.classList.add("editing");
    draw();
    // Taken after the first drawing, which may itself have grown a tile that was too small.
    original = signature();
  }

  function close() {
    const gone = root;
    root = null;
    arm(null);
    clearTimeout(reasonTimer);
    clearTimeout(stageTimer);
    host.display.watch(null);
    host.logo.watch(null);
    if (ambientBox) host.ambientPreview(ambientBox, null);
    ambientBox = null;
    window.removeEventListener("pointerup", lifted, true);
    window.removeEventListener("pointercancel", lifted, true);
    document.removeEventListener("keydown", pressed);
    if (gone) gone.remove();
    draft = null;
    side = null;
    adding = null;
    typing = null;
    notice = null;
    earlier = [];
    last = null;
    finger = false;
    owed = false;
    logoOwed = false;
    hushed = { until: 0, control: null };
    document.body.classList.remove("editing");
    delete document.body.dataset.edit;
    // Whatever the Look screen was showing, the panel goes back to the look that is saved:
    // the old one after Cancel, the new one after Done.
    host.restoreLook();
    host.tellSeen();
  }

  async function save() {
    // Every page gets the same care as the one on show: a change of type size may have left
    // widgets on the others too small.
    const showing = page;
    for (page = 0; page < draft.pages.length; page++) widgets().forEach(cramped);
    page = AMBIENT;
    widgets().forEach(cramped);
    page = showing;
    // An ambient page left as the panel starts with it is not written down, so a layout that
    // never arranged one stays as it was.
    const next = Object.assign({}, draft);
    if (JSON.stringify(next.ambient) === JSON.stringify(host.ambientDefault)) delete next.ambient;
    try {
      await host.save(next, onAmbient() ? numbered() : showing);
      close();
    } catch (error) {
      // Nothing is lost: the editor stays open with every change in it.
      notice = el("div", { class: "edit-notice", role: "alert" },
        el("h1", { text: "Could not save" }),
        el("p", { text: `The layout was not saved. ${error.reason || String(error.message || error)} Your changes are still here. Tap Done to retry or Cancel to discard them.` }),
        button("Close", () => { notice = null; draw(); hush(); }));
      if (root) { draw(); hush(); }
    }
  }

  // `showsPage` is whether the page and the bar themselves are on show in it, as they are on the
  // Look screen alone; everywhere else the settings area is over them.
  window.wingmirrorEditor = { open, close, isOpen: () => root !== null, showsPage: () => root !== null && section === "look" };
})();
