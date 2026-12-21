import assert from 'node:assert/strict';
import { randomUUID as uuid } from 'node:crypto';
import { actors, startDatabase } from './team-postgres.mjs';

const [owner, editor, viewer, stranger] = actors;
const { call, sql, stop } = await startDatabase();
const row = (name) => ({ id: uuid(), kind: 'place', data: { day: 1, name, time: '11:00' } });
const repeat = Number(process.argv[2] || 3);

// Simulate the auth admin deleting the owner's row, including its real FK cascades.
// A direct team deletion goes through the RPC in the repeated tests below.
async function checkAccountRemoval() {
  const id = uuid();
  const name = '여'.repeat(160);
  const request = (actor, action, extra = {}) => call(actor, action, { id, ...extra });
  assert.equal((await request(owner, 'create', { name, items: [row('공개 일정')] })).status, 'ok');
  for (const [account, role] of [[editor, 'editor'], [viewer, 'viewer']]) {
    const { code } = await request(owner, 'invite', { role });
    assert.equal((await call(account, 'join', { code })).status, 'ok');
  }
  const save = (actor, item, revision = 0, remove = false) =>
    request(actor, 'write', { operation: uuid(), item, revision, remove });
  const note = (name) => ({ id: uuid(), kind: 'note', data: { name } });
  const memo = note('열람자 개인 메모');
  const paid = { id: uuid(), kind: 'personal', data: { name: '열람자 지출', currency: 'USD', amount: '3.25' } };
  const discarded = note('지운 메모');
  const other = note('편집자 개인 메모');
  for (const [actor, item] of [
    [owner, note('탈퇴 계정의 메모')],
    [viewer, memo],
    [viewer, paid],
    [viewer, discarded],
    [editor, other],
  ]) {
    assert.equal((await save(actor, item)).status, 'ok');
  }
  assert.equal((await save(viewer, discarded, 1, true)).status, 'ok');
  const { code } = await request(owner, 'invite', { role: 'editor' });

  // There is no gap between preserving the entries and removing their old trip.
  const removeOwner = "delete from auth.users where id='" + owner + "'";
  await sql('begin; ' + removeOwner + '; rollback');
  assert.equal((await request(viewer, 'open')).items.length, 3);
  assert.equal((await call(viewer, 'list')).trips.length, 1);
  const latest = { ...memo, data: { name: '직전 수정' } };
  const [saveResult] = await Promise.all([save(viewer, latest, 1), sql(removeOwner)]);
  assert.ok(['ok', 'forbidden'].includes(saveResult.status));
  const expected = saveResult.status === 'ok' ? { ...latest, revision: 2 } : { ...memo, revision: 1 };
  assert.equal((await request(viewer, 'open')).status, 'forbidden');
  assert.equal((await call(stranger, 'join', { code })).status, 'invalid');
  assert.deepEqual((await call(stranger, 'list')).trips, []);
  assert.equal(await sql('select count(*) from public.team_entries'), '3');
  for (const [author, outsider, records] of [
    [viewer, editor, [expected, { ...paid, revision: 1 }]],
    [editor, viewer, [{ ...other, revision: 1 }]],
  ]) {
    const list = (await call(author, 'list')).trips;
    assert.equal(list.length, 1);
    const [trip] = list;
    assert.equal(trip.role, 'owner');
    assert.equal(trip.name, ('내 기록 · ' + name).slice(0, 160));
    const open = (actor) => call(actor, 'open', { id: trip.id });
    const restored = await open(author);
    assert.deepEqual(restored.items, records);
    assert.deepEqual(restored.members, [{ id: author, role: 'owner' }]);
    assert.equal(restored.undo, null);
    assert.equal((await open(outsider)).status, 'forbidden');
    assert.equal((await open(stranger)).status, 'forbidden');
    const invitation = await call(author, 'invite', { id: trip.id, role: 'editor' });
    assert.equal((await call(stranger, 'join', { code: invitation.code })).status, 'ok');
    assert.deepEqual((await open(stranger)).items, []);
  }
  // Removing the author must still erase that author's own private records.
  await sql("delete from auth.users where id='" + viewer + "'");
  assert.equal(await sql('select count(*) from public.team_entries'), '1');
  assert.equal((await call(editor, 'list')).trips.length, 1);
  console.log('PASS account removal preserves private records for their authors only');
}

