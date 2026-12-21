// Run after npm run build. Each scenario has its own empty browser profile.
// All authentication, sync and deletion requests terminate in this file.
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { LOCAL_SYNC_TRIPS_KEY, LOCAL_SYNC_SAVED_PLACES_KEY, SYNC_CHECKPOINT_PREFIX } from '../src/sync/localSyncStorage.js';
import { storageKeys } from '../src/sync/accountStorage.js';
import { seedAccountStores, verifyAccountStores } from './account-storage-fixture.mjs';

const require = createRequire(import.meta.url);
const { chromium, webkit } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const dist = resolve(process.env.TRIPPLOT_TEST_DIST || fileURLToPath(new URL('../dist', import.meta.url)));
assert.ok(existsSync(resolve(dist, 'index.html')), 'Run npm run build first');
const engine = process.env.TRIPPLOT_TEST_BROWSER || 'chromium';
assert.ok(['chromium', 'webkit'].includes(engine), 'Choose chromium or webkit');
const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const browser = engine === 'webkit' ? await webkit.launch() : await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH || (existsSync(chrome) ? chrome : undefined)
});

const origin = 'https://tripplot.test';
const actor = (name, id) => ({
  id, email: name + '@example.invalid', aud: 'authenticated', role: 'authenticated'
});
const first = actor('first', '7c4403c9-cef0-490f-a3a3-9f2be79d6a66');
const second = actor('second', 'b7ea956a-9096-4b03-91f7-b86d9c30abdc');
const trip = (id, name) => ({
  id, name, createdAt: 1700000000000, updatedAt: 1700000000000,
  itinerary: [{ day: 1, items: [] }], reserveItems: [], expenses: [],
  budgetSettings: { limitKRW: 1000000, travelCurrency: 'KRW' }
});
const privateTrip = {
  ...trip('jeju', '계정 전용 여행'),
  expenses: [{ id: 'food', name: '점심', amount: 16000, memo: '계정 지출 메모', currency: 'KRW' }],
  travelDetails: { stayAddress: '계정에만 있는 숙소 주소' }
};
const privatePlace = { id: 'cafe', name: '계정 저장 장소', loc: '서울시 종로구', country: '한국' };
const otherTrip = trip('osaka', '두 번째 계정 여행');
const guestName = '비로그인 원본 여행';
const privateFields = /계정 전용 여행|계정 지출 메모|계정에만 있는 숙소 주소|계정 저장 장소/;
const token = user => 'fixture-' + user.id;
const row = (user, payload, type = 'trip') => ({
  user_id: user.id, record_type: type, record_id: payload.id, payload, revision: 1,
  updated_at: new Date().toISOString(), deleted_at: null
});

async function fixture(context) {
  const records = new Map([
    [first, [row(first, privateTrip), row(first, privatePlace, 'savedPlace')]],
    [second, [row(second, otherTrip)]]
  ]);
  const writes = [];
  await context.route('**/*', route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin !== origin) return route.abort();
    const path = url.pathname;
    const json = data => route.fulfill({ json: data });
    if (path === '/api/config') return json({ supabaseUrl: origin, supabaseAnonKey: 'fixture-only' });
    if (path === '/auth/v1/token') {
      const user = [first, second].find(u => u.email === request.postDataJSON().email);
      if (!user || !records.has(user)) return route.fulfill({ status: 401 });
      return json({
        access_token: token(user), token_type: 'bearer', expires_in: 3600,
        refresh_token: 'mock-' + user.id, user
      });
    }
    if (path === '/auth/v1/logout') return route.fulfill({ status: 204 });
    if (path.startsWith('/auth/') || path.startsWith('/rest/') || path === '/api/account') {
      // Bind each response to the request's session, including requests from older tabs.
      const user = [first, second].find(u => request.headers().authorization === 'Bearer ' + token(u));
      if (!records.has(user)) return route.fulfill({ status: 401 });
      if (path === '/auth/v1/user') return json(user);
      if (path === '/api/account' && request.method() === 'DELETE') {
        records.delete(user);
        return json({ deleted: true });
      }
      if (path === '/rest/v1/user_state') return json([]);
      if (path === '/rest/v1/user_sync_records') return json(records.get(user));
      if (path === '/rest/v1/rpc/apply_user_sync_operation') {
        const input = request.postDataJSON();
        writes.push({ user, input });
        const rows = records.get(user);
        const existing = rows.find(r => r.record_id === input.p_record_id && r.record_type === input.p_record_type);
        if ((existing?.revision || 0) !== input.p_expected_revision) return json({ status: 'conflict', record: existing });
        const record = {
          ...row(user, { id: input.p_record_id }, input.p_record_type), payload: input.p_payload,
          revision: input.p_expected_revision + 1, deleted_at: input.p_deleted_at
        };
        if (existing) rows[rows.indexOf(existing)] = record;
        else rows.push(record);
        return json({ status: 'applied', record });
      }
      return route.abort();
    }
    const file = resolve(dist, path === '/' ? 'index.html' : path.slice(1));
    if (!file.startsWith(dist + sep) || !existsSync(file)) return route.abort();
    return route.fulfill({ path: file });
  });
  return { records, writes };
}

