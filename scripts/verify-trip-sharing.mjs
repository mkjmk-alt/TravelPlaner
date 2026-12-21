// Run after npm run build. Playwright reads only dist/ and a local test API.
// The browser never reaches a live project, a real profile, or paid APIs.
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { preview } from 'vite';
import { publicSchedule } from '../src/sharedSchedule.js';
import { storageKeys } from '../src/sync/accountStorage.js';
import { LOCAL_SYNC_TRIPS_KEY as key } from '../src/sync/localSyncStorage.js';

const require = createRequire(import.meta.url);
const { chromium, webkit } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const dist = fileURLToPath(new URL('../dist/', import.meta.url));
assert.ok(existsSync(dist + 'index.html'), 'Run npm run build first');
const engine = process.env.TRIPPLOT_TEST_BROWSER || 'chromium';
assert.ok(['chromium', 'webkit'].includes(engine), 'Choose chromium or webkit');
const browser = engine === 'webkit' ? await webkit.launch({ headless: true }) : await chromium.launch({
  headless: true, executablePath: process.env.CHROMIUM_PATH || (existsSync(chrome) ? chrome : undefined)
});
const site = 'https://tripplot.test';
const id = '18bc713e-d193-43d9-bf9c-31a9d51b5435';
const sample = {
  id: 'island', name: '제주도 여행', createdAt: 1700000000000, updatedAt: 1700000000000,
  itinerary: [{ day: 1, items: [{ id: 'place', name: '한라산', memo: '비공개 메모', time: '08:00' }] }],
  reserveItems: [], budgetSettings: { limitKRW: 100000, travelCurrency: 'KRW' },
  travelDetails: { flightNumber: '비공개 항공편', stayAddress: '비공개 주소' },
  journalEntries: [{ id: 'journal', body: '비공개 일기' }],
  expenses: [{ id: 'food', name: '점심', currency: 'KRW', amount: 1500, memo: '비공개 지출' }]
};
const link = { ...sample, sharedId: id, sharedManagementToken: 'local-only' };
const button = (page, name) => page.getByRole('button', { name, exact: true });
const rows = (page, tripsKey = key) => page.evaluate(k => JSON.parse(localStorage.getItem(k)), tripsKey);
const errors = [];

function sharedResponse(state, method, url, body) {
  const reply = (status, json) => ({ status, json });
  const version = () => new Date(1700000000000 + state.version).toISOString();
  if (method === 'DELETE') {
    if (state.fault === 503) return reply(503, { error: { message: '잠시 후 다시 시도해 주세요.' } });
    state.revoked = url.searchParams.get('id');
    return reply(200, { deleted: true, id: state.revoked });
  }
  if (method === 'PATCH' || method === 'POST') {
    state.writes.push(body);
    if (state.fault === 503) return reply(503, { error: { message: '잠시 후 다시 시도해 주세요.' } });
    if (state.fault === 409) {
      state.fault = null;
      state.version++;
      state.trip.name = '먼저 저장한 일정';
    }
    if (method === 'PATCH' && body.expected_updated_at !== version()) {
      return reply(409, { error: { message: '충돌' } });
    }
    state.trip = body.trip_data;
    state.version++;
  }
  return reply(method === 'POST' ? 201 : 200, {
    trip: { id, trip_data: state.trip, updated_at: version() },
    ...(method === 'POST' && { management_token: 'local-only' })
  });
}

// WebKit can send requests from a service-worker-controlled page directly to
// the HTTP server, bypassing Playwright's route interceptors. Serve the same
// fixture over loopback so a reload exercises the real offline shell.
function serveFixture(getState) {
  return {
    name: 'tripplot-test-api',
    configurePreviewServer(server) {
      server.middlewares.use(async (request, response, next) => {
        const url = new URL(request.url, 'http://127.0.0.1');
        if (!url.pathname.startsWith('/api/')) return next();
        let body = '';
        for await (const chunk of request) body += chunk;
        const { status, json } = url.pathname === '/api/shared-trips'
          ? sharedResponse(getState(), request.method, url, body && JSON.parse(body))
          : { status: url.pathname === '/api/config' ? 200 : 404, json: {} };
        response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
        response.end(JSON.stringify(json));
      });
    }
  };
}

