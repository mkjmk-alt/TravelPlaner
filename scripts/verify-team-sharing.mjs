// Two isolated browser profiles, a loopback preview and disposable PostgreSQL.
import assert from 'node:assert/strict';
import { fork } from 'node:child_process';
import { once } from 'node:events';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { chromium, webkit } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

const preview = fork(new URL('./team-preview.mjs', import.meta.url), [], {
  // Limit the short-lived Vite build during repeated local browser tests.
  env: { ...process.env, TEAM_PORT: '0',
    RAYON_NUM_THREADS: process.env.RAYON_NUM_THREADS || '2',
    TOKIO_WORKER_THREADS: process.env.TOKIO_WORKER_THREADS || '2'
  }
});
const closed = once(preview, 'exit');
let browser;
const button = (page, name) => page.getByRole('button', { name, exact: true });
const click = (page, name) => button(page, name).click();
const label = (page, name) => page.getByLabel(name, { exact: true });
const visible = (page, text) => page.getByText(text, { exact: true }).first().waitFor();
const idle = page => page.locator('button[disabled]').filter({ hasText: '새로고침' }).waitFor({ state: 'hidden' });
const errors = [];

async function openAccount(origin, number) {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 }, locale: 'ko-KR', serviceWorkers: 'block'
  });
  context.setDefaultTimeout(18000);
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto(origin);
  await click(page, '연습 계정 ' + number);
  return page;
}

async function edit(page, time) {
  await click(page, '카페 수정');
  await label(page, '방문 시간').fill(time);
}

async function save(page) {
  await page.locator('form').getByRole('button', { name: '저장', exact: true }).click();
  await idle(page);
}

async function refresh(page) {
  await click(page, '새로고침');
  await idle(page);
}

