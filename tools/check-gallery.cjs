// Optional local browser checks. Run with node tools/check-gallery.cjs and
// Playwright's Chromium installed. Set WEBKIT_PATH to check WebKit as well.
const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium, webkit } = require('playwright');
const root = path.resolve(__dirname, '../site');
const origin = 'https://preview.invalid';
const url = origin + '/index.html#panel';

async function check(browser, width, javaScriptEnabled) {
  const touch = width < 768;
  const page = await browser.newPage({
    viewport: {width, height: 820}, hasTouch: touch, javaScriptEnabled, reducedMotion: 'reduce'
  });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('popup', () => errors.push('Opened an extra tab'));
  await page.route('**/*', route => {
    const request = new URL(route.request().url());
    // WebKit can issue a blob request for the local media element.
    if (request.protocol === 'blob:') return route.continue();
    const file = path.resolve(root, '.' + request.pathname);
    if (request.origin !== origin || !file.startsWith(root + path.sep)) return route.abort();
    return route.fulfill({path: file});
  });
  await page.goto(url);
  const video = page.locator('#tour-video[controls]');
  const tabs = page.locator('.tour-views a[href$=".png"]');
  assert.equal(await tabs.count(), 5);
  assert(await video.isVisible());
  if (javaScriptEnabled) {
    const dialog = page.locator('#tour-viewer');
    const image = page.locator('#viewer-image');
    const still = page.locator('#tour-still');
    const activate = link => touch ? link.tap() : link.click();
    const closed = () => dialog.waitFor({state: 'hidden'});
    async function showing(index) {
      await dialog.waitFor();
      assert(await dialog.evaluate(el => el.matches(':modal')));
      const src = await tabs.nth(index).evaluate(a => a.href);
      await page.waitForFunction(src => {
        const img = document.querySelector('#viewer-image');
        return img.currentSrc === src && img.complete && img.naturalWidth === 2560;
      }, src);
      assert(await image.isVisible());
      assert.equal(page.url(), url);
    }

    await activate(tabs.first());
    await activate(still);
    await showing(0);
    await page.keyboard.press('ArrowLeft');
    await showing(4);
    await page.keyboard.press('ArrowRight');
    await showing(0);
    await activate(page.locator('#viewer-next'));
    await showing(1);
    await activate(page.locator('#viewer-previous'));
    await showing(0);
    await page.keyboard.press('ArrowRight');
    await showing(1);
    const fit = (await image.boundingBox()).width;
    await activate(page.locator('#viewer-zoom'));
    await page.waitForFunction(fit => document.querySelector('#viewer-image').getBoundingClientRect().width > fit + 1, fit);
    await activate(page.locator('#viewer-close'));
    await closed();
    assert.equal(await tabs.nth(1).getAttribute('aria-current'), 'true');
    assert.equal(await still.evaluate(a => a.href), await tabs.nth(1).evaluate(a => a.href));

    // Reopening the selected tab with a keyboard must keep focus in the gallery.
    await tabs.nth(1).press('Enter');
    await showing(1);
    await page.keyboard.press('Escape');
    await closed();
    await page.locator('.tour-views a:focus').waitFor();
    await activate(page.locator('.tour-caption a'));
    await showing(1);
    const box = await dialog.boundingBox();
    if (box.x > 2 || box.y > 2) {
      if (touch) await page.touchscreen.tap(1, 1);
      else await page.mouse.click(1, 1);
    } else {
      await page.keyboard.press('Escape');
    }
    await closed();
    await activate(page.locator('.tour-views a').first());
    assert(await video.isVisible());
    assert.equal(page.url(), url);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  } else {
    const src = await tabs.first().getAttribute('href');
    await tabs.first().click();
    assert.equal(page.url(), new URL(src, url).href);
  }
  assert.deepEqual(errors, []);
  await page.close();
}

async function run(engine, executablePath) {
  const browser = await engine.launch({executablePath});
  try {
    for (const width of [1280, 390, 320]) {
      for (const enabled of [true, false]) {
        console.log(engine.name(), width, enabled ? 'interactive' : 'without scripts');
        await check(browser, width, enabled);
      }
    }
  } finally {
    await browser.close();
  }
}

(async () => {
  await run(chromium, process.env.CHROMIUM_PATH);
  if (process.env.WEBKIT_PATH) await run(webkit, process.env.WEBKIT_PATH);
})().catch(error => { console.error(error); process.exitCode = 1; });
