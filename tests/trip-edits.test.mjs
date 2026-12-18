import assert from 'node:assert/strict';
import test from 'node:test';
import * as edits from '../src/sync/tripEdits.js';
import { publicSchedule } from '../src/sharedSchedule.js';

const trip = { id: 'a', name: '제주', itinerary: [{ day: 1, items: [] }], expenses: [] };
const busan = { ...trip, id: 'b', name: '부산' };
const link = { ...trip, sharedId: 'link', sharedManagementToken: 'not public' };
const edit = { ...link, name: '수정' };
const merge = (...args) => edits.mergeTripEdits(...args);
const withDraft = () => merge([link], [edit], [link], 'alice').trips[0];
const reply = (data, updated_at = '2026-12-01T00:00:00Z') => ({ id: 'link', trip_data: publicSchedule(data), updated_at });

test('a stale tab changes only the trip it edited, preserving additions, removals and ordering', () => {
  const third = { ...trip, id: 'c', name: '인천' };
  const latest = [third, { ...trip, name: '제주 수정' }, busan];
  const proposed = [trip, { ...busan, name: '부산 수정' }];
  const result = merge([trip, busan], proposed, latest);
  assert.deepEqual(result.trips.map(t => t.name), ['인천', '제주 수정', '부산 수정']);
  assert.deepEqual(merge([trip, busan], proposed, [busan]).trips.map(t => t.id), ['b']);
  assert.deepEqual(merge([trip, busan], [busan, trip], latest).trips.map(t => t.id), ['c', 'b', 'a']);
  assert.equal(merge([trip, busan], [busan], latest).conflicts, 1);
});

test('same trip changes merge separate fields and keep a private copy for conflicting edits', () => {
  const latest = { ...link, name: '기존 수정' };
  const personal = { ...link, expenses: [1] };
  const both = merge([link], [personal], [latest]);
  assert.equal(both.trips[0].name, latest.name);
  assert.deepEqual(both.trips[0].expenses, [1]);
  assert.equal(both.trips[0].sharedDraft, undefined);
  const conflict = merge([link], [edit], [latest]);
  assert.equal(conflict.conflicts, 1);
  assert.equal(conflict.trips.length, 2);
  const copy = conflict.trips.find(t => t.id !== link.id);
  assert.ok(copy.name.includes('수정'));
  assert.equal(copy.sharedId, undefined);
  assert.equal(copy.sharedManagementToken, undefined);
  assert.equal(conflict.trips.find(t => t.id === link.id).name, latest.name);
});

test('offline edits retain the earliest base on disk and send just the latest public schedule', async () => {
  const first = withDraft();
  const last = merge([first], [{ ...first, name: '마지막' }], [first], 'alice').trips[0];
  const saved = JSON.parse(JSON.stringify(last));
  assert.equal(saved.sharedDraft.base.name, link.name);
  assert.equal(saved.sharedDraft.actor, 'alice');
  const seen = [];
  const result = await edits.exchangeSchedule(saved, async ({ method = 'GET', tripData, expectedUpdatedAt }) => {
    seen.push(method);
    if (method === 'GET') return reply(link);
    assert.equal(expectedUpdatedAt, reply(link).updated_at);
    assert.equal(tripData.name, '마지막');
    assert.equal(tripData.sharedDraft, undefined);
    assert.equal(tripData.sharedManagementToken, undefined);
    return reply(last);
  });
  const done = edits.finishExchange(saved, saved, result);
  assert.deepEqual(seen, ['GET','PATCH']);
  assert.equal(done.sharedDraft, undefined);
  assert.equal(done.name, '마지막');
  assert.equal(done.sharedManagementToken, link.sharedManagementToken);
});

test('an unavailable server retains the draft and a lost success response does not repeat the write', async () => {
  const pending = withDraft();
  const result = await edits.exchangeSchedule(pending, async () => { throw Object.assign(Error('일시 오류'), {status: 503}); });
  const failed = edits.finishExchange(pending, pending, result);
  assert.equal(failed.name, edit.name);
  assert.ok(failed.sharedDraft.error);
  const acknowledged = await edits.exchangeSchedule(failed, async ({ method }) => {
    assert.notEqual(method, 'PATCH');
    return reply(edit);
  });
  assert.equal(edits.finishExchange(failed, failed, acknowledged).sharedDraft, undefined);
});

test('a 409 keeps both changes until an explicit choice, with a new conflict check on retry', async () => {
  const pending = withDraft();
  const remote = { ...link, name: '서버 변경' };
  let count = 0;
  const result = await edits.exchangeSchedule(pending, async ({ method }) => {
    if (method === 'PATCH') throw Object.assign(Error('동시 수정'), {status:409});
    return reply(count++ ? remote : link);
  });
  const held = edits.finishExchange(pending, pending, result);
  assert.equal(held.name, edit.name);
  assert.equal(held.sharedDraft.conflict.name, remote.name);
  await edits.exchangeSchedule(held, () => assert.fail('a decision is required'));
  const theirs = edits.resolveShare(held, 'server');
  assert.equal(theirs.name, remote.name);
  assert.equal(theirs.sharedDraft, undefined);
  const mine = edits.resolveShare(held, 'mine');
  const changed = await edits.exchangeSchedule(mine, async ({ method }) => {
    assert.notEqual(method, 'PATCH');
    return reply({ ...link, name: '더 최신' });
  });
  assert.equal(edits.finishExchange(mine, mine, changed).sharedDraft.conflict.name, '더 최신');
});