async function setup(initial, timezoneId = 'Asia/Seoul', width = 390, origin = site) {
  const context = await browser.newContext({
    locale: 'ko-KR', viewport: { width, height: 844 }, timezoneId, serviceWorkers: origin === site ? 'block' : 'allow'
  });
  context.setDefaultTimeout(16000);
  const state = { trip: publicSchedule(sample), version: 1, writes: [], fault: null };
  await context.addInitScript(([k, initial, origin]) => {
    if (location.origin !== origin) return;
    if (localStorage.getItem(k) === null) localStorage.setItem(k, JSON.stringify(initial));
    localStorage.setItem('travelplaner_onboarding_seen_v1', 'true');
  }, [key, initial, origin]);
  context.on('page', page => page.on('pageerror', e => errors.push(e.message)));
  await context.route('**/*', async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin !== origin) return route.abort();
    if (origin !== site) return route.continue();
    if (url.pathname === '/api/config') return route.fulfill({ json: {} });
    if (url.pathname === '/api/shared-trips') {
      return route.fulfill(sharedResponse(state, request.method(), url, request.postDataJSON()));
    }
    const path = dist + (url.pathname === '/' ? 'index.html' : url.pathname.slice(1));
    if (url.pathname.includes('..') || !existsSync(path)) return route.abort();
    return route.fulfill({ path });
  });
  const open = async (suffix = '') => {
    const page = await context.newPage();
    await page.goto(origin + '/' + suffix);
    if (!suffix) await button(page, '새 여행 계획하기').waitFor();
    return page;
  };
  return { context, state, open };
}

async function edit(page, from, to) {
  await button(page, from + ' 여행 정보 수정').click();
  await page.locator('input[value="' + from + '"]').first().fill(to);
}
async function save(page) {
  await page.locator('form button[type=submit]').filter({ hasText: '저장' }).last().click();
}
async function rename(page, to) {
  await edit(page, '제주도 여행', to);
  await save(page);
  await page.getByRole('heading', { name: to, exact: true }).waitFor();
}
async function waitForSent(page, tripsKey = key) {
  await page.waitForFunction(k => !JSON.parse(localStorage.getItem(k))[0]?.sharedDraft, tripsKey);
}

async function offlineRestart() {
  // Serve the built application with its real worker. A crossorigin script
  // request can differ from the precache request by the Origin header.
  let fixture;
  const server = await preview({
    preview: { host: '127.0.0.1', port: 0, strictPort: true, open: false },
    plugins: [serveFixture(() => fixture)]
  });
  const origin = 'http://127.0.0.1:' + server.httpServer.address().port;
  try {
    const { context, state, open } = await setup([link], 'Asia/Seoul', 390, origin);
    fixture = state;
    const page = await open();
    await page.waitForFunction(() => !!navigator.serviceWorker.controller);
    await context.setOffline(true);
    await page.waitForFunction(() => !navigator.onLine);
    await rename(page, '오프라인 수정');
    await page.getByText('오프라인 수정 · 공유 대기 중').waitFor();
    const response = await page.reload({ waitUntil: 'domcontentloaded' });
    assert.ok(response.fromServiceWorker());
    await page.getByText('오프라인 수정 · 공유 대기 중').waitFor();
    assert.equal(await page.evaluate(() => navigator.onLine), false);
    assert.equal(state.writes.length, 0);
    await context.setOffline(false);
    await waitForSent(page);
    assert.equal(state.writes.length, 1);
    assert.equal(state.trip.name, '오프라인 수정');
    assert.equal((await rows(page))[0].journalEntries[0].body, '비공개 일기');
    await context.close();
  } finally {
    await server.close();
  }
}

async function editsAfterFailure(offline) {
  const { context, state, open } = await setup([link]);
  const page = await open();
  if (offline) {
    await context.setOffline(true);
    await page.waitForFunction(() => !navigator.onLine);
  } else state.fault = 503;
  await rename(page, '내 변경');
  await page.getByText('내 변경 · 공유 대기 중').waitFor();
  if (offline) {
    assert.equal(state.writes.length, 0);
    await edit(page, '내 변경', '최종 일정');
    await save(page);
    await page.getByText('최종 일정 · 공유 대기 중').waitFor();
    await context.setOffline(false);
  } else {
    await button(page, '다시 시도').waitFor();
    const autoRetry = page.waitForResponse(response => response.request().method() === 'PATCH' && response.status() === 503);
    await page.reload();
    await autoRetry;
    await button(page, '다시 시도').waitFor();
    state.fault = null;
    await button(page, '다시 시도').click();
  }
  await waitForSent(page);
  assert.equal(state.trip.name, offline ? '최종 일정' : '내 변경');
  if (offline) assert.equal(state.writes.length, 1);
  assert.doesNotMatch(JSON.stringify(state.writes), /비공개|sharedDraft|local-only/);
  await page.reload();
  await page.getByRole('heading', { name: state.trip.name, exact: true }).waitFor();
  assert.equal((await rows(page))[0].journalEntries[0].body, '비공개 일기');
  await context.close();
}

