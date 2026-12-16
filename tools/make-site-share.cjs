// Optional artwork refresh, separate from the Python build. Run with Playwright
// and its Chromium installed. The card reuses the real wordmark, example and fonts.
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
    await page.addStyleTag({content: `
      header.top, main > :not(#top), footer, .intro > :is(.lede, .cta, .release), .example-running,
      .statusbar, .example figcaption, .skip { display: none; }
      body { background-size: 26px 26px; }
      .hero { width: 100%; padding: 0 72px; height: 630px; gap: 54px; grid-template-columns: 1fr 370px; }
      .intro { gap: 40px; }
      .intro img { width: 270px; height: auto; }
      .intro h1 { font-size: 70px; }
      .intro .tag { display: block; font-size: 19px; color: var(--soft); }
      .example { --u: 18px; }
      .example .glass { grid-template-columns: 1fr; padding: 16px; }
      .example .session { padding: 22px; gap: 26px; }
      .example .s-what, .example .wording, .choices button { font-size: 20px; }
      .choices button { min-height: 54px; }
    `});
    await page.evaluate(async () => {
      document.querySelector('.edge-photo').replaceWith(document.querySelector('.example'));
      const intro = document.querySelector('.intro');
      intro.prepend(document.querySelector('.brand img'));
      intro.append(intro.querySelector('.tag'));
      intro.querySelector('.tag').textContent = 'Free Mac app for Claude Code and Codex';
      await document.fonts.ready;
      const title = intro.querySelector("h1");
      if (title.offsetHeight > 145 || title.scrollWidth > title.clientWidth) throw Error("Share title does not fit");
    });
    await page.screenshot({path: path.join(root, 'images/share.png')});
  } finally {
    await browser.close();
  }
}

render().catch(error => { console.error(error); process.exitCode = 1; });
