import assert from 'node:assert/strict';
import { randomUUID as uuid } from 'node:crypto';
import { actors, startDatabase } from './team-postgres.mjs';

const [owner, editor, viewer, stranger] = actors;
const { call, sql, stop } = await startDatabase();
const row = (name) => ({ id: uuid(), kind: 'place', data: { day: 1, name, time: '11:00' } });
const repeat = Number(process.argv[2] || 3);
try {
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
    console.log('round', round + 1, 'passed');
  }
} finally {
  await stop();
}
