// Optional artwork refresh, separate from the Python build. Run with Playwright
// and its Chromium installed. The card reuses the real wordmark, desk mockup and fonts.
const { chromium } = require('playwright');
const path = require('node:path');
const root = path.resolve(__dirname, '../site');

async function render() {
  const browser = await chromium.launch({executablePath: process.env.CHROMIUM_PATH});
  try {
    const page = await browser.newPage({viewport: {width: 1200, height: 630}});
    // Render only local assets. The synthetic origin keeps root-relative URLs intact.
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      const file = path.resolve(root, '.' + url.pathname);
      if (url.origin !== 'https://preview.invalid' || !file.startsWith(root + path.sep)) {
        return route.abort();
      }
      return route.fulfill({path: file});
    });
    await page.goto('https://preview.invalid/index.html');
    // Keep the same two layers as the homepage, including the real demo screen.
    await page.evaluate(() => {
      const logo = document.querySelector('.brand img');
      const photo = document.querySelector('.edge-photo');
      photo.querySelector('figcaption').textContent = 'Mockup · Optional Corsair Xeneon Edge';
      document.body.replaceChildren(logo, photo);
      const title = document.createElement('h1');
      title.className = 'doto';
      title.innerHTML = 'See the change.<br><span class="c-agents">Tap to approve.</span>';
      const sub = document.createElement('p');
      sub.textContent = 'Review Claude Code and Codex requests without switching windows on your Mac.';
      document.body.append(title, sub);
    });
    await page.addStyleTag({content: `
      body { padding: 48px; height: 630px; display: grid; gap: 0 32px;
        grid-template-columns: 450px 1fr; grid-template-rows: 104px auto 124px;
        align-items: center; background-size: 26px 26px; }
      body > img { width: 248px; height: auto; }
      body > h1 { font-size: 48px; line-height: 1.1; }
      body > p { color: var(--soft); font: 400 25px/1.42 var(--text); max-width: 395px; }
      .edge-photo { grid-column: 2; grid-row: 1 / -1; }
      .edge-photo figcaption { font-size: 19px; margin-top: 16px; }
    `});
    await page.evaluate(async () => {
      await Promise.all(Array.from(document.images, image => image.decode()));
      await document.fonts.ready;
      const title = document.querySelector('h1');
      if (title.offsetHeight > 110 || title.scrollWidth > title.clientWidth ||
          document.body.scrollHeight > 630) throw Error('Share card does not fit');
    });
    await page.screenshot({path: path.join(root, 'images/share.png')});
    // An optional square version for a post with its own image attachment.
    if (process.argv[2]) {
      await page.setViewportSize({width: 1440, height: 1440});
      await page.evaluate(() => {
        document.querySelector('p').textContent = 'Claude Code + Codex on Mac';
        const caption = document.querySelector('figcaption');
        caption.innerHTML = 'Desk mockup · Optional Corsair Xeneon Edge <span>wingmirror.app</span>';
      });
      await page.addStyleTag({content: `
        body { height: 1440px; padding: 48px 60px; grid-template-columns: 660px 628px;
          grid-template-rows: 86px 296px auto; background-size: 32px 32px; }
        body > img { width: 358px; }
        body > p { grid-area: 1 / 2; justify-self: end; white-space: nowrap; max-width: none; font: 400 33px/1 var(--mono); }
        body > h1 { grid-area: 2 / 1 / 3 / -1; font-size: 105px; line-height: 1; }
        .edge-photo { grid-area: 3 / 1 / 4 / -1; width: 1320px; }
        .edge-photo figcaption { font-size: 34px; line-height: 1.3; margin-top: 34px; }
      `});
      await page.evaluate(async () => {
        await document.fonts.ready;
        if (document.querySelector('p').offsetHeight > 34 ||
            document.querySelector('p').getBoundingClientRect().right > 1381 ||
            document.querySelector('h1').offsetHeight > 215 ||
            document.querySelector('figcaption').offsetHeight > 48 ||
            document.body.scrollHeight > 1440) throw Error('Square card does not fit');
      });
      await page.screenshot({path: process.argv[2]});
    }
  } finally {
    await browser.close();
  }
}

render().catch(error => { console.error(error); process.exitCode = 1; });
