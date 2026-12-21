// No live inbox, profile, or system clipboard. Serve the real support assets
// and an in-memory API under the same synthetic HTTPS origin.
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { chromium, webkit } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const assets = resolve(process.env.TRIPPLOT_TEST_DIST || fileURLToPath(new URL('../public/', import.meta.url)));
const engine = process.env.TRIPPLOT_TEST_BROWSER || 'chromium';
assert.ok(['chromium', 'webkit'].includes(engine));
for (const file of ['support.html', 'support.css', 'support.js']) assert.ok(existsSync(resolve(assets, file)), file);

const origin = 'https://tripplot.test';
const code = 'Ynz09_TVj7B-a2Cd631pQj8X';
const category = 'sync';
const message = '저장 확인 <b>문의 원문</b> & ' + 'abc123'.repeat(50);
const reply = '답변 <strong>그대로 표시</strong> & ' + 'ABCD789'.repeat(50);
const missing = '확인 코드가 다르거나 보관 기간이 지난 문의입니다.';
const createdAt = new Date().toISOString();
const expiresAt = new Date(Date.now() + 30 * 86400000).toISOString();
const requests = [];
const urls = [];
const errors = [];
let answered = false;
let deleted = false;

async function serve(route) {
  const request = route.request();
  const url = new URL(request.url());
  urls.push(url.href);
  assert.equal(url.origin, origin);
  if (url.pathname !== '/api/support') {
    assert.equal(request.method(), 'GET');
    const file = url.pathname.slice(1);
    if (file === 'favicon.ico') return route.fulfill({ status: 204 });
    assert.ok(['support.html', 'support.css', 'support.js', 'favicon.svg'].includes(file), file);
    return route.fulfill({ path: resolve(assets, file) });
  }
  assert.equal(url.search, '');
  assert.equal(request.method(), 'POST');
  assert.equal(await request.headerValue('origin'), origin, 'The support API requires a same-origin request');
  assert.match(request.headers()['content-type'], /^application\/json\b/);
  const input = request.postDataJSON();
  requests.push(input.action);
  if (input.action === 'create') {
    assert.deepEqual(input, { action: 'create', category, message, consent: true });
    return route.fulfill({ status: 201, json: { code, expiresAt } });
  }
  assert.ok(['read', 'delete'].includes(input.action));
  assert.deepEqual(input, { action: input.action, code });
  if (deleted) return route.fulfill({ status: 404, json: { error: { message: missing } } });
  if (input.action === 'delete') {
    deleted = true;
    return route.fulfill({ json: { deleted: true } });
  }
  return route.fulfill({ json: { category, message, reply: answered ? reply : null, createdAt, expiresAt } });
}

async function checkPrivacy(page) {
  assert.deepEqual(errors, []);
  const saved = await page.evaluate(async () => ({
    state: history.state, name: window.name, cookie: document.cookie,
    local: Object.entries(localStorage), session: Object.entries(sessionStorage),
    links: [...document.links].map(link => link.href),
    databases: await indexedDB.databases?.(), caches: await caches.keys()
  }));
  assert.ok(!JSON.stringify([saved, urls, page.url()]).includes(code), 'Code appeared in storage, navigation or a URL');
  assert.equal(saved.databases?.length || 0, 0);
  assert.deepEqual(saved.caches, []);
}

async function checkWidth(page) {
  const overflow = await page.evaluate(() => {
    const width = document.documentElement.clientWidth;
    const elements = document.querySelectorAll('button, input, select, textarea, #receipt-code, #result-message, #result-reply');
    const problems = document.documentElement.scrollWidth > width + 1 ? ['page'] : [];
    for (const el of elements) {
      const { left, right, height } = el.getBoundingClientRect();
      if (height && (left < -1 || right > width + 1 || el.scrollWidth > el.clientWidth + 1)) problems.push(el.id);
    }
    return problems;
  });
  assert.deepEqual(overflow, [], 'Horizontal overflow at ' + page.viewportSize().width + 'px');
}

const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const browser = engine === 'webkit' ? await webkit.launch() : await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH || (existsSync(chrome) ? chrome : undefined)
});
try {
  const context = await browser.newContext({
    locale: 'ko-KR', viewport: { width: 320, height: 720 }, isMobile: true, hasTouch: true, serviceWorkers: 'block'
  });
  context.setDefaultTimeout(6000);
  await context.addInitScript(() => {
    Object.defineProperty(navigator, 'clipboard', { value: {
      writeText: async value => { window.testClipboard = value; }
    } });
  });
  await context.route('**/*', route => serve(route).catch(error => {
    errors.push(error.message);
    return route.abort();
  }));
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  page.on('framenavigated', frame => urls.push(frame.url()));
  const field = id => page.locator('#' + id);
  const tap = name => page.getByRole('button', { name, exact: true }).tap();
  const visible = name => page.getByText(name, { exact: true }).waitFor();
  const lookup = async () => {
    await field('code').fill(code);
    await tap('답변 조회');
  };
  const cleared = async () => {
    assert.equal(await field('code').inputValue(), '');
    assert.equal(await field('result-message').textContent(), '');
    assert.equal(await field('result-reply').textContent(), '');
  };

  await page.goto(origin + '/support.html');
  await checkWidth(page);
  await field('category').selectOption(category);
  await field('message').fill(message);
  assert.equal(await field('consent').isChecked(), false);
  if (await field('send').isEnabled()) await tap('문의 보내기');
  assert.deepEqual(requests, []);
  await field('consent').check();
  await tap('문의 보내기');
  await field('receipt-code').waitFor();
  assert.equal(await field('receipt-code').textContent(), code);
  await tap('코드 복사');
  assert.equal(await page.evaluate(() => window.testClipboard), code);
  await checkWidth(page);
  await checkPrivacy(page);
  await tap('확인 코드 지우기');
  assert.equal(await field('receipt-code').textContent(), '');
  await page.reload();
  assert.ok(!(await page.locator('body').innerText()).includes(code));
  console.log('PASS', engine, 'consent, submission, receipt copy and clear');

  await field('tab-reply').tap();
  await cleared();
  await field('code').fill('잘못된 코드');
  if (await field('lookup').isEnabled()) await tap('답변 조회');
  assert.deepEqual(requests, ['create']);
  await lookup();
  await visible('운영자가 답변을 작성하면 여기에 표시됩니다.');
  assert.equal(await field('result-message').textContent(), message);
  await checkPrivacy(page);
  await tap('조회 내용 닫기');
  await cleared();
  answered = true;
  await lookup();
  await visible(reply);
  assert.equal(await field('result-reply').textContent(), reply);
  assert.equal(await page.locator('#result-message b, #result-reply strong').count(), 0);
  for (const width of [320, 390, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await checkWidth(page);
  }
  await page.setViewportSize({ width: 320, height: 720 });
  await checkPrivacy(page);
  console.log('PASS', engine, 'pending and answered lookup, literal text and long strings at three widths');

  await tap('문의 삭제');
  await tap('취소');
  assert.deepEqual(requests, ['create', 'read', 'read']);
  await tap('문의 삭제');
  await tap('영구 삭제');
  await visible('문의를 삭제했어요.');
  await cleared();
  await lookup();
  await visible(missing);
  assert.ok(!await field('result-message').isVisible());
  assert.deepEqual(requests, ['create', 'read', 'read', 'delete', 'read']);
  await checkPrivacy(page);
  console.log('PASS', engine, 'cancel, delete, not found, no stored or URL code');
} finally {
  await browser.close();
}