async function conflict(preferMine) {
  const { context, state, open } = await setup([link]);
  state.fault = 409;
  const page = await open();
  await rename(page, '내 일정 수정');
  await button(page, '내 수정 적용').waitFor();
  await page.reload();
  await button(page, '내 수정 적용').waitFor();
  assert.equal(state.writes.length, 1);
  if (preferMine) {
    state.trip.name = '다시 바뀐 일정';
    state.version++;
    await button(page, '내 수정 적용').click();
    await page.getByText('공유 일정 · 다시 바뀐 일정').waitFor();
    assert.equal(state.writes.length, 1);
    await button(page, '내 수정 적용').click();
    await waitForSent(page);
    assert.equal(state.trip.name, '내 일정 수정');
    assert.equal(state.writes.length, 2);
  } else {
    await button(page, '내 수정본 복사 후 공유 일정 받기').click();
    await page.waitForFunction(k => JSON.parse(localStorage.getItem(k)).length === 2, key);
    const [mine, shared] = await rows(page);
    assert.equal(mine.name, '내 일정 수정 (내 수정본)');
    assert.equal(mine.sharedId, undefined);
    assert.equal(mine.sharedManagementToken, undefined);
    assert.equal(shared.name, '먼저 저장한 일정');
    assert.equal(state.writes.length, 1);
  }
  await context.close();
}

async function twoEditors(sameTrip, simultaneous = false) {
  const { context, open } = await setup([sample, { ...sample, id: 'port', name: '부산 여행' }]);
  const first = await open();
  const second = await open();
  await edit(first, '제주도 여행', '제주 변경');
  await edit(second, sameTrip ? '제주도 여행' : '부산 여행', '둘째 변경');
  if (simultaneous) {
    await Promise.all([save(first), save(second)]);
    await button(first, '제주 변경 여행 정보 수정').waitFor();
  } else {
    await save(first);
    await button(first, '제주 변경 여행 정보 수정').waitFor();
    await save(second);
  }
  if (sameTrip) await second.getByText('다른 탭에서 먼저 수정했어요').waitFor();
  else await button(second, '둘째 변경 여행 정보 수정').waitFor();
  await first.reload();
  await button(first, '제주 변경 여행 정보 수정').waitFor();
  assert.deepEqual((await rows(first)).map(t => t.name), sameTrip
    ? ['둘째 변경 (내 수정본)', '제주 변경', '부산 여행']
    : ['제주 변경', '둘째 변경']);
  await context.close();
}

// Chrome can grant the next Web Lock before the previous renderer's storage
// update arrives. Make that short window deterministic for the second editor.
async function delayedTabStorage(interrupted = false) {
  const { context, open } = await setup([sample, { ...sample, id: 'port', name: '부산 여행' }]);
  const first = await open();
  const second = await open();
  await edit(first, sample.name, '제주 저장');
  await edit(second, '부산 여행', '부산 저장');
  await second.evaluate(interrupt => {
    const before = new Map(Object.entries(localStorage));
    const get = Storage.prototype.getItem;
    const request = navigator.locks.request.bind(navigator.locks);
    navigator.locks.request = (name, options, action) => request(name, options, lock => {
      if (name === 'tripplot.local.trips') {
        Storage.prototype.getItem = function (key) {
          if (this !== localStorage) return get.call(this, key);
          return before.get(key) ?? null;
        };
        const release = () => {
          navigator.locks.request = request;
          Storage.prototype.getItem = get;
          for (const [key, newValue] of Object.entries(localStorage)) {
            if (before.get(key) !== newValue) window.dispatchEvent(new StorageEvent('storage', {
              key, newValue, oldValue: before.get(key) ?? null, storageArea: localStorage
            }));
          }
        };
        if (interrupt) window.resumeStorage = release;
        else setTimeout(release, 120);
      }
      return action(lock);
    });
  }, interrupted);
  await save(first);
  await button(first, '제주 저장 여행 정보 수정').waitFor();
  await save(second);
  if (interrupted) {
    await second.getByText(/다른 탭의 저장이 아직 반영되지 않았습니다/).waitFor();
    assert.deepEqual((await rows(first)).map(t => t.name), ['제주 저장', '부산 여행']);
    await second.evaluate(() => window.resumeStorage());
    await button(second, '알림 닫기').click();
    assert.equal(await second.locator('input[value="부산 저장"]').count(), 1);
    await save(second);
  }
  await button(second, '부산 저장 여행 정보 수정').waitFor();
  const reopened = await open();
  assert.deepEqual((await rows(reopened)).map(t => t.name), ['제주 저장', '부산 저장']);
  await context.close();
}