try {
  const readiness = 'select public.tripplot_private_recovery_ready()';
  await assert.rejects(sql('set role anon; ' + readiness), /permission denied/);
  for (const role of ['authenticated', 'service_role']) {
    assert.equal(await sql('set role ' + role + '; ' + readiness), 't');
  }
  const disabled = 'begin; alter table public.team_trips disable trigger preserve_team_private; ';
  assert.equal(await sql(disabled + readiness + '; rollback'), 'f');
  await assert.rejects(sql("set role anon;select public.tripplot_team('list','{}')"), /permission denied/);
  await assert.rejects(sql('set role authenticated;select * from public.team_entries'), /permission denied/);
  await assert.rejects(sql("set role authenticated;select code from public.team_invites"), /permission denied/);
  assert.equal(await sql("select count(*) from pg_class where relnamespace='public'::regnamespace and relname like 'team_%' and relrowsecurity"), '6');
  for (let round = 0; round < repeat; round++) {
    const id = uuid(),
      a = row('오사카성'),
      b = row('카페');
    const request = (actor, action, extra = {}) => call(actor, action, { id, ...extra });
    const create = { name: '오사카', items: [a, b] };
    assert.equal((await request(owner, 'create', create)).status, 'ok');
    assert.equal((await request(owner, 'create', create)).status, 'ok');
    assert.equal((await call(owner, 'list')).trips.length, 1);
    assert.equal((await request(stranger, 'open')).status, 'forbidden');
    assert.equal((await request(stranger, 'open', { actor: owner })).status, 'forbidden');
    for (const [account, role] of [
      [editor, 'editor'],
      [viewer, 'viewer'],
    ]) {
      const cursor = (await request(owner, 'open')).cursor;
      const previous = await request(owner, 'invite', { role });
      const { code, expiresAt } = await request(owner, 'invite', { role });
      assert.ok(code);
      const status = (inviteCode, since = cursor) => request(owner, 'open', { since, inviteCode });
      assert.equal((await status(previous.code)).inviteActive, false);
      assert.ok(expiresAt > Date.now() && expiresAt <= Date.now() + 86400000);
      assert.deepEqual(await status(code), { status: 'unchanged', inviteActive: true });
      assert.equal((await call(account, 'join', { code })).id, id);
      assert.equal((await status(code)).inviteActive, false);
      assert.equal((await request(account, 'open', { inviteCode: code })).inviteActive, undefined);
      assert.equal((await call(stranger, 'join', { code })).status, 'invalid');
    }
    const open = (actor) => request(actor, 'open');
    const first = await open(owner);
    const check = (code) => request(owner, 'open', { since: first.cursor, inviteCode: code });
    const unused = await request(owner, 'invite', { role: 'viewer' });
    const cancelled = await request(owner, 'invite', { role: 'editor' });
    assert.equal((await check(unused.code)).inviteActive, true);
    await sql("update public.team_invites set expires_at = now() - interval '1 second' where access = 'viewer'");
    assert.equal((await check(unused.code)).inviteActive, false);
    assert.equal((await check(cancelled.code)).inviteActive, true);
    await request(owner, 'cancel');
    assert.equal((await check(cancelled.code)).inviteActive, false);
    assert.equal((await call(stranger, 'join', { code: unused.code })).status, 'invalid');
    assert.equal(first.items.length, 2);
    assert.equal(first.members.length, 3);
    assert.equal((await request(editor, 'invite', { role: 'editor' })).status, 'forbidden');
    assert.equal((await request(editor, 'delete')).status, 'forbidden');
    assert.equal((await request(editor, 'role', { member: viewer, role: 'editor' })).status, 'forbidden');
    const edit = (item, name, revision = 1) => ({
      operation: uuid(),
      item: { ...item, data: { ...item.data, name } },
      revision,
    });
    const write = (actor, body) => request(actor, 'write', body);
    assert.equal((await write(viewer, edit(a, '실패'))).status, 'forbidden');
    const mine = edit({ ...row('일기'), kind: 'note' }, '비공개', 0);
    assert.equal((await write(viewer, mine)).status, 'ok');
    assert.equal((await open(owner)).items.length, 2);
    assert.equal((await open(viewer)).items.length, 3);
    assert.equal((await write(owner, edit(mine.item, '다른 사람'))).status, 'forbidden');
    const pair = await Promise.all([write(owner, edit(a, '성')), write(editor, edit(b, '커피'))]);
    assert.deepEqual(
      pair.map((x) => x.status),
      ['ok', 'ok'],
    );
    assert.deepEqual((await open(owner)).items.map((x) => x.data.name).sort(), ['성', '커피']);
    const both = await Promise.all([write(owner, edit(a, '성 1', 2)), write(editor, edit(a, '성 2', 2))]);
    assert.deepEqual(both.map((x) => x.status).sort(), ['conflict', 'ok']);
    const collision = both.find((x) => x.status === 'conflict');
    assert.equal(collision.current.revision, 3);
    assert.equal((await open(owner)).items.find((x) => x.id === a.id).data.name, collision.current.data.name);
    const op = edit(b, '맛집', 2);
    const retries = await Promise.all(Array.from({ length: 5 }, () => write(editor, op)));
    assert.ok(retries.every((x) => x.status === 'ok'));
    assert.equal((await open(owner)).items.find((x) => x.id === b.id).revision, 3);
    assert.equal((await write(editor, { ...op, item: a })).status, 'invalid');
    const removed = { ...edit(b, '맛집', 3), remove: true };
    assert.equal((await write(editor, removed)).status, 'ok');
    assert.equal((await write(owner, edit(b, '예전 값', 3))).status, 'conflict');
    assert.equal((await open(owner)).items.length, 1);
    const undo = (await open(editor)).undo;
    assert.equal(undo.operation, removed.operation);
    assert.equal((await request(owner, 'undo', { operation: undo.operation })).status, 'invalid');
    assert.equal((await request(editor, 'undo', { operation: undo.operation })).status, 'ok');
    assert.equal((await request(editor, 'undo', { operation: undo.operation })).status, 'invalid');
    assert.equal((await open(editor)).items.find((x) => x.id === b.id).data.name, '맛집');
    assert.equal((await open(owner)).items.find((x) => x.id === b.id).revision, 5);
    const last = edit(b, '식당', 5);
    await write(owner, last);
    await write(editor, edit(b, '음식점', 6));
    assert.equal((await request(owner, 'undo', { operation: last.operation })).status, 'conflict');
    assert.equal((await open(owner)).items.find((x) => x.id === b.id).data.name, '음식점');
    const current = await open(editor);
    assert.equal((await request(editor, 'open', { since: current.cursor })).status, 'unchanged');
    assert.equal((await request(owner, 'role', { member: editor, role: 'viewer' })).status, 'ok');
    assert.equal((await request(editor, 'open', { since: current.cursor })).role, 'viewer');
    assert.equal((await write(editor, edit(a, '오프라인 편집', 3))).status, 'forbidden');
    assert.equal((await request(owner, 'role', { member: editor, role: 'remove' })).status, 'ok');
    assert.equal((await open(editor)).status, 'forbidden');
    assert.equal((await request(owner, 'delete')).status, 'ok');
    assert.equal((await open(viewer)).status, 'forbidden');
    const { trips } = await call(viewer, 'list');
    assert.equal(trips.length, 1, 'Deleting a trip should preserve the viewer’s private note');
    assert.equal(trips[0].name, '내 기록 · 오사카');
    const recovery = { id: trips[0].id };
    assert.deepEqual((await call(viewer, 'open', recovery)).items, [{ ...mine.item, revision: 1 }]);
    assert.equal((await call(owner, 'open', recovery)).status, 'forbidden');
    assert.equal((await call(viewer, 'delete', recovery)).status, 'ok');
    assert.deepEqual((await call(viewer, 'list')).trips, []);
    console.log('round', round + 1, 'passed');
  }
  await checkAccountRemoval();
} finally {
  await stop();
}
