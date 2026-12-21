// Run with node scripts/verify-guest-upgrade.mjs. Only local source modules
// are served to disposable browser profiles. No app credentials are loaded.
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { chromium, webkit } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const engine = process.env.TRIPPLOT_TEST_BROWSER || 'chromium';
assert.ok(['chromium', 'webkit'].includes(engine));
const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const browser = engine === 'webkit' ? await webkit.launch() : await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH || (existsSync(chrome) ? chrome : undefined)
});

const origin = 'https://guest-upgrade.test';
async function run(scenario) {
  const page = await browser.newPage();
  try {
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      if (url.origin !== origin) return route.abort();
      if (url.pathname === '/') return route.fulfill({ contentType: 'text/html', body: '<!doctype html>' });
      if (!/^\/src\/(sync\/)?[a-zA-Z0-9]+\.js$/.test(url.pathname)) return route.abort();
      return route.fulfill({ path: fileURLToPath(new URL('..' + url.pathname, import.meta.url)) });
    });
    await page.goto(origin);
    const result = await page.evaluate(async scenario => {
      const { upgradeGuestStorage } = await import('/src/sync/guestUpgrade.js');
      const { storageKeys } = await import('/src/sync/accountStorage.js');
      const target = storageKeys(null);
      const source = 'travelplaner_sync_v2_local_trips';
      const bytes = JSON.stringify([{ id: 'first-trip', journalEntries: [
        { id: 'photo', imageDataUrl: 'data:image/png;base64,' + 'A'.repeat(3 * 1024 * 1024) }
      ] }]);
      localStorage.setItem(source, bytes);
      localStorage.setItem('travelplaner_sync_v2_local_saved_places', '[{"id":1}]');
      if (scenario === 'account') localStorage.setItem('travelplaner_sync_checkpoint_A', '{}');
      let staged = false;
      const put = IDBObjectStore.prototype.put;
      IDBObjectStore.prototype.put = function (...args) {
        staged = true;
        const request = put.apply(this, args);
        if (scenario === 'abort') this.transaction.abort();
        return request;
      };
      const write = Storage.prototype.setItem;
      Storage.prototype.setItem = function (key, value) {
        if (key === target.trips && scenario === 'interrupt' && staged) throw new Error('Interrupted');
        return write.call(this, key, value);
      };
      let failed = false;
      try { await upgradeGuestStorage(localStorage); } catch { failed = true; }
      return {
        staged, failed, retained: localStorage.getItem(source) === bytes,
        hidden: localStorage.getItem(target.trips) === null
      };
    }, scenario);
    if (scenario === 'account' || scenario === 'abort') {
      assert.deepEqual(result, { staged: scenario === 'abort', failed: scenario === 'abort', retained: true, hidden: true });
    } else {
      assert.equal(result.staged, true, 'large snapshot should exceed quota when duplicated');
      assert.equal(result.failed, scenario === 'interrupt');
      await page.reload();
      const verified = await page.evaluate(async () => {
        const { upgradeGuestStorage } = await import('/src/sync/guestUpgrade.js');
        const { storageKeys, allowLegacyGuestStorage } = await import('/src/sync/accountStorage.js');
        await upgradeGuestStorage(localStorage);
        const key = storageKeys(null);
        const photo = JSON.parse(localStorage.getItem(key.trips))[0].journalEntries[0].imageDataUrl;
        return allowLegacyGuestStorage(localStorage) &&
          photo === 'data:image/png;base64,' + 'A'.repeat(3 * 1024 * 1024) &&
          localStorage.getItem(key.places) === '[{"id":1}]' &&
          localStorage.getItem('travelplaner_sync_v2_local_trips') === null;
      });
      assert.equal(verified, true);
    }
    console.log('PASS', engine, 'guest upgrade', scenario);
  } finally {
    await page.context().close();
  }
}

try {
  for (const scenario of ['large', 'interrupt', 'abort', 'account']) await run(scenario);
} finally {
  await browser.close();
}