async function reloadDuringSave() {
  const { context, open } = await setup([sample]);
  const editor = await open();
  const other = await open();
  await edit(editor, sample.name, '저장 기다리는 중');
  // Keep the first tab waiting exactly as it would while the other tab
  // copies photos. A reload must not silently abandon the submitted edit.
  await other.evaluate(() => new Promise(ready => {
    void navigator.locks.request('tripplot.local.trips', () => new Promise(release => {
      window.finishWriting = release;
      ready();
    }));
  }));
  const canLeave = () => editor.evaluate(() =>
    window.dispatchEvent(new Event('beforeunload', { cancelable: true })));
  assert.equal(await canLeave(), true);
  await save(editor);
  assert.equal(await canLeave(), false);
  if (engine === 'chromium') {
    let warned = false;
    editor.once('dialog', async dialog => {
      warned = dialog.type() === 'beforeunload';
      await dialog.dismiss();
    });
    await editor.reload({ timeout: 4000 }).catch(error => {
      if (!warned) throw error;
    });
    assert.ok(warned);
  }
  await other.evaluate(() => window.finishWriting());
  await button(editor, '저장 기다리는 중 여행 정보 수정').waitFor();
  assert.equal(await canLeave(), true);
  await editor.reload();
  await button(editor, '저장 기다리는 중 여행 정보 수정').waitFor();
  await context.close();
}

async function deviceFiles(page) {
  // Populate the same IndexedDB used by the photo and reservation editors.
  for (const name of ['portableMedia', 'tripWorkflow']) {
    await page.route(site + '/fixture/' + name + '.js', route => route.fulfill({
      path: fileURLToPath(new URL('../src/' + name + '.js', import.meta.url))
    }));
  }
  await page.evaluate(async trip => {
    const media = await import('/fixture/portableMedia.js');
    await media.saveLocalPhoto(null, trip, 'journal', 'data:image/png;base64,iVBORw0KGgo=');
    await media.addReservationFile(null, trip, 'place', new File(['fixture'], '개인 예약.pdf'));
    await media.addReservationFile('other-account', trip, 'place', new File(['other'], '다른 계정.pdf'));
  }, sample.id);
}

async function checkCopiedFiles(page, trip) {
  const copied = await page.evaluate(async id => {
    const { localTripMedia } = await import('/fixture/portableMedia.js');
    return localTripMedia(null, id);
  }, trip.id);
  assert.equal(copied.length, 2);
  assert.equal(copied.find(row => row.kind === 'photo')?.owner, trip.journalEntries[0].id);
  const file = copied.find(row => row.kind === 'reservation');
  assert.equal(file?.name, '개인 예약.pdf');
  assert.equal(file.owner, trip.itinerary[0].items[0].id);
}

async function copyWithMedia() {
  const { context, open } = await setup([sample]);
  const page = await open();
  await deviceFiles(page);
  await button(page, '여행 복제').click();
  await page.waitForFunction(k => JSON.parse(localStorage.getItem(k)).length === 2, key);
  const [copy, source] = await rows(page);
  assert.notEqual(copy.id, source.id);
  assert.notEqual(copy.itinerary[0].items[0].id, source.itinerary[0].items[0].id);
  await checkCopiedFiles(page, source);
  await checkCopiedFiles(page, copy);
  await context.close();
}

async function copyWhenFull() {
  const { context, open } = await setup([sample]);
  const page = await open();
  await deviceFiles(page);
  await page.evaluate(k => {
    const save = Storage.prototype.setItem;
    Storage.prototype.setItem = function (name, value) {
      if (name === k) throw new DOMException('Storage full', 'QuotaExceededError');
      return save.call(this, name, value);
    };
  }, key);
  await button(page, '여행 복제').click();
  await page.getByText('기기에 저장하지 못했어요', { exact: true }).waitFor();
  assert.equal((await rows(page)).length, 1);
  await checkCopiedFiles(page, sample);
  const owners = await page.evaluate(() => new Promise((resolve, reject) => {
    const db = indexedDB.open('tripplot-private-media');
    db.onsuccess = () => {
      const keys = db.result.transaction('files').objectStore('files').getAllKeys();
      keys.onsuccess = () => {
        db.result.close();
        resolve(keys.result.map(k => [k[0], k[1]]));
      };
      keys.onerror = reject;
    };
    db.onerror = reject;
  }));
  assert.deepEqual(owners, [['guest', sample.id], ['guest', sample.id], ['other-account', sample.id]]);
  await context.close();
}