test('a slow acknowledgement cannot discard newer edits or revive an unshared trip', async () => {
  const sent = withDraft();
  const result = await edits.exchangeSchedule(sent, async () => reply(sent));
  const next = merge([sent], [{ ...sent, name: '다음' }], [sent], 'alice').trips[0];
  const preserved = edits.finishExchange(next, sent, result);
  assert.equal(preserved.sharedDraft.base.name, sent.name);
  assert.equal(preserved.name, '다음');
  assert.equal(edits.finishExchange(trip, sent, result), trip);
  const staleRead = await edits.exchangeSchedule(link, async () => reply({ ...link, name: '과거' }));
  assert.equal(edits.finishExchange(sent, link, staleRead), sent);
});

test('a failed or stale local save revokes only the newly issued link and does not publish it', async () => {
  const requests = [];
  const receipt = { id: 'new-link', management_token: 'generated' };
  const request = async command => { requests.push(command); return receipt; };
  for (const stored of [[], [{ ...trip, name: '다른 탭' }], [link]]) {
    requests.length = 0;
    await assert.rejects(() => edits.publishLink(trip, request, data => edits.attachLink(stored, trip, data)),
      /다른 탭/);
    assert.deepEqual(requests.map(r => r.method), ['POST', 'DELETE']);
    assert.equal(requests[1].id, receipt.id);
    assert.equal(requests[1].managementToken, receipt.management_token);
  }
  requests.length = 0;
  await assert.rejects(() => edits.publishLink(trip, request, () => { throw Error('저장 공간'); }), /저장 공간/);
  assert.equal(requests.at(-1).method, 'DELETE');
  requests.length = 0;
  const edited = { ...trip, expenses: [{ amount: 1 }] };
  let saved;
  const data = await edits.publishLink(edited, request, result => {
    saved = edits.attachLink([busan, edited], trip, result);
  });
  assert.equal(data.id, 'new-link');
  assert.deepEqual(requests.map(r => r.method), ['POST']);
  assert.equal(requests[0].tripData.expenses, undefined);
  assert.equal(requests[0].tripData.shareMode, 'collaborative');
  assert.equal(saved[1].sharedManagementToken, receipt.management_token);
  assert.equal(saved[1].expenses.length, 1);
  assert.equal(saved[0], busan);
});

test('a revoked link leaves a local copy that can be detached without losing the pending changes', async () => {
  const draft = withDraft();
  const error = Object.assign(Error('공유 일정을 찾을 수 없습니다.'), { status: 404 });
  const response = await edits.exchangeSchedule(draft, () => { throw error; });
  const held = edits.finishExchange(draft, draft, response);
  assert.equal(held.sharedDraft.blocked, true);
  await edits.exchangeSchedule(held, () => assert.fail('blocked writes need an explicit choice'));
  const recovered = edits.resolveShare(held, 'detach');
  assert.equal(recovered.sharedId, undefined);
  assert.equal(recovered.sharedManagementToken, undefined);
  assert.equal(recovered.sharedDraft, undefined);
  assert.equal(recovered.name, edit.name);
});

test('missing replies and failed authorization cannot turn into a successful write', async () => {
  const pending = withDraft();
  for (const status of [401, 403, 404, 413]) {
    const result = await edits.exchangeSchedule(pending, () => { throw Object.assign(Error('실패'), { status }); });
    const held = edits.finishExchange(pending, pending, result);
    assert.ok(held.sharedDraft.blocked);
    assert.equal(held.name, edit.name);
  }
});

test('account refresh keeps the pending schedule and newer private records from the same account', () => {
  const local = withDraft();
  const synced = { ...edit, expenses: [{ amount: 42 }], journalEntries: [{ body: '앱에서 쓴 일기' }] };
  delete synced.sharedManagementToken;
  const next = edits.restoreLinkMetadata(synced, local, 'alice');
  assert.equal(next.sharedDraft.version, local.sharedDraft.version);
  assert.equal(next.sharedManagementToken, local.sharedManagementToken);
  assert.deepEqual(next.expenses, synced.expenses);
  assert.deepEqual(next.journalEntries, synced.journalEntries);
  assert.equal(next.name, edit.name);
});

