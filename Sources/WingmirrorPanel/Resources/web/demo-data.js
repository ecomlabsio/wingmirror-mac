// The demo has its own copy of the bus state. Only the host advances it, by asking for
// a snapshot or answering one of its requests. All times passed in are milliseconds.
(() => {
  "use strict";

  const iso = ms => new Date(ms).toISOString();
  const list = (n, make) => Array.from({ length: n }, (_, i) => make(i));
  const minute = 60000, day = 1440 * minute;

  function create({ now = Date.now(), random = Math.random } = {}) {
    const roll = n => Math.floor(random() * n);
    const pick = (...items) => items[roll(items.length)];
    const projects = [
      [pick("orders-api", "order-search", "order-history"), "claude", "Opus", "src/orders.ts", "npm test"],
      [pick("stock-sync", "inventory-feed", "stock-monitor"), "codex", "codex-1", "src/stock.py", "pytest -q"],
      [pick("mobile-app", "ios-shop", "pocket-store"), "claude", "Sonnet", "Views/Cart.swift", "swift test"],
      [pick("checkout-theme", "storefront", "theme-preview"), "cursor", null, "sections/cart.liquid", "shopify theme check"],
      [pick("gift-cards", "gift-balance", "gift-wallet"), "claude", "Opus", "src/balance.ts", "npm run lint"],
      [pick("invoice-flow", "billing-tools", "invoices"), "codex", "codex-1", "src/invoice.ts", "npm test"],
    ];
    const sessions = projects.map(([project, agent, model, file, command], i) => {
      const claude = agent === "claude", pct = 21 + roll(58);
      const start = now - (170 - i * 27 + roll(9)) * minute;
      const since = now - (2 + roll(7)) * minute;
      const tools = [["Read", "README.md"], ["Bash", "git status --short"], ["Read", file], ["Bash", command]];
      const recent = tools.map(([tool, summary], j) => ({ kind: "tool", tool, summary, at: iso(since - (4 - j) * 12000) }));
      return {
        id: "demo-" + project, project, agent, model, generic: agent === "codex", cwd: "/demo/" + project,
        state: i === 5 ? "idle" : "running", state_since: iso(since), last_active: i === 5 ? iso(since) : null,
        started_at: iso(start), updated_at: iso(since), stale: false, interrupted: false, terminal: null,
        pending_action: null, helpers: [], last_tool: { tool: "Bash", summary: command }, recent_tools: recent,
        current_tool: null, context_pct: claude ? pct : null,
        context_history: claude ? list(10, j => Math.round(pct * (j + 1) / 10)) : [],
        cost_usd: claude ? pct / 12 : null, lines_added: claude ? 24 + roll(190) : null,
        lines_removed: claude ? 6 + roll(58) : null,
      };
    });
    const activity = sessions.map(({ id, project, agent, state, started_at, state_since }) => {
      const pause = Date.parse(state_since) - (5 + roll(8)) * minute;
      return { id, project, agent, segments: [
        { state: "running", from: started_at, to: iso(pause) },
        { state: "idle", from: iso(pause), to: state_since },
        { state, from: state_since, to: null },
      ] };
    });
    const days = list(14, i => {
      const approved = 6 + roll(20), denied = roll(4), answered = 1 + roll(6), count = approved + denied + answered;
      const claude = 3 + roll(5), codex = 2 + roll(4);
      return { day: iso(now - (13 - i) * day).slice(0, 10), held: count + 2,
        outcomes: { approved, denied, answered, answered_elsewhere: 2, lapsed: 0 },
        panel: { count, total_seconds: count * 9, median_seconds: 5 + roll(4) },
        elsewhere: { count: 2, total_seconds: 55, median_seconds: 27.5 },
        sessions: { total: claude + codex + 1, by_agent: { claude, codex, cursor: 1 } } };
    });
    const today = days[days.length - 1];

    // Keep one permission and one question on independent schedules. Neither times out
    // while someone is reading, and an old button can never decide a later request.
    const [from, to] = pick([20, 50], [12, 24], [24, 48], [50, 100]);
    const prompts = [
      { i: 0, next: now - 37000, items: [
        ["Edit", "src/orders.ts", "src/orders.ts\n- const pageSize = " + from + ";\n+ const pageSize = " + to + ";"],
        ["Bash", "npm test -- orders", "# Check the order list pagination\nnpm test -- orders"],
      ] },
      { i: 1, next: now - 18000, items: [
        pick(["Question", "How often should we refresh stock?", null, ["Every 5 min", "Every 15 min", "Hourly"]],
          ["Question", "When should we flag low stock?", null, ["Below 5", "Below 10", "Below 20"]],
          ["Question", "How should we group the stock report?", null, ["By product", "By location", "By supplier"]]),
        ["Question", "Which items should appear in the report?", null, ["Low stock", "All items"]],
      ] },
    ];
    let serial = 0;
    function finishTool(s, at) {
      if (!s.current_tool) return;
      const { tool, summary } = s.current_tool;
      s.last_tool = { tool, summary };
      s.recent_tools = [...s.recent_tools.slice(-7), { kind: "tool", tool, summary, at: iso(at) }];
      s.current_tool = null;
    }
    function transition(i, state, at) {
      const s = sessions[i], segments = activity[i].segments;
      segments[segments.length - 1].to = iso(at);
      segments.push({ state, from: iso(at), to: null });
      if (segments.length > 64) segments.shift();
      s.state = state;
      s.state_since = s.updated_at = iso(at);
      finishTool(s, at);
    }
    function ask(p) {
      const [tool, summary, detail, choices = []] = p.items[0];
      const s = sessions[p.i];
      transition(p.i, choices.length ? "needs_input" : "waiting_permission", p.next);
      s.pending_action = { id: "act_demo" + ++serial, tool, summary, detail: detail || summary, choices,
        can_approve: !choices.length, truncated: false, advisory: false, created_at: s.state_since,
        expires_at: null, lapses_at: null };
      today.held++;
      p.next = Infinity;
    }
    function decide(id, isQuestion, value, at) {
      if (typeof id !== "string") return false;
      const p = prompts.find(p => sessions[p.i].pending_action?.id === id);
      if (!p) return false;
      const s = sessions[p.i], action = s.pending_action;
      if (isQuestion !== !!action.choices.length) return false;
      if (isQuestion && (!Number.isInteger(value) || value < 0 || value >= action.choices.length)) return false;
      if (!isQuestion && value !== "allow" && value !== "deny") return false;
      const outcome = isQuestion ? "answered" : value === "allow" ? "approved" : "denied";
      s.recent_tools.push({ kind: "decision", outcome, tool: action.tool, summary: action.summary,
        answer: isQuestion ? action.choices[value] : null, at: iso(at) });
      s.recent_tools = s.recent_tools.slice(-8);
      s.pending_action = null;
      transition(p.i, "running", at);
      today.outcomes[outcome]++;
      today.panel.count++;
      today.panel.total_seconds += Math.max(0, at - Date.parse(action.created_at)) / 1000;
      p.next = at + 10000 + roll(9000);
      p.items.push(p.items.shift());
      return true;
    }

    const shop = makeShop(now, roll, pick("Demo Outfitters", "Demo Trail Co.", "Demo Alpine Supply"));
    const phase = roll(100);
    const repos = ["fix/pagination", "feature/cart", "fix/balance"].map((branch, j) => {
      const s = sessions[j * 2], title = ["Paginate the order list", "Show delivery dates", "Show gift card balances"][j];
      return { folder: s.cwd, name: s.project, branch, ahead: roll(5), behind: 0, staged: roll(4),
        unstaged: 1 + roll(5), untracked: roll(3), last: { subject: title, at: iso(now - (12 + j * 27) * minute) },
        pr: j === 2 ? null : { number: 214 - j * 76, title, state: "open", draft: !!j,
          checks: { passing: 12 - j, pending: j, failing: 0 } } };
    });
    const actions = [["Tests", "check"], ["Build", "hammer"], ["Preview", "globe"], ["Project", "folder"]]
      .map(([label, icon], i) => ({ id: "demo-" + icon, label, icon, colour: i ? "plain" : "accent", confirm: false, kind: i < 2 ? "shell" : "open" }));

    function snapshot(at = Date.now()) {
      const seconds = Math.max(0, Math.floor((at - now) / 1000)), step = Math.floor(seconds / 3);
      for (const p of prompts) if (at >= p.next) ask(p);
      const pending = [];
      sessions.forEach((s, i) => {
        if (s.pending_action) pending.push({ ...s.pending_action, session_id: s.id, agent_id: null });
        if (s.state !== "running") return;
        const [, , , file, command] = projects[i];
        const turn = Math.floor((seconds + i * 3) / 11) % 4;
        const [tool, summary] = [["Read", file], ["Bash", command], [], ["Grep", file.split("/").pop()]][turn];
        if (tool !== s.current_tool?.tool) {
          finishTool(s, at);
          s.updated_at = iso(at);
          s.current_tool = tool ? { tool, summary, since: iso(at) } : null;
          if (s.agent === "claude") {
            s.cost_usd += 0.03;
            if (s.context_pct < 96) s.context_history = [...s.context_history.slice(-59), ++s.context_pct];
          }
        }
      });
      const usage = { raw: { rate_limits: {
        five_hour: { used_percentage: 62, resets_at: Math.floor(now / 1000) + 5280 },
        seven_day: { used_percentage: 41, resets_at: Math.floor(now / 1000) + 151200 },
      } }, tokens: { day: today.day, estimate: true, agents: { claude: {
        input: 24180 + step * 25, output: 18410 + step * 19, cache_read: 412500 + step * 914,
        cache_creation: 38710, messages: 148 + Math.floor(step / 4),
      } } } };
      const cards = [{ id: "demo-tests", session_id: sessions[1].id, agent: "codex", title: "Stock sync",
        text: "48 tests passed. Two new cases cover backorders.", progress: 100, created_at: iso(now - minute),
        updated_at: iso(now - minute), expires_at: iso(now + day) }];
      const connections = {};
      for (const agent of ["claude", "codex", "cursor", "copilot", "other"]) {
        const seen = sessions.some(s => s.agent === agent);
        connections[agent] = { seen, installed: agent === "other" ? null : seen };
      }
      const display = { brightness: 76, contrast: 50, sharpness: 50, power: "on", preset: 0, presets: [],
        max: { brightness: 100, contrast: 100, sharpness: 100 } };
      const extras = { system: system(step + phase, seconds), git: { repos }, shopify: shop(seconds),
        grid: { actions, running: [], last: null, problem: null } };
      // As with a decoded bus frame, the host owns its copy, including any hidden cards.
      return JSON.parse(JSON.stringify({ sessions, pending, activity, tally: { days }, usage, cards,
        display, extras, connections, hidden: [] }));
    }
    return { snapshot, resolve: (id, decision, at = Date.now()) => decide(id, false, decision, at),
      answer: (id, choice, at = Date.now()) => decide(id, true, choice, at) };
  }

  function system(step, seconds) {
    const history = {
      cpu: list(60, i => Math.round(32 + Math.sin((step + i) * 0.32) * 15 + Math.sin((step + i) * 1.9) * 9)),
      memory: list(60, i => Math.round(59 + Math.sin((step + i) * 0.13) * 3)),
    };
    return { cpu: history.cpu[59], cores: 10, load: [3.42, 2.87, 2.51], history,
      memory: { used_gb: history.memory[59] * 0.36, total_gb: 36, pressure: 38, level: "normal" },
      disk: { free_gb: 412.6, total_gb: 994.7 }, battery: { percent: 78, charging: false, on_battery: true },
      thermal: "nominal", uptime_s: 274320 + seconds };
  }

  // Use the same orders for the charts and totals across all three periods. Show an
  // afternoon at the sample shop, so even a midnight preview has a day's trading to see.
  function makeShop(now, roll, name) {
    const metrics = (sales, orders, sessions) => ({ sales, orders, sessions, average_order: sales / orders, conversion: orders / sessions });
    const sum = rows => metrics(...["sales", "orders", "sessions"].map(key => rows.reduce((n, row) => n + row[key], 0)));
    const hour = i => {
      const orders = 1 + roll(i < 7 ? 2 : 7);
      return metrics(orders * (74 + roll(55)), orders, 60 + roll(110) + orders * 26);
    };
    const hours = list(16, hour), previous = list(24, hour);
    const past = list(58, () => {
      const orders = 45 + roll(34);
      return metrics(orders * (82 + roll(40)), orders, 2800 + roll(1900));
    }).concat(sum(previous));
    function running(rows) {
      let total = 0;
      return [0, ...rows.map(row => total += row.sales), ...Array(24 - rows.length).fill(null)];
    }
    const values = running(hours), before = running(previous);
    function period(rows, comparison, series) {
      const current = sum(rows), before = sum(comparison), sparks = {};
      const products = ["Canvas daypack", "Trail jacket", "Merino socks"].map((title, i) =>
        ({ title, sales: Math.round(current.sales * [0.31, 0.23, 0.14][i]) }));
      const result = { series, sparks, products };
      for (const key of Object.keys(current)) {
        result[key] = { value: current[key], before: before[key] };
        if (key !== "sales") sparks[key] = rows.map(r => r[key]);
      }
      return result;
    }
    const labels = n => (n === 7 ? list(7, i => i) : [0, 7, 14, 21, 29]).map(at => ({ at,
      label: new Date(now - (n - 1 - at) * day).toLocaleDateString("en-GB",
        n === 7 ? { weekday: "short", timeZone: "UTC" } : { day: "numeric", month: "short", timeZone: "UTC" }) }));
    const week = labels(7), month = labels(30);
    const sales = [192];
    for (let i = 0; i < 18; i++) sales.push(sales[i] + 36 + roll(115));
    return seconds => {
      const added = Math.min(sales.length - 1, Math.floor((seconds + 5) / 10));
      const current = hours.concat(metrics(sales[added], 2 + added, 140 + 4 * Math.min(180, seconds)));
      const fraction = 0.5 + added / 40, last = previous[16];
      const comparison = previous.slice(0, 16).concat(metrics(last.sales * fraction, last.orders * fraction, last.sessions * fraction));
      const today = period(current, comparison, { kind: "running", values, before,
        now: { at: 16 + fraction, value: sum(current).sales },
        ticks: list(5, i => ({ at: 6 * i, label: String(6 * i).padStart(2, "0") + ":00" })) });
      const days = [...past, sum(current)];
      function daily(n, ticks) {
        const rows = days.slice(-n), comparison = days.slice(-2 * n, -n);
        return period(rows, comparison, { kind: "each", values: rows.map(r => r.sales),
          before: comparison.map(r => r.sales), now: null, ticks });
      }
      return { stores: [{ name, domain: "outfitters.example", currency: "GBP", timezone: "UTC",
        fetched_at: iso(now + seconds * 1000), problem: null,
        periods: { today, week: daily(7, week), month: daily(30, month) } }] };
    };
  }

  window.WingmirrorDemo = { create };
})();