async function protectDeletedPlace(attachmentOnly = false) {
  const initial = structuredClone(link);
  if (attachmentOnly) delete initial.itinerary[0].items[0].memo;
  const { context, state, open } = await setup([initial]);
  const page = await open();
  await deviceFiles(page);
  await context.setOffline(true);
  await page.getByText(/오프라인 모드/).first().waitFor();
  state.trip.itinerary[0].items = [];
  state.version++;
  await context.setOffline(false);
  await page.waitForLoadState('networkidle');
  const [local] = await rows(page);
  assert.equal(local.itinerary[0].items[0].name, '한라산');
  assert.equal(local.sharedDraft.protectsPrivate, true);
  if (!attachmentOnly) assert.equal(local.itinerary[0].items[0].memo, '비공개 메모');
  assert.equal(state.writes.length, 0);
  await page.reload();
  await button(page, '내 수정본 복사 후 공유 일정 받기').click();
  await page.waitForFunction(k => JSON.parse(localStorage.getItem(k)).length === 2, key);
  const [copy, shared] = await rows(page);
  assert.equal(copy.sharedId, undefined);
  if (!attachmentOnly) assert.equal(copy.itinerary[0].items[0].memo, '비공개 메모');
  assert.equal(shared.itinerary[0].items.length, 0);
  await checkCopiedFiles(page, copy);
  assert.equal(state.writes.length, 0);
  await context.close();
}

async function incompleteResponse() {
  const { context, state, open } = await setup([link]);
  state.trip = { ...sample, itinerary: [{ day: 1, items: null }] };
  const page = await open();
  await page.waitForLoadState('networkidle');
  assert.equal((await rows(page))[0].itinerary[0].items[0]?.name, '한라산');
  await rename(page, '보관한 수정');
  await button(page, '다시 시도').waitFor();
  assert.equal(state.writes.length, 0);
  state.trip = publicSchedule(sample);
  await button(page, '다시 시도').click();
  await waitForSent(page);
  assert.equal(state.trip.name, '보관한 수정');
  assert.equal(state.trip.itinerary[0].items[0].name, '한라산');
  await context.close();
}

async function olderPrivateEditor() {
  const { context, state, open } = await setup([sample]);
  const old = await open();
  const other = await open();
  await edit(old, sample.name, '공유 전의 개인 수정');
  await button(other, '제주도 여행 친구 초대').click();
  await button(other, '일정만 공유하기').click();
  await button(other, '제주도 여행 공유 해제').waitFor();
  await save(old);
  await old.getByText('다른 탭에서 먼저 수정했어요').waitFor();
  const [copy, shared] = await rows(old);
  assert.equal(copy.name, '공유 전의 개인 수정 (내 수정본)');
  assert.equal(copy.sharedId, undefined);
  assert.equal(shared.sharedId, id);
  assert.equal(shared.sharedDraft, undefined);
  assert.equal(state.trip.name, sample.name);
  assert.equal(state.writes.length, 1);
  await context.close();
}

async function openEditorDuringRefresh() {
  const { context, state, open } = await setup([link]);
  const page = await open();
  await edit(page, '제주도 여행', '열어 둔 수정');
  await context.setOffline(true);
  await page.getByText(/오프라인 모드/).first().waitFor();
  state.trip.name = '편집 중 먼저 저장';
  state.version++;
  await context.setOffline(false);
  await page.getByText(/오프라인 모드/).first().waitFor({ state: 'hidden' });
  await page.waitForLoadState('networkidle');
  assert.equal((await rows(page))[0].name, '제주도 여행');
  await save(page);
  await page.getByText('공유 일정 · 편집 중 먼저 저장').waitFor();
  assert.equal((await rows(page))[0].name, '열어 둔 수정');
  assert.equal(state.writes.length, 0);
  await context.close();
}

async function storageFailure() {
  const { context, state, open } = await setup([sample]);
  const page = await open();
  await page.evaluate(k => {
    const save = Storage.prototype.setItem;
    Storage.prototype.setItem = function (name, value) {
      if (name === k) throw new DOMException('Storage full', 'QuotaExceededError');
      return save.call(this, name, value);
    };
  }, key);
  await button(page, '제주도 여행 친구 초대').click();
  await button(page, '일정만 공유하기').click();
  await page.getByText('공유 실패', { exact: true }).waitFor();
  assert.equal(state.writes.length, 1);
  assert.equal(state.revoked, id);
  assert.equal((await rows(page))[0].sharedId, undefined);
  await button(page, '알림 닫기').click();
  await edit(page, '제주도 여행', '보관할 수정');
  await save(page);
  await page.getByText('기기에 저장하지 못했어요', { exact: true }).waitFor();
  assert.equal((await rows(page))[0].name, sample.name);
  await button(page, '알림 닫기').click();
  assert.equal(await page.locator('input[value="보관할 수정"]').count(), 1);
  await context.close();
}