const button = (page, name) => page.getByRole('button', { name, exact: true });
const text = (page, value) => page.getByText(value, { exact: true });
const importButton = page => button(page, '충돌 없는 기존 자료 가져오기');
const guestButton = page => button(page, '로그인 / 회원가입');
const backupButton = page => button(page, '여행 데이터 백업 내보내기');

async function login(page, user = first) {
  await guestButton(page).tap();
  await page.locator('#auth-email').fill(user.email);
  await page.locator('#auth-password').fill('mock-for-local');
  await button(page, '이메일로 로그인').tap();
  await button(page, '로그아웃').waitFor();
  const expected = text(page, user === first ? privateTrip.name : otherTrip.name);
  await expected.or(importButton(page)).first().waitFor();
  if (await importButton(page).isVisible()) {
    await importButton(page).tap();
    await page.locator('#sync-migration-title').waitFor({ state: 'hidden' });
  }
  await expected.waitFor();
}

async function logout(page) {
  await button(page, '로그아웃').tap();
  await guestButton(page).waitFor();
}

async function assertGuest(page, hasGuestTrip = false) {
  await guestButton(page).waitFor();
  await button(page, '내 여행').tap();
  await button(page, '새 여행 계획하기').waitFor();
  assert.doesNotMatch(await page.locator('body').innerText(), privateFields);
  const guest = await page.evaluate(keys => keys.map(key => JSON.parse(localStorage.getItem(key) || '[]')),
    [LOCAL_SYNC_TRIPS_KEY, LOCAL_SYNC_SAVED_PLACES_KEY]);
  assert.doesNotMatch(JSON.stringify(guest), privateFields);
  assert.equal(await button(page, '일정 보기').count(), hasGuestTrip ? 1 : 0);
  if (hasGuestTrip) await text(page, guestName).waitFor();
  else await text(page, '아직 계획된 여행이 없습니다').waitFor();
  await button(page, '저장').tap();
  await text(page, '저장한 장소').waitFor();
  assert.ok(await text(page, '저장한 장소가 없습니다').isVisible(), 'Saved places must also be isolated');
  await button(page, '내 여행').tap();
}

async function logoutAndReturn({ page }) {
  await login(page);
  await seedAccountStores(page, first.id, second.id);
  await logout(page);
  await assertGuest(page);
  await verifyAccountStores(page, first.id, second.id, false);
  await page.reload();
  await assertGuest(page);
  await login(page);
  await button(page, '저장').tap();
  await text(page, '저장한 장소').waitFor();
  assert.ok(await text(page, '1 장소').isVisible(), 'Returning to the same account must restore saved places');
}

async function failedLogout({ page }) {
  await login(page);
  let failed = false;
  await page.route(origin + '/auth/v1/logout*', route => {
    failed = true;
    return route.abort('connectionfailed');
  });
  await logout(page);
  assert.ok(failed, 'Exercise local sign-out when the auth service is unreachable');
  await page.reload();
  await assertGuest(page);
}

async function deleteAccount({ page, records }) {
  await login(page);
  await seedAccountStores(page, first.id, second.id);
  const unavailable = '동행자 기록 보호 기능을 확인할 수 없어 계정 삭제를 중단했습니다.';
  await page.route(origin + '/api/account', route => route.fulfill({
    status: 503, json: { error: { message: unavailable } }
  }), { times: 1 });
  await button(page, '더보기').tap();
  await text(page, '계정 삭제').tap();
  await page.getByPlaceholder('삭제', { exact: true }).fill('삭제');
  await button(page, '계정 영구 삭제').tap();
  await text(page, unavailable).waitFor();
  assert.ok(records.has(first));
  await verifyAccountStores(page, first.id, second.id, false);
  await seedAccountStores(page, first.id, second.id);
  await button(page, '계정 영구 삭제').tap();
  await text(page, '계정 삭제 완료').waitFor();
  assert.ok(!records.has(first));
  await page.reload();
  await assertGuest(page);
  await verifyAccountStores(page, first.id, second.id, true);
  const { trips, places } = storageKeys(first.id);
  assert.deepEqual(await page.evaluate(keys => keys.map(key => localStorage.getItem(key)), [trips, places]), [null, null]);
}

async function switchAccount({ page, writes, records }) {
  await login(page);
  await logout(page);
  await page.reload();
  await login(page, second);
  assert.doesNotMatch(JSON.stringify(writes.filter(w => w.user === second)), privateFields);
  assert.deepEqual(records.get(second).map(r => r.payload.name), [otherTrip.name]);
  assert.doesNotMatch(await page.locator('body').innerText(), privateFields);
}

