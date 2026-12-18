// Shared by Ambient, Agents and custom widgets. Built-in scenes use TWGL and
// WebGL 2. A caller's own 2D canvas and Macs without WebGL use live vector paths.
window.wmBackdrop = (() => {
  "use strict";
  const calm = matchMedia("(prefers-reduced-motion: reduce)");
  const palettes = {
    Theme: ["#93A9CE", "#CBCFE1", "currentColor"],
    Tide: ["#4862FF", "#10B9FF", "#61FFCC"],
    Iris: ["#5C9DFF", "#9B63FF", "#FF80C4"],
    Sunset: ["#C64394", "#FF6846", "#FFD077"],
    Mist: ["#7389A5", "#A4B8CF", "#E1ECFF"],
  };
  function hash(name) {
    let value = 2166136261;
    for (const c of name) value = Math.imul(value ^ c.charCodeAt(0), 16777619);
    return ((value ^ (value >>> 16)) >>> 0) / 4294967296;
  }
  function colours(palette, kind, accent) {
    if (palette !== "Theme" && Object.hasOwn(palettes, palette)) return palettes[palette];
    if (kind === "embers") return ["#C4461E", "#FF8329", "#FFD682"];
    return [...palettes.Theme.slice(0, 2), CSS.supports("color", accent) ? accent : "#FFB020"];
  }
  // Resolve custom CSS accents (including hsl) only when the palette changes.
  function rgb(colour) {
    if (/^#[a-f0-9]{6}$/i.test(colour)) return [1,3,5].map(i => parseInt(colour.slice(i,i+2),16)/255);
    const tile = document.createElement("canvas");
    tile.width = tile.height = 1;
    const ctx = tile.getContext("2d");
    ctx.fillStyle = colour;
    ctx.fillRect(0,0,1,1);
    return Array.from(ctx.getImageData(0,0,1,1).data.slice(0,3), n => n/255);
  }

  // This path also animates from time. No snapshot, CSS translation or
  // accumulated frame is needed when a GPU context isn't available.
  function vectors(ctx, kind, u, inks, count, opaque) {
    const [w,h] = u.size, [left,top,width,height] = u.crop, t = u.time;
    const {sin,cos,PI} = Math;
    const fraction = n => n - Math.floor(n);
    if (opaque) {
      ctx.fillStyle="#000";
      ctx.fillRect(0,0,ctx.canvas.width,ctx.canvas.height);
    } else ctx.clearRect(0,0,ctx.canvas.width,ctx.canvas.height);
    ctx.save();
    ctx.scale(ctx.canvas.width/width,ctx.canvas.height/height);
    ctx.translate(-left,-top);
    ctx.globalCompositeOperation = "lighter";
    function light(x,y,r,ink,alpha) {
      const g = ctx.createRadialGradient(x,y,0,x,y,r);
      g.addColorStop(0,ink);
      g.addColorStop(1,"transparent");
      ctx.fillStyle = g;
      ctx.globalAlpha = alpha*u.strength;
      ctx.fillRect(x-r,y-r,r*2,r*2);
    }
    if (kind === "drift") {
      for (let i=0; i<u.count; i++) {
        const j = i*4;
        light(u.lobes[j]*w,u.lobes[j+1]*h, Math.min(w,h*2)*2.5/Math.sqrt(u.lobes[j+2]),inks[i%3],.52);
      }
    } else if (kind === "silk") {
      const gradient = ctx.createLinearGradient(0,0,w,0);
      for (let j=0; j<=4; j++) gradient.addColorStop(j/4,inks[j%3]);
      ctx.strokeStyle = gradient;
      for (let k=0; k<3; k++) {
        const freq = 5.4+.59*k;
        const strands = u.steps*2;
        for (let j=0; j<=strands; j++) {
          ctx.beginPath();
          ctx.globalAlpha = u.strength * (j ? .23*(1-j/(strands+1)) : .67);
          ctx.lineWidth = j ? 1.2 : 2;
          for (let i=0; i<=80; i++) {
            const x=i/80, v=x*freq-1.7*k;
            const ph=v-(.29+.033*k)*t+.54*sin(v*1.6+.20*t+2.1*k);
            const turn=v*1.45+.23*t+3.4*k;
            const y=.41+.095*k+.21*sin(ph)+.072*cos(turn);
            const fold=.28*cos(turn*.72+.67*sin(ph))+.07*sin(2*ph-.12*t);
            ctx.lineTo(w*x,h*(y+fold*(j/strands)**2));
          }
          ctx.stroke();
        }
      }
    } else {
      const rising = kind === "embers";
      if (rising) light(w*.5,h*1.3,w*.65,inks[1],.36);
      for (let i=1; i<=count; i++) {
        const seed = fraction(i*.618034), depth = fraction(i*.31791);
        const phase = i*2.419;
        const ink = inks[i%3];
        if (kind === "flow") {
          const speed = .018 + .038*depth;
          const head = 1.3*fraction(seed+t*speed)-.05;
          const band = fraction(i*.7331)*1.58-.29;
          ctx.beginPath();
          for (let j=0; j<=8; j++) {
            const lag = (1-j/8)*(.58+1.9*fraction(i*.4557));
            const x = head - speed*lag;
            const y = band+.22*sin(7.8*x+3.5*band-.26*(t-lag))+.082*cos(13*x-.9*band+.19*(t-lag));
            ctx.lineTo(w*x,h*y);
          }
          ctx.lineWidth=.7+depth;
          ctx.globalAlpha=u.strength*(.14+.5*depth);
          ctx.strokeStyle=ink;
          ctx.stroke();
        } else {
          const age = fraction(fraction(i*.2117)+t*(.24+.76*depth)*.096);
          const x = rising ? seed+.024*sin(9*age+phase) : fraction(seed+.006*(depth+.25)*t);
          const y = rising ? 1.05-1.1*age : fraction(i*.2117)+.021*sin(phase+.21*t);
          ctx.globalAlpha = u.strength*(.6+.38*sin(phase+t*(.44+depth)))*(rising ? 1-age : 1);
          ctx.fillStyle = !rising && i%4 ? "#E3EFFF" : ink;
          ctx.beginPath();
          ctx.arc(x*w,y*h,.55+1.45*depth,0,2*PI);
          ctx.fill();
        }
      }
    }
    ctx.restore();
  }

  function backdrop(target, style, theme = {}, options = {}) {
    const look = theme || {};
    const kind = ["flow","stars","silk"].includes(style) ? style : look.id === "guildhall" ? "embers" : "drift";
    const zoom = Number(look.scale)>0 ? Number(look.scale) : 1;
    const supplied = target instanceof HTMLCanvasElement;
    const ground = options?.ground !== false;
    const stage = supplied ? null : document.createElement("div");
    if (stage) {
      stage.className = "wm-sky";
      stage.setAttribute("aria-hidden","true");
      stage.style.cssText = "position:absolute;inset:0;overflow:hidden;pointer-events:none;contain:strict";
      if (ground) stage.style.backgroundColor = "#000";
      target.prepend(stage);
    }
    let canvas = supplied ? target : null, gpu, ctx;
    let mode = look.backdropMode || "normal";
    let palette = look.backdropPalette || "Theme", still = false, ids = [], view = null;
    let inks, seeds, count, geometry, ready = false;
    let wanted = true, running = false, gone = false;
    let elapsed = 0, since = 0, nextFrame = 0, frame = 0, timer = 0;
    const u = { time:0, strength:1, lobes:new Float32Array(48) };

    function configure(change) {
      if (!change) return;
      if (typeof change.mode === "string") mode = change.mode;
      if (typeof change.palette === "string") palette = change.palette;
      if (typeof change.still === "boolean") still = change.still;
      if (Number.isFinite(change.intensity)) u.strength = Math.max(0,Math.min(1,change.intensity));
      if (change.flowWindow !== undefined) view = change.flowWindow;
      if (kind === "drift" && Array.isArray(change.sessions)) {
        ids = change.sessions.map(s => typeof s === "string" ? s : s?.id).filter(Boolean).slice(0,12);
      }
    }
    function mount(accelerate) {
      if (stage) {
        canvas = document.createElement("canvas");
        canvas.style.cssText = "position:absolute;inset:0;width:100%;height:100%";
        stage.replaceChildren(canvas);
      }
      if (accelerate && stage && window.wmMotion && window.wmTWGL) {
        const gl = canvas.getContext("webgl2", { antialias:false, depth:false, stencil:false, powerPreference:"low-power" });
        if (gl) {
          try {
            gpu = window.wmMotion(gl,kind);
            canvas.addEventListener("webglcontextlost", fallback, {once:true});
            return;
          } catch (error) {
            console.warn("Backdrop switched to vector rendering",error);
            // The context type of an existing canvas cannot change.
            mount(false);
            return;
          }
        }
      }
      ctx = canvas.getContext("2d");
    }
    function fallback() {
      if (gone) return;
      gpu = null;
      mount(false);
      geometry = null;
      resized();
    }
    function paint(ms) {
      u.time = ms/1000;
      if (kind === "drift") {
        for (let i=0; i<u.count; i++) {
          const s=seeds[i], t=u.time*(.11+.055*s), j=i*4;
          u.lobes[j]   = .5+.41*Math.sin(23*s+t);
          u.lobes[j+1] = .5+.39*Math.cos(47*s+t*1.28);
          u.lobes[j+2] = 9+5*Math.sin(35*s+.91*t);
          u.lobes[j+3] = .5+.45*Math.cos(17*s+.85*t);
        }
      }
      if (gpu) gpu.draw(u,count);
      else vectors(ctx,kind,u,inks,count,supplied && ground);
    }
    function clock() { return elapsed + (running ? performance.now()-since : 0); }
    function fit() {
      const w = Math.round((view?.width ?? target.clientWidth)*zoom);
      const h = Math.round((view?.height ?? target.clientHeight)*zoom);
      const width = Math.round((view?.w ?? target.clientWidth)*zoom);
      const height = Math.round((view?.h ?? target.clientHeight)*zoom);
      const x = Math.round((view?.x || 0)*zoom), y = Math.round((view?.y || 0)*zoom);
      const key = JSON.stringify([w,h,width,height,x,y,palette,u.strength,ids,mode,devicePixelRatio]);
      if (geometry === key) return;
      geometry = key;
      ready = w>0 && h>0 && width>0 && height>0;
      if (!ready) return;
      const low = mode === "low";
      const ratio = Math.min(devicePixelRatio || 1,Math.sqrt(1843200/(w*h))) * (low ? .65 : 1);
      const px = Math.max(1,Math.round(width*ratio)), py = Math.max(1,Math.round(height*ratio));
      if (canvas.width !== px) canvas.width = px;
      if (canvas.height !== py) canvas.height = py;
      inks = colours(palette,kind,look.accent);
      [u.a,u.b,u.c] = inks.map(rgb);
      u.crop = [x,y,width,height];
      u.size = [w,h];
      u.pixelScale = ratio;
      u.slices = low ? 104 : 224;
      u.steps = low ? 7 : 13;
      const area = w*h/1843200;
      count = Math.max(10,Math.round(area*(kind==="embers" ? 270 : kind==="stars" ? 640 : 790)*(low ? .58 : 1)));
      seeds = (ids.length ? ids : ["north","east","west","south","centre"]).map(hash);
      u.count = Math.min(seeds.length,Math.max(1,Math.round(seeds.length*area)));
      paint(clock());
    }
    function schedule() {
      timer = 0;
      if (running) frame = requestAnimationFrame(tick);
    }
    // The display supplies the animation time. A clock update can delay JS
    // within a refresh. Sampling performance.now() here would stretch that
    // step, then reject the next, on-time frame as early.
    let lastPulse = null, cadence = 1000/60;
    function tick(stamp) {
      frame = 0;
      if (!running) return;
      if (gpu && mode !== "low") {
        const step = 1000/60;
        if (lastPulse !== null) cadence += .2*(Math.min(stamp-lastPulse, 2*step)-cadence);
        lastPulse = stamp;
        // On the Edge use every refresh. Only pace faster displays, using
        // the recent refresh interval rather than one late callback.
        const fast = cadence < 13.5;
        if (!fast || stamp >= nextFrame-1) {
          paint(elapsed + Math.max(0,stamp-since));
          nextFrame = fast ? Math.max(nextFrame+step,stamp+step*.5) : stamp+step;
        }
        schedule();
        return;
      }
      const period = 1000/(mode === "low" ? 15 : 30);
      // Use one timebase for both scheduling and drawing. WebKit can
      // timestamp the display callback before the timer that requested it.
      const now = performance.now();
      if (now >= nextFrame - Math.min(7,period*.1)) {
        paint(clock());
        nextFrame = Math.max(nextFrame+period,now+period*.5);
      }
      // Sleep until shortly before the refresh we want in Low Power.
      const wait = nextFrame - performance.now() - (mode === "low" ? 10 : 16);
      if (wait>5) timer = setTimeout(schedule,wait);
      else schedule();
    }
    function sync() {
      const run = ready && !gone && wanted && !still && mode !== "off" && look.backdrops !== false &&
        !document.hidden && !calm.matches && u.strength > 0;
      if (running === run) return;
      elapsed = clock();
      since = performance.now();
      running = run;
      if (run) {
        lastPulse = null;
        cadence = 1000/60;
        nextFrame = since;
        schedule();
      } else {
        clearTimeout(timer);
        cancelAnimationFrame(frame);
        timer = frame = 0;
      }
    }
    function resized() { if (!gone) { fit(); sync(); } }
    function destroy() {
      if (gone) return;
      gone = true;
      sync();
      observer.disconnect();
      document.removeEventListener("visibilitychange",sync);
      calm.removeEventListener("change",sync);
      window.removeEventListener("pagehide",unload);
      canvas.removeEventListener("webglcontextlost",fallback);
      gpu?.destroy();
      if (stage) {
        canvas.width = canvas.height = 0;
        stage.remove();
      }
    }
    function unload(event) { if (!event.persisted) destroy(); }
    configure(options);
    mount(true);
    const observer = new ResizeObserver(resized);
    observer.observe(target);
    document.addEventListener("visibilitychange",sync);
    calm.addEventListener("change",sync);
    window.addEventListener("pagehide",unload);
    resized();
    return {
      start() { wanted = true; sync(); },
      stop() { wanted = false; sync(); },
      update(next) {
        if (gone) return;
        const previous = mode;
        configure(next);
        resized();
        if (running && mode !== previous) {
          clearTimeout(timer);
          cancelAnimationFrame(frame);
          lastPulse = null;
          cadence = 1000/60;
          nextFrame = performance.now();
          schedule();
        }
      },
      destroy,
    };
  }
  backdrop.palettes = palettes;
  return backdrop;
})();