async function checklist() {
  const { context, state, open } = await setup([link]);
  const page = await open();
  await button(page, '일정 보기').click();
  await button(page, '여행 준비 체크리스트').click();
  await page.getByRole('checkbox', { name: '여권 및 신분증' }).check();
  await page.waitForFunction(k => JSON.parse(localStorage.getItem(k))[0].checklist?.[0]?.checked, key);
  await page.reload();
  await button(page, '여행 준비 체크리스트').or(button(page, '일정 보기')).first().waitFor();
  if (await button(page, '일정 보기').isVisible()) await button(page, '일정 보기').click();
  await button(page, '여행 준비 체크리스트').click();
  assert.ok(await page.getByRole('checkbox', { name: '여권 및 신분증' }).isChecked());
  assert.ok((await rows(page))[0].checklist[0].checked);
  assert.equal(state.writes.length, 0);
  await context.close();
}

async function revokeFromHome() {
  const { context, state, open } = await setup([link]);
  const page = await open();
  const control = button(page, '제주도 여행 공유 해제');
  assert.ok(await control.isVisible(), 'the link owner needs a way to revoke from the mobile trip list');
  await control.click();
  await button(page, '취소').click();
  assert.equal(state.revoked, undefined);
  assert.equal((await rows(page))[0].sharedId, id);
  await control.click();
  await button(page, '공유 해제하기').click();
  await page.getByText('공유 해제 완료', { exact: true }).waitFor();
  assert.equal(state.revoked, id);
  const [saved] = await rows(page);
  assert.equal(saved.sharedId, undefined);
  assert.equal(saved.sharedManagementToken, undefined);
  assert.equal(saved.journalEntries[0].body, '비공개 일기');
  await page.reload();
  await button(page, '제주도 여행 친구 초대').waitFor();
  await context.close();
}

async function mobileConflictLayout() {
  for (const width of [320, 390]) {
    const { context, state, open } = await setup([link], 'Asia/Seoul', width);
    state.fault = 409;
    const page = await open();
    await rename(page, '제주 한라산 일정');
    const keep = button(page, '내 수정본 복사 후 공유 일정 받기');
    const apply = button(page, '내 수정 적용');
    await apply.waitFor();
    await page.evaluate(() => document.fonts.ready);
    for (const action of [keep, apply]) {
      const available = await action.evaluate(button => {
        const box = button.getBoundingClientRect();
        return button.contains(document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2));
      });
      assert.ok(available, 'conflict controls should clear the bottom navigation at ' + width);
    }
    await keep.click();
    const title = page.getByRole('heading', { name: '제주 한라산 일정 (내 수정본)', exact: true });
    await title.waitFor();
    const box = await title.boundingBox();
    assert.ok(box.height < 65, 'the name should wrap by word instead of forming a vertical column');
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await context.close();
  }
}

async function protectReplacedLink() {
  const { context, state, open } = await setup([link]);
  const page = await open();
  const other = await open();
  const control = button(page, '제주도 여행 공유 해제');
  state.fault = 503;
  await control.click();
  await button(page, '공유 해제하기').click();
  await page.getByText('공유 해제 실패', { exact: true }).waitFor();
  assert.equal((await rows(page))[0].sharedManagementToken, 'local-only');
  await button(page, '알림 닫기').click();
  state.fault = null;
  await control.click();
  const replacement = { ...link, sharedId: 'a33033ce-4746-4b16-b1fc-02182d8251b4', sharedManagementToken: 'new' };
  await other.evaluate(([k, changed]) => localStorage.setItem(k, JSON.stringify([changed])), [key, replacement]);
  await button(page, '공유 해제하기').click();
  await page.getByText(/다른 탭에서 공유 링크가 변경/).waitFor();
  assert.equal(state.revoked, undefined);
  assert.equal((await rows(page))[0].sharedManagementToken, 'new');
  await context.close();
}