async function guestBackup({ page, records }) {
  await button(page, '새 여행 계획하기').tap();
  await page.getByLabel('여행 이름', { exact: true }).fill(guestName);
  const dates = page.locator('input[type="date"]');
  await dates.nth(0).fill('2027-05-01');
  await dates.nth(1).fill('2027-05-02');
  await button(page, '여행 만들기').tap();
  await button(page, '새 여행 만들기 창 닫기').waitFor({ state: 'detached' });
  assert.equal(await button(page, '나중에').count(), 0, 'normal trip creation must not restart dismissed onboarding');
  await button(page, '일정 보기').waitFor();
  await page.reload();
  await text(page, guestName).waitFor();
  await login(page);
  assert.ok(records.get(first).some(r => r.payload.name === guestName));
  await logout(page);
  await page.reload();
  await assertGuest(page, true);
  await button(page, '일정 보기').tap();
  const downloading = page.waitForEvent('download');
  await backupButton(page).tap();
  const backup = readFileSync(await (await downloading).path(), 'utf8');
  assert.equal(JSON.parse(backup).name, guestName);
  assert.doesNotMatch(backup, privateFields);
}

async function otherTab({ page, context }) {
  await login(page);
  const tab = await context.newPage();
  await tab.goto(origin);
  await text(tab, privateTrip.name).waitFor();
  await button(tab, '일정 보기').tap();
  await backupButton(tab).waitFor();
  await page.bringToFront();
  await logout(page);
  await tab.bringToFront();
  await backupButton(tab).waitFor({ state: 'hidden' });
  await assertGuest(tab);
}

async function upgrade({ page, records }, signedInBefore) {
  // Reopen an installation from before guest and account keys were separated.
  const oldTrip = signedInBefore ? privateTrip : trip('old', guestName);
  await page.evaluate(([oldTrip, place, checkpoint]) => {
    localStorage.clear();
    localStorage.setItem('travelplaner_onboarding_seen_v1', 'true');
    localStorage.setItem('travelplaner_sync_v2_local_trips', JSON.stringify([oldTrip]));
    if (checkpoint) {
      localStorage.setItem('travelplaner_sync_v2_local_saved_places', JSON.stringify([place]));
      localStorage.setItem(checkpoint, '{}');
    }
  }, [oldTrip, privatePlace, signedInBefore ? SYNC_CHECKPOINT_PREFIX + first.id : null]);
  await page.reload();
  await assertGuest(page, !signedInBefore);
  if (signedInBefore) {
    await login(page, second);
    assert.deepEqual(records.get(second).map(r => r.payload.name), [otherTrip.name]);
  }
}

async function delayedDelete({ page, context, records }) {
  await login(page);
  const other = await context.newPage();
  await other.goto(origin);
  await text(other, privateTrip.name).waitFor();
  await page.bringToFront();
  let release;
  const held = new Promise(resolve => { release = resolve; });
  await page.route(origin + '/api/account', async route => {
    await held;
    records.delete(first);
    await route.fulfill({ json: { deleted: true } });
  });
  await button(page, '더보기').tap();
  await text(page, '계정 삭제').tap();
  await page.getByPlaceholder('삭제', { exact: true }).fill('삭제');
  const sent = page.waitForRequest(origin + '/api/account');
  await button(page, '계정 영구 삭제').tap();
  await sent;
  await other.bringToFront();
  try {
    await logout(other);
    await login(other, second);
    await page.bringToFront();
    await text(page, otherTrip.name).waitFor();
  } finally {
    release();
  }
  await page.waitForFunction(key => !localStorage.getItem(key), storageKeys(first.id).trips);
  await page.reload();
  await text(page, otherTrip.name).waitFor();
  await button(page, '로그아웃').waitFor();
  assert.equal(await text(page, '계정 삭제 완료').count(), 0);
  await logout(page);
  await assertGuest(page);
  assert.equal(await text(page, '계정 삭제 완료').count(), 0);
}

const scenarios = [
  ['a delayed deletion cannot sign out or notify a newer session in another tab', delayedDelete],
  ['logout, reload, and sign back in', logoutAndReturn],
  ['local sign-out when server logout fails', failedLogout],
  ['failed deletion, successful retry and guest reload', deleteAccount],
  ['another account cannot import the previous account', switchAccount],
  ['guest backup survives explicit import and excludes cloud data', guestBackup],
  ['logout closes the itinerary in a second tab', otherTab],
  ['previously synced legacy records stay private on upgrade', env => upgrade(env, true)],
  ['legacy guest itinerary is retained on upgrade', env => upgrade(env, false)]
];

try {
  for (const [name, run] of scenarios) {
    const context = await browser.newContext({
      viewport: { width: 390, height: 844 }, locale: 'ko-KR', timezoneId: 'Asia/Seoul',
      isMobile: true, hasTouch: true, serviceWorkers: 'block'
    });
    context.setDefaultTimeout(12000);
    const errors = [];
    context.on('page', p => p.on('pageerror', e => errors.push(e.message)));
    try {
      const server = await fixture(context);
      const page = await context.newPage();
      await page.goto(origin);
      await button(page, '나중에').tap();
      await run({ page, context, ...server });
      assert.deepEqual(errors, []);
      console.log('PASS', name);
    } catch (error) {
      console.error('FAIL', name, error);
      process.exitCode = 1;
    } finally {
      await context.close();
    }
  }
} finally {
  await browser.close();
}
