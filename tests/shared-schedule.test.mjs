import assert from 'node:assert/strict';
import test from 'node:test';
import * as sharing from '../src/sharedSchedule.js';
import { getPrivateCloudTrip, portableTrip } from '../src/portableMedia.js';
import { removeShareMetadata } from '../src/tripWorkflow.js';
import { comparableSyncPayload } from '../src/sync/localSyncStorage.js';
import { convertLegacyUserStateRows } from '../src/sync/legacyUserStateImporter.js';

const owner = {
  id: 'local', sharedId: 'link', sharedManagementToken: 'secret', name: '여행',
  expenses: [{ amount: 200 }], travelDetails: { flightNumber: 'KE100' },
  journalEntries: [{ body: '개인 일기' }],
  itinerary: [{ day: 1, items: [{ id: 'a', name: '한강', time: '19:00', memo: '개인 메모' }] }],
  reserveItems: []
};

test('public snapshots retain schedule order without sending private fields or local state', () => {
  assert.equal(typeof sharing.scheduleForLink, 'function');
  const shared = sharing.scheduleForLink({ ...owner, id: 'shared-link', sharedSourceTripID: 'source' });
  assert.deepEqual(shared, {
    id: 'source', name: '여행', itinerary: [{ day: 1, items: [{ id: 'a', name: '한강', time: '19:00' }] }],
    reserveItems: []
  });
  assert.ok(sharing.sameSchedule(owner, { ...owner, expenses: [], journalEntries: [], updatedAt: 3 }));
});

test('polling a shared record preserves private fields, media and local IDs when a place moves', () => {
  const remote = {
    id: 'someone-else', name: '변경', itinerary: [{ day: 1, items: [] }],
    reserveItems: [{ id: 'a', name: '공원', memo: '다른 사람 메모' }],
    travelDetails: {}, expenses: [], journalEntries: [], sharedManagementToken: 'not ours'
  };
  assert.equal(typeof sharing.applySchedule, 'function');
  const merged = sharing.applySchedule(owner, remote);
  assert.equal(merged.id, owner.id);
  assert.equal(merged.sharedManagementToken, 'secret');
  assert.equal(merged.name, '변경');
  assert.deepEqual(merged.reserveItems[0], { id: 'a', name: '공원', memo: '개인 메모' });
  assert.deepEqual(merged.expenses, owner.expenses);
  assert.deepEqual(merged.journalEntries, owner.journalEntries);
  assert.deepEqual(merged.travelDetails, owner.travelDetails);
  assert.equal(owner.itinerary[0].items[0].time, '19:00');
});

test('pending link metadata never reaches account upload, migration, a duplicate, or an exported backup', () => {
  const draft = { ...owner, sharedDraft: { actor: 'alice', base: { name: 'local only' } } };
  const migration = convertLegacyUserStateRows('user', [{ key: 'world_pro_trips_v1', value: [draft] }]);
  for (const data of [
    comparableSyncPayload('trip', draft), getPrivateCloudTrip(draft), removeShareMetadata(draft),
    portableTrip(draft, []), migration.records[0]?.payload
  ]) {
    assert.ok(data);
    assert.equal(data.sharedDraft, undefined);
  }
  assert.equal(draft.sharedDraft.actor, 'alice');
});

test('old links without the original trip ID round-trip without exposing the link in an ID', () => {
  const raw = { name: '구형', itinerary: [{ day: 1, items: [] }] };
  const local = { ...raw, sharedId: 'code', id: 'shared-code', createdAt: 123 };
  assert.equal(sharing.scheduleForLink(local).id, undefined);
  assert.ok(sharing.sameSchedule(local, raw));
});

test('removed public fields disappear after one poll, leaving unrelated private details intact', () => {
  const existing = { ...owner, country: '한국', startDate: '2026-11-01', endDate: '2026-11-02', createdAt: 123 };
  const remote = { name: owner.name, itinerary: owner.itinerary };
  const merged = sharing.applySchedule(existing, remote);
  assert.ok(sharing.sameSchedule(merged, remote));
  assert.equal(merged.country, undefined);
  assert.equal(merged.startDate, undefined);
  assert.equal(merged.endDate, undefined);
  assert.equal(merged.id, owner.id);
  assert.equal(merged.createdAt, 123);
  assert.deepEqual(merged.journalEntries, existing.journalEntries);
  assert.equal(merged.itinerary[0].items[0].memo, '개인 메모');
});

test('publishing a detached or republished copy cannot expose the old link in its trip ID', () => {
  const oldID = 'shared-71587974-59bc-48c3-a3d0-5be1e5d60b67';
  const detached = removeShareMetadata({ ...owner, id: oldID });
  assert.equal(sharing.scheduleForLink(detached).id, undefined);
  assert.equal(sharing.publicSchedule(detached).id, undefined);
  assert.equal(sharing.scheduleForLink({ ...owner, sharedSourceTripID: oldID }).id, undefined);
  assert.equal(detached.id, oldID);
});