async function joinAndReload() {
  const { context, state, open } = await setup([sample]);
  state.trip = { ...state.trip, shareMode: 'collaborative' };
  const page = await open('?share=' + id);
  await button(page, '공동 편집 참여').click();
  await button(page, '일정에 참여하기').click();
  await page.getByText('참여 완료', { exact: true }).waitFor();
  await button(page, '알림 닫기').click();
  const [joined, own] = await rows(page);
  assert.equal(joined.id, 'shared-' + id);
  assert.equal(joined.sharedSourceTripID, sample.id);
  assert.doesNotMatch(JSON.stringify(joined), /비공개/);
  assert.equal(own.journalEntries[0].body, '비공개 일기');
  assert.equal(new URL(page.url()).searchParams.has('share'), false);
  await page.reload();
  await page.getByRole('heading', { name: '공동 편집본 · 제주도 여행', exact: true }).waitFor();
  assert.equal(await button(page, '공동 편집 참여').count(), 0);
  assert.equal(await page.getByRole('button', { name: /공유 해제/ }).count(), 0);
  await context.close();
}

async function privacy() {
  const { context, state, open } = await setup([sample]);
  const owner = await open();
  await button(owner, '제주도 여행 친구 초대').click();
  await button(owner, '취소').click();
  assert.equal(state.writes.length, 0);
  await button(owner, '제주도 여행 친구 초대').click();
  await button(owner, '일정만 공유하기').click();
  await owner.waitForFunction(k => JSON.parse(localStorage.getItem(k))[0].sharedId, key);
  assert.equal(state.writes.length, 1);
  assert.doesNotMatch(JSON.stringify(state.writes), /비공개|sharedDraft|local-only/);
  assert.equal((await rows(owner))[0].journalEntries[0].body, '비공개 일기');
  // Simulate an old, unfiltered record. Even that response must be filtered
  // before the recipient views or downloads the itinerary.
  const visitor = await setup([]);
  visitor.state.trip = { ...sample, shareMode: 'collaborative' };
  const page = await visitor.open('?share=' + id);
  await page.getByText('한라산', { exact: true }).first().waitFor();
  const downloading = page.waitForEvent('download');
  await button(page, '여행 데이터 백업 내보내기').click();
  const backup = readFileSync(await (await downloading).path(), 'utf8');
  assert.match(backup, /한라산/);
  assert.doesNotMatch(backup, /비공개|sharedDraft|local-only/);
  assert.deepEqual(await rows(page), []);
  await visitor.context.close();
  await context.close();
}

async function signInWithDraft() {
  // The real client runs against in-memory auth and personal records on the
  // same synthetic origin. Never use a saved browser session or a live key.
  const { context, state, open } = await setup([link]);
  const actor = '12111111-2222-4333-b444-555555555555';
  const user = { id: actor, email: 'tester@example.invalid', role: 'authenticated', aud: 'authenticated' };
  const records = [];
  const reply = async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname;
    const json = data => route.fulfill({ json: data });
    if (path === '/api/config') return json({ supabaseUrl: site, supabaseAnonKey: 'fixture-only' });
    if (path === '/auth/v1/token') return json({
      access_token: 'test-access', expires_in: 3600, token_type: 'bearer', refresh_token: 'test-refresh', user
    });
    if (path === '/auth/v1/user') return json(user);
    if (path === '/rest/v1/user_state') return json([]);
    if (path === '/rest/v1/user_sync_records') return json(records);
    if (path === '/rest/v1/rpc/apply_user_sync_operation') {
      const input = request.postDataJSON();
      const index = records.findIndex(row => row.record_id === input.p_record_id);
      const old = records[index];
      if ((old?.revision ?? 0) !== input.p_expected_revision) return json({ status: 'conflict', record: old });
      const record = {
        user_id: actor, record_type: input.p_record_type, record_id: input.p_record_id, payload: input.p_payload,
        revision: input.p_expected_revision + 1, updated_at: new Date().toISOString(), deleted_at: input.p_deleted_at
      };
      if (index < 0) records.push(record);
      else records[index] = record;
      return json({ status: 'applied', record });
    }
    if (path === '/rest/v1/rpc/tripplot_team') {
      return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Team unavailable' } });
    }
    return route.abort();
  };
  for (const path of ['/api/config', '/auth/**', '/rest/**']) await context.route(site + path, reply);
  const page = await open();
  state.fault = 503;
  await rename(page, '내가 고친 제주도');
  await button(page, '다시 시도').waitFor();
  await button(page, '로그인 / 회원가입').click();
  await page.locator('#auth-email').fill(user.email);
  await page.locator('#auth-password').fill('fixture-only');
  await button(page, '이메일로 로그인').click();
  await button(page, '로그아웃').waitFor();
  const safe = button(page, '충돌 없는 기존 자료 가져오기');
  await safe.click();
  await safe.waitFor({ state: 'detached' });
  await page.getByText(/로그인 전에 수정/).waitFor();
  assert.equal(records.length, 1);
  assert.doesNotMatch(JSON.stringify(records), /sharedDraft|sharedManagementToken|local-only/);
  assert.equal(records[0].payload.name, '내가 고친 제주도');
  assert.equal(records[0].payload.journalEntries[0].body, '비공개 일기');
  assert.equal((await rows(page, storageKeys(actor).trips))[0].sharedManagementToken, 'local-only');
  assert.equal((await rows(page, storageKeys(actor).trips))[0].sharedDraft.blocked, true);
  state.fault = null;
  const before = state.writes.length;
  await page.reload();
  await page.getByText(/로그인 전에 수정/).waitFor();
  assert.equal(state.writes.length, before);
  await button(page, '다시 시도').click();
  await waitForSent(page, storageKeys(actor).trips);
  assert.equal(state.writes.length, before + 1);
  assert.equal(state.trip.name, '내가 고친 제주도');
  assert.doesNotMatch(JSON.stringify(state.writes), /비공개|sharedDraft|local-only/);
  await button(page, '내가 고친 제주도 공유 해제').click();
  await button(page, '공유 해제하기').click();
  await page.getByText('공유 해제 완료', { exact: true }).waitFor();
  assert.equal(state.revoked, id);
  assert.equal(records[0].payload.sharedId, undefined);
  await button(page, '알림 닫기').click();
  await page.reload();
  await button(page, '내가 고친 제주도 친구 초대').click();
  await button(page, '기존 공유 링크 만들기').click();
  await button(page, '일정만 공유하기').waitFor();
  await button(page, '취소').click();
  assert.equal(state.writes.length, before + 1);
  await context.close();
}

