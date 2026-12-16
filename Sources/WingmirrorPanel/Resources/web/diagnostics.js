// What a tap landed on and what came of it, for the diagnostics. This file is loaded only while
// diagnostics are being recorded, by the panel's page and by each built-in widget, and it only
// watches: it listens in passing, never stops an event and never changes what a tap does.
//
// A control is known by a short fixed word for what it is ("Approve", "tab", "card"), which the
// page or widget gives through `name`. The words on a button are never read, since they can be
// a project's name or an agent's own text.
(() => {
  "use strict";

  /// Follows taps in this document. `options.name(element)` gives `{ node, label, key, plain }`:
  /// the control the element belongs to, the word for it, something that tells it from others
  /// of the same word (kept here, never written), and whether it is no control at all.
  /// `options.disabled(node)` gives why a control cannot be pressed, or null.
  /// `options.write(kind, text, age)` writes a line; `age` is how long ago, in milliseconds, the
  /// touch it is about began, so that it can be given the right touch's name.
  window.wingmirrorTaps = (options) => {
    let tap = null;       // the touch in hand
    let failed = null;    // the last tap that came to nothing: { label, key, plain, why, at }
    const quiet = { capture: true, passive: true };
    const under = (event) => (Number.isFinite(event.clientX) && event.clientX > -5000 ? document.elementFromPoint(event.clientX, event.clientY) : null);
    const named = (element) => (element && options.name(element)) || { node: element, label: "nothing", key: "", plain: true };

    function down(event) {
      if (tap) finish();
      const control = named(under(event) || event.target);
      tap = { at: performance.now(), control, x: event.clientX, y: event.clientY, why: [], did: false, click: false, dead: control.node && options.disabled ? options.disabled(control.node) : null };
    }

    function up(event) {
      if (!tap || tap.lifted) return;
      tap.lifted = performance.now();
      const element = under(event);
      tap.off = !element;
      tap.onto = element ? named(element) : null;
      tap.gone = !!tap.control.node && !tap.control.node.isConnected;
      tap.far = tap.off ? 0 : Math.round(Math.hypot(event.clientX - tap.x, event.clientY - tap.y));
      // After the click that follows the lift, and whatever its handlers have to say.
      tap.timer = setTimeout(finish, 80);
    }

    function click(event) {
      if (tap && named(event.target).node === tap.control.node) tap.click = true;
    }

    function finish() {
      if (!tap) return;
      const done = tap;
      tap = null;
      clearTimeout(done.timer);
      const control = done.control;
      const other = done.onto && done.onto.node !== control.node ? done.onto : null;
      const said = done.why.slice();
      if (done.dead) said.unshift(`ignored: button disabled (${done.dead})`);
      if (!done.lifted) said.push("no click: the finger never came up");
      else if (done.off) said.push("no click: the touch ended off the panel");
      else if (!done.click && !done.did && done.gone) said.push("no click: the card was redrawn under the finger");
      else if (!done.click && !done.did && other) said.push("no click: down and up on different controls");
      else if (!done.click && !done.dead && said.length === 0) said.push("no click");
      else if (done.click && said.length === 0) said.push(control.plain ? "click, nothing there to press" : "click");
      const held = Math.round((done.lifted || performance.now()) - done.at);
      const what = `${control.label}${other ? ` to ${other.label}` : ""}, ${held} ms${done.far > 12 ? `, moved ${done.far} px` : ""}`;
      const age = performance.now() - done.at;
      options.write("tap", `${what}; ${said.join("; ")}`, age);
      // A second try is the same control again, or a control on a card whose last tap fell
      // beside its buttons, within three seconds of a tap that came to nothing.
      const same = failed && !control.plain && done.at - failed.at < 3000
        && (failed.plain ? failed.key !== "" && failed.key === control.key : failed.label === control.label && failed.key === control.key);
      if (same) options.write("again", `${control.label}, second try ${Math.round(done.at - failed.at)} ms after {earlier} (${failed.why})`, age);
      const miss = said.find((reason) => reason.startsWith("ignored:") || reason.startsWith("no click"));
      if (done.did) failed = null;
      else if (control.plain) failed = control.key ? { label: control.label, key: control.key, plain: true, why: `landed on the ${control.label}, not on a button`, at: done.at } : null;
      else failed = miss ? { label: control.label, key: control.key, plain: false, why: miss, at: done.at } : null;
    }

    window.addEventListener("pointerdown", down, quiet);
    window.addEventListener("pointerup", up, quiet);
    window.addEventListener("pointercancel", up, quiet);
    window.addEventListener("click", click, quiet);

    return {
      /// Said by the code that handles a tap, at the place it decides what the tap comes to.
      /// A reason that begins "ignored:" is a tap that came to nothing; anything else is one
      /// that did something.
      why(reason) {
        const text = String(reason);
        if (!tap) return options.write("tap", `no touch in hand; ${text}`, 0);
        if (!tap.why.includes(text)) tap.why.push(text);
        if (!text.startsWith("ignored:") && !text.startsWith("no click")) tap.did = true;
      },
      stop() {
        if (tap) clearTimeout(tap.timer);
        tap = null;
        failed = null;
        window.removeEventListener("pointerdown", down, quiet);
        window.removeEventListener("pointerup", up, quiet);
        window.removeEventListener("pointercancel", up, quiet);
        window.removeEventListener("click", click, quiet);
      },
    };
  };

  /// An uncaught error or a refused promise, as one short line: what kind, the message with
  /// anything quoted, and anything like a path or an address, taken out of it, and the file and line. Never more than that: a message
  /// can carry a piece of whatever was being worked on.
  window.wingmirrorFault = (event) => {
    const reason = event.reason !== undefined ? event.reason : event.error;
    const kind = (reason && reason.name) || (event.type === "unhandledrejection" ? "Rejection" : "Error");
    const message = String((reason && reason.message) || event.message || reason || "")
      .replace(/"[^"]*"|'[^']*'|`[^`]*`/g, "…").replace(/\S*\/\S*\/\S*|\S+@\S+/g, "…").replace(/\s+/g, " ").slice(0, 90);
    const file = String(event.filename || "").split("?")[0].split("/").pop();
    const where = file ? ` at ${file.slice(0, 40)}:${Number(event.lineno) || 0}` : "";
    return `${String(kind).slice(0, 30)}: ${message}${where}`;
  };
})();