try {
  const [{ origin }] = await Promise.race([
    once(preview, 'message', { signal: AbortSignal.timeout(45000) }),
    closed.then(() => { throw Error('Team fixture exited during startup'); })
  ]);
  assert.match(origin, /^http:\/\/127\.0\.0\.1:\d+$/);
  const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  browser = process.env.TRIPPLOT_TEST_BROWSER === 'webkit' ? await webkit.launch() : await chromium.launch({
    headless: true, executablePath: process.env.CHROMIUM_PATH || (existsSync(chrome) ? chrome : undefined)
  });
  const owner = await openAccount(origin, 1);
  const editor = await openAccount(origin, 2);
  owner.on('dialog', dialog => {
    if (dialog.type() === 'confirm' && (dialog.message().includes('참여자 권한을 변경할까요') || dialog.message().includes('공동 여행을 삭제할까요?'))) {
      return dialog.accept();
    }
    errors.push('Unexpected dialog: ' + dialog.type());
    return dialog.dismiss();
  });
  const title = '국내 공동 여행';
  async function reopen() {
    await click(editor, '공동 여행 닫기');
    await click(editor, '연습 계정 2');
    await editor.getByRole('button', { name: new RegExp(title) }).click();
    await visible(editor, '카페');
    await idle(editor);
  }

  await label(owner, '공동 여행 이름').fill(title);
  await click(owner, '공동 여행 만들기');
  await visible(owner, '카페');
  await owner.locator('summary').click();
  await click(owner, '편집자 초대');
  const invite = label(owner, '발급한 초대 코드');
  await label(editor, '공동 여행 초대 코드').fill(await invite.inputValue());
  await label(editor, '참여 이름').fill('동행자');
  await click(editor, '코드로 참여');
  await visible(editor, '카페');
  await idle(editor);
  await editor.context().setOffline(true);
  await reopen();
  await visible(editor, '1일차 · 14:00');
  await editor.context().setOffline(false);
  await refresh(owner);
  await owner.getByLabel(/동행자/).waitFor();
  await invite.waitFor({ state: 'detached' });
  assert.equal(await button(owner, '코드 복사').count(), 0);
  await owner.locator('summary').click();
  console.log('PASS editor joined, cached itinerary reopens offline, consumed invitation disappears');

  const writes = [];
  editor.context().on('request', request => {
    if (request.url() !== origin + '/rpc') return;
    const { input, action } = request.postDataJSON();
    if (action === 'write') writes.push(input.operation);
  });
  const mirror = await editor.context().newPage();
  mirror.on('pageerror', error => errors.push(error.message));
  await mirror.goto(origin);
  await click(mirror, '연습 계정 2');
  await mirror.getByRole('button', { name: new RegExp(title) }).click();
  await visible(mirror, '카페');
  await idle(mirror);
  await edit(editor, '18:00');
  await edit(owner, '20:00');
  await save(owner);
  await visible(owner, '1일차 · 20:00');
  // Pause the first response while a second tab with the same account polls.
  const sent = editor.waitForRequest(request =>
    request.url() === origin + '/rpc' && request.postDataJSON().action === 'write'
  );
  let resume;
  const held = new Promise(resolve => { resume = resolve; });
  const hold = async route => {
    if (route.request().postDataJSON().action === 'write') {
      await held;
    }
    await route.continue();
  };
  await editor.route(origin + '/rpc', hold);
  await editor.locator('form').getByRole('button', { name: '저장', exact: true }).click();
  try {
    await sent;
    await refresh(mirror);
  } finally {
    resume();
  }
  await idle(editor);
  await idle(mirror);
  await editor.unroute(origin + '/rpc', hold);
  await mirror.close();
  assert.equal(writes.length, 1, 'tabs must not both send the same intent');
  console.log('PASS two tabs sharing one account issue one request');
  const conflict = '다른 참여자가 이 항목을 바꿨어요';
  await visible(editor, conflict);
  // Exercise two polls and a remount. Neither may re-send a rejected edit.
  await refresh(editor);
  await refresh(editor);
  await reopen();
  await visible(editor, conflict);
  assert.equal(writes.length, 1);
  await click(editor, '내 변경 취소');
  await visible(editor, '1일차 · 20:00');
  console.log('PASS one rejected write remains paused across refresh and reopen');

  await click(editor, '내 메모');
  await click(editor, '내 메모 추가');
  await label(editor, '내용').fill('동행자 전용');
  await save(editor);
  await visible(editor, '동행자 전용');
  await click(owner, '내 메모');
  await refresh(owner);
  assert.equal(await owner.getByText('동행자 전용').count(), 0);
  console.log('PASS private notes are not visible to the owner');

  await click(editor, '일정');
  await click(owner, '일정');
  await editor.context().setOffline(true);
  await edit(editor, '21:00');
  await save(editor);
  await owner.locator('summary').click();
  await owner.getByLabel(/동행자/).selectOption('viewer');
  await idle(owner);
  assert.equal(await owner.getByLabel(/동행자/).inputValue(), 'viewer');
  await editor.context().setOffline(false);
  await visible(editor, '편집 권한이 없습니다');
  const count = writes.length;
  await owner.getByLabel(/동행자/).selectOption('editor');
  await idle(owner);
  assert.equal(await owner.getByLabel(/동행자/).inputValue(), 'editor');
  await refresh(editor);
  await visible(editor, '다시 보내기');
  await reopen();
  await visible(editor, '다시 보내기');
  await visible(editor, '1일차 · 20:00');
  assert.equal(writes.length, count);
  await click(editor, '다시 보내기');
  await idle(editor);
  await visible(editor, '1일차 · 21:00');
  await refresh(owner);
  await visible(owner, '1일차 · 21:00');
  assert.equal(writes.length, count + 1);
  assert.equal(writes.at(-1), writes.at(-2));
  assert.deepEqual(errors, []);
  console.log('PASS permission recovery requires approval and reuses the original write');

  await click(editor, '내 지출');
  await click(editor, '내 지출 추가');
  await label(editor, '내용').fill('개인 입장료');
  await label(editor, '금액').fill('17000');
  await save(editor);
  await visible(editor, '개인 입장료');
  await click(owner, '공동 여행 삭제');
  await button(owner, '공동 여행 만들기').waitFor();
  await refresh(editor);
  await editor.getByText(/목록에서 ‘내 기록’/).waitFor();
  await click(editor, '목록');
  await editor.getByRole('button', { name: /내 기록 · 국내 공동 여행/ }).click();
  await editor.getByText(/보관된 개인 기록은/).waitFor();
  await click(editor, '내 메모');
  await visible(editor, '동행자 전용');
  await click(editor, '내 지출');
  await visible(editor, '개인 입장료');
  await visible(editor, '17000 KRW');
  assert.equal(await owner.getByText(/내 기록 · 국내 공동 여행/).count(), 0);
  assert.deepEqual(errors, []);
  console.log('PASS team deletion keeps the other member’s note and expense accessible only to that author');
} finally {
  await browser?.close();
  if (preview.exitCode === null) preview.kill('SIGTERM');
  await closed;
}