test('management credentials never move to another link and foreign drafts cannot publish as the signed-in user', () => {
  const own = withDraft();
  const synced = { ...trip, sharedId: link.sharedId, sharedDraft: { actor: 'bob' }, sharedManagementToken: 'bad' };
  for (const restored of [
    edits.restoreLinkMetadata(synced, own, 'bob'),
    edits.restoreLinkMetadata({ ...synced, sharedId: 'other' }, own, 'alice'),
    edits.restoreLinkMetadata(synced, null, 'alice')
  ]) {
    assert.equal(restored.sharedDraft, undefined);
    assert.equal(restored.sharedManagementToken, undefined);
  }
});

test('an imported guest edit waits for the signed-in user before publishing to the same link', async () => {
  const pending = merge([link], [edit], [link]).trips[0];
  const restored = edits.restoreLinkMetadata({ ...edit }, pending, 'alice');
  assert.equal(restored.sharedDraft.actor, 'alice');
  assert.equal(restored.sharedDraft.blocked, true);
  await edits.exchangeSchedule(restored, () => assert.fail('guest retry needs confirmation'));
  const ready = edits.resolveShare(restored, 'retry');
  assert.equal(ready.sharedDraft.blocked, undefined);
  assert.equal(ready.sharedDraft.base.name, link.name);
});

test('unsharing tolerates a lost deletion response and never sends a stale login with a valid management token', async () => {
  const request = async command => {
    assert.equal(command.method, 'DELETE');
    assert.equal(command.id, link.sharedId);
    assert.equal(command.accessToken, '');
    assert.equal(command.managementToken, link.sharedManagementToken);
    throw Object.assign(Error('이미 삭제됨'), { status: 404 });
  };
  await edits.revokeLink(link, request, 'expired');
  await assert.rejects(() => edits.revokeLink({ ...link, sharedManagementToken: undefined }, async command => {
    assert.equal(command.accessToken, 'alice');
    throw Object.assign(Error('권한 없음'), { status: 403 });
  }, 'alice'), /권한 없음/);
});

test('revoking a link preserves concurrent edits and cannot detach a replacement link', () => {
  const latest = withDraft();
  const [local] = edits.detachLink([latest], link);
  assert.equal(local.name, edit.name);
  assert.equal(local.sharedId, undefined);
  assert.equal(local.sharedDraft, undefined);
  const replacement = { ...link, sharedId: 'new' };
  assert.equal(edits.detachLink([replacement], link)[0], replacement);
  assert.deepEqual(edits.detachLink([], link), []);
  assert.equal(edits.canRemoveTrip([latest], link), false);
  assert.equal(edits.canRemoveTrip([link], link), true);
});

test('an older editor cannot publish to a link created in another tab without seeing it', () => {
  const replacement = { ...link, sharedId: 'another-link', sharedManagementToken: 'new token' };
  for (const previous of [trip, link]) {
    const oldEdit = { ...previous, name: '내가 편집한 일정' };
    const result = merge([previous], [oldEdit], [replacement]);
    assert.equal(result.conflicts, 1);
    const [copy, shared] = result.trips;
    assert.ok(copy.name.includes(oldEdit.name));
    assert.equal(copy.sharedId, undefined);
    assert.equal(copy.sharedManagementToken, undefined);
    assert.equal(copy.sharedDraft, undefined);
    assert.deepEqual(shared, replacement);
  }
  const personal = merge([link], [{ ...link, expenses: [42] }], [replacement]);
  assert.deepEqual(personal.trips, [{ ...replacement, expenses: [42] }]);
  const revoked = merge([link], [edit], [trip]);
  assert.deepEqual(revoked.trips, [{ ...trip, name: edit.name }]);
});

test('removing a shared stop protects its private memo or attachment without treating a move as deletion', () => {
  const next = { ...trip, itinerary: [{ day: 1, items: [] }] };
  for (const place of [
    { id: 1, name: '호텔', memo: '나만의 메모' }, { id: 1, name: '호텔', reservationNumber: 'only me' },
    { id: 1, name: '호텔', reservationUrl: 'my file' }, { id: 1, name: '호텔' }
  ]) {
    const original = { ...link, itinerary: [{ day: 1, items: [place] }] };
    const files = place.memo || place.reservationNumber || place.reservationUrl ? new Set() : new Set([1]);
    const local = { actor: 'alice', reservationOwners: files };
    const held = edits.finishExchange(original, original, { incoming: next }, local);
    assert.equal(held.sharedDraft?.protectsPrivate, true);
    assert.equal(held.sharedDraft.actor, 'alice');
    assert.deepEqual(held.itinerary[0].items, [place]);
    assert.deepEqual(held.sharedDraft.conflict.itinerary[0].items, []);
    const moved = edits.finishExchange(original, original,
      { incoming: { ...next, reserveItems: [{ id: 1, name: '호텔' }] } }, local);
    assert.equal(moved.sharedDraft, undefined);
    assert.deepEqual(moved.reserveItems, [place]);
  }
  const plain = { ...link, itinerary: [{ day: 1, items: [{ id: 1, name: '호텔', memo: '' }] }] };
  const accepted = edits.finishExchange(plain, plain, { incoming: next });
  assert.deepEqual(accepted.itinerary[0].items, []);
  assert.equal(accepted.sharedDraft, undefined);
});