async function calendar(timezone) {
  const { context, open } = await setup([], timezone, 1090);
  const page = await open();
  await button(page, '새 여행 계획하기').click();
  await page.getByLabel('여행 이름', { exact: true }).fill('이틀 여행');
  const dates = page.locator('input[type="date"]');
  await dates.nth(0).fill('2026-11-01');
  await dates.nth(1).fill('2026-11-02');
  await button(page, '여행 만들기').click();
  await page.waitForFunction(k => JSON.parse(localStorage.getItem(k)).length === 1, key);
  await page.reload();
  await page.getByRole('heading', { name: '이틀 여행', exact: true }).waitFor();
  assert.equal((await rows(page))[0].itinerary.length, 2);
  await context.close();
}

try {
  let count = 0;
  for (const [name, run] of [
    ['service worker offline restart and replay', offlineRestart],
    ['editor remains open during refresh', openEditorDuringRefresh],
    ['storage full preserves input and withdraws link', storageFailure],
    ['private checklist', checklist],
    ['offline reconnect', () => editsAfterFailure(true)],
    ['HTTP 503 and reload', () => editsAfterFailure(false)],
    ['conflict and a second concurrent edit', () => conflict(true)],
    ['conflict with a private copy', () => conflict(false)],
    ['different trips in two open editors', () => twoEditors(false)],
    ['different trips with simultaneous saves', () => twoEditors(false, true)],
    ['delayed cross-tab storage after a Web Lock handoff', delayedTabStorage],
    ['a stalled second tab keeps the edit open for a safe retry', () => delayedTabStorage(true)],
    ['same trip in two open editors', () => twoEditors(true)],
    ['reload during an unfinished local save', reloadDuringSave],
    ['device photos and reservation attachments follow private duplicates', copyWithMedia],
    ['device photos roll back when a copy cannot be saved', copyWhenFull],
    ['remote deletion preserves private notes and files', protectDeletedPlace],
    ['remote deletion protects an attachment without a memo', () => protectDeletedPlace(true)],
    ['incomplete server response cannot erase a day', incompleteResponse],
    ['private editor stays private when another tab creates a link', olderPrivateEditor],
    ['mobile conflict layout and long private title', mobileConflictLayout],
    ['mobile link revocation, cancellation and local retention', revokeFromHome],
    ['mobile link revocation after failure or replacement in another tab', protectReplacedLink],
    ['join a link with a matching private trip ID and reload', joinAndReload],
    ['consent, private fields and downloaded backup', privacy],
    ['guest edit across sign-in, private sync, consent and fallback', signInWithDraft],
    ['New York clock change', () => calendar('America/New_York')],
    ['Seoul calendar', () => calendar('Asia/Seoul')]
  ]) {
    if (process.env.TRIPPLOT_TEST_FILTER && !name.includes(process.env.TRIPPLOT_TEST_FILTER)) continue;
    await run();
    assert.deepEqual(errors, []);
    count++;
    console.log('PASS', name);
  }
  assert.ok(count > 0, 'No matching browser scenarios');
  console.log(count + ' browser scenarios passed');
} finally {
  await browser.close();
}
