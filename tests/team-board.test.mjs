import test from 'node:test';
import assert from 'node:assert/strict';
import { teamSeed, teamQueue, teamChange, teamRows, teamListWith } from '../src/teamBoard.js';

const place = { id: 'p', revision: 3, kind: 'place', data: { name: '카페', day: 1, time: '14:00' } };
const storage = () => {
  const values = new Map();
  return {
    get length() {
      return values.size;
    },
    key: (i) => [...values.keys()][i],
    setItem: (k, v) => values.set(k, v),
    getItem: (k) => values.get(k),
    removeItem: (k) => values.delete(k),
  };
};
test('seeding a team shares only public schedule details and refuses device-only sources', () => {
  const trip = {
    name: '오사카',
    expenses: [{ amount: 100 }],
    itinerary: [{ items: [{ name: '호텔', loc: '역', time: '16:00', memo: '비밀', reservation: '비밀' }] }],
  };
  const seed = teamSeed(trip);
  assert.deepEqual(seed.items[0].data, { name: '호텔', day: 1, time: '16:00', loc: '역' });
  assert.equal(seed.items.length, 1);
  assert.equal(seed.expenses, undefined);
  assert.throws(() => teamSeed({ ...trip, localOnly: true }));
});
test('offline edits survive reopen, account changes and retries without changing operation ID', async () => {
  const db = storage(),
    q = teamQueue(db, 'a', 'trip');
  const first = teamChange(place, { ...place.data, time: '15:00' });
  q.add(first);
  assert.equal(teamQueue(db, 'b', 'trip').all().length, 0);
  assert.equal(teamQueue(db, 'a', 'other').all().length, 0);
  await assert.rejects(
    q.flush(async () => {
      throw Error('offline');
    }),
  );
  const next = teamQueue(db, 'a', 'trip');
  assert.deepEqual(next.all(), [first]);
  const seen = [];
  await next.flush(async (x) => {
    seen.push(x.operation);
    return { status: 'ok' };
  });
  assert.deepEqual(seen, [first.operation]);
  assert.deepEqual(q.all(), []);
});
test('conflicts retain the draft, rebase only after choice, and allow unrelated saves', async () => {
  const q = teamQueue(storage(), 'a', 'trip');
  const edit = teamChange(place, { ...place.data, time: '16:00' });
  q.add(edit);
  q.add(teamChange({ ...place, id: 'two' }, place.data));
  const remote = { ...place, revision: 4, data: { ...place.data, time: '18:00' } };
  const [block] = await q.flush(async (x) =>
    x.item.id === 'p' ? { status: 'conflict', current: remote } : { status: 'ok' },
  );
  assert.deepEqual(q.all(), [{ ...edit, rejection: { status: 'conflict', current: remote } }]);
  q.resolve(block, true);
  assert.equal(q.all()[0].revision, 4);
  assert.equal(q.all()[0].item.data.time, '16:00');
  assert.notEqual(q.all()[0].operation, edit.operation);
  const [deleted] = await q.flush(async () => ({ status: 'conflict', current: null }));
  q.resolve(deleted, false);
  assert.deepEqual(q.all(), []);
});
test('a lost permission does not auto-retry with new credentials or discard unsent input', async () => {
  const q = teamQueue(storage(), 'a', 'trip');
  q.add(teamChange(place, place.data));
  const [failure] = await q.flush(async () => ({ status: 'forbidden' }));
  assert.equal(failure.status, 'forbidden');
  assert.equal(q.all().length, 1);
});

test('render pending edits instantly without hiding a conflicting server change', () => {
  const base = { id: 'c', kind: 'check', revision: 1, data: { name: '여권', checked: false } };
  const edit = teamChange(base, { name: '여권', checked: true });
  const extra = teamChange({ ...base, id: 'new', revision: 0 }, { name: '보험' });
  const rows = teamRows([base], [edit, extra], []);
  assert.equal(rows[0].data.checked, true);
  assert.equal(rows[1].data.name, '보험');
  assert.equal(base.data.checked, false);
  assert.equal(teamRows([base], [edit], [{ intent: edit }])[0].data.checked, false);
  assert.equal(teamRows([base], [teamChange(base, base.data, true)], []).length, 0);
});

test('a permission denial survives reopening and polling until this user approves sending again', async () => {
  const db = storage();
  const q = teamQueue(db, 'a', 'trip');
  const original = teamChange(place, { ...place.data, time: '20:00' });
  q.add(original);
  await q.flush(async () => ({ status: 'forbidden' }));
  const reopened = teamQueue(db, 'a', 'trip');
  const sent = [];
  const record = async (request) => {
    sent.push(request);
    return { status: 'ok' };
  };
  reopened.add(teamChange({ ...place, id: 'other' }, place.data));
  await reopened.flush(record);
  const [blocked] = await reopened.flush(record);
  assert.deepEqual(
    sent.map((x) => x.item.id),
    ['other'],
  );
  assert.equal(blocked.status, 'forbidden');
  assert.equal(teamRows([place], reopened.all(), [])[0].data.time, '14:00');
  reopened.approve(blocked.intent);
  await reopened.flush(record);
  assert.deepEqual(sent[1], original);
  assert.deepEqual(reopened.all(), []);
});
test('a cancelled denied delete cannot reappear from a second tab', async () => {
  const db = storage();
  const q = teamQueue(db, 'a', 'trip');
  q.add(teamChange(place, place.data, true));
  const [blocked] = await q.flush(async () => ({ status: 'forbidden' }));
  teamQueue(db, 'a', 'trip').resolve(blocked, false);
  q.approve(blocked.intent);
  assert.deepEqual(q.all(), []);
});
test('approval keeps the old revision so later edits still need conflict resolution', async () => {
  const q = teamQueue(storage(), 'a', 'trip');
  q.add(teamChange(place, place.data, true));
  const [denied] = await q.flush(async () => ({ status: 'forbidden' }));
  q.approve(denied.intent);
  const [conflict] = await q.flush(async (x) =>
    x.revision === 3 ? { status: 'conflict', current: { ...place, revision: 4 } } : { status: 'ok' },
  );
  assert.equal(conflict.status, 'conflict');
  assert.equal(conflict.intent.remove, true);
  assert.equal(conflict.current.revision, 4);
});

test('join with only an ID, update from the first open and keep existing entries', () => {
  const local = [{ id: 'old', name: '기존', role: 'owner' }];
  const saved = teamListWith(local, { id: 'new' });
  assert.deepEqual(
    saved.map((t) => t.id),
    ['new', 'old'],
  );
  const full = teamListWith(saved, { id: 'new', name: '오사카', role: 'editor', items: [place] });
  assert.deepEqual(full, [{ id: 'new', name: '오사카', role: 'editor' }, ...local]);
  assert.deepEqual(teamListWith(full, { id: 'new' }), full);
});

test('a held conflict survives reopening without sending again, while an unrelated edit goes through', async () => {
  const db = storage();
  const first = teamQueue(db, 'a', 'trip');
  const mine = teamChange(place, { ...place.data, time: '16:00' });
  first.add(mine);
  const remote = { ...place, revision: 4 };
  await first.flush(async () => ({status:'conflict',current:remote}));
  const second = teamQueue(db, 'a', 'trip');
  second.add(teamChange({ ...place, id: 'other' }, place.data));
  const sent = [];
  const send = async (x) => { sent.push(x.item.id); return { status: 'ok' }; };
  await second.flush(send);
  const [blocked] = await second.flush(send);
  assert.deepEqual(sent, ['other']);
  assert.equal(blocked.status, 'conflict');
  assert.deepEqual(blocked.current, remote);
  assert.deepEqual(teamRows([remote], second.all(), []), [remote]);
  second.resolve(blocked, true);
  const [next] = second.all();
  assert.equal(next.revision, 4);
  assert.ok(!next.rejection);
  await second.flush(send);
  assert.deepEqual(sent, ['other', 'p']);
});

test('a remote deletion or invalid payload stays blocked until a decision, even after reload', async () => {
  for (const result of [{status:'conflict',current:null}, {status:'invalid'}]) {
    const db = storage();
    const q = teamQueue(db, 'a', 'trip');
    q.add(teamChange(place, place.data));
    await q.flush(async () => result);
    const reopened = teamQueue(db, 'a', 'trip');
    const [issue] = await reopened.flush(() => assert.fail('automatic resend'));
    assert.equal(issue.status, result.status);
    reopened.resolve(issue, false);
    assert.deepEqual(q.all(), []);
  }
});
