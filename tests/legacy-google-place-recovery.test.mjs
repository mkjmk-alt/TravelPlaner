import test from 'node:test';
import assert from 'node:assert/strict';
import * as sync from '../src/sync/localSyncStorage.js';
import { createSyncV2Repository } from '../src/sync/syncV2Repository.js';
import { hashLegacySnapshot } from '../src/sync/legacyUserStateImporter.js';

const favorites = value => ({ key: sync.LEGACY_SAVED_PLACES_KEY, value });
const reference = googlePlaceId => ({ googlePlaceId });
const preview = createSyncV2Repository({
  supabase: { from() {}, rpc() {} }, queueStore: { put() {}, list() {}, remove() {} }
}).previewLegacyRows;

test('startup with an old completed marker offers only formerly rejected references from both original snapshots', async () => {
  const cloudRows = [favorites([
    reference('cloud-only'), reference('same'), reference('removed'), reference('edited'),
    reference('already-under-uuid'), { id: 'formerly-declined', name: '유효했던 행' }, reference('declined-alias')
  ])];
  const deviceRows = [favorites([
    reference('device-only'), reference('same'), { googlePlaceId: 'declined-alias', placeId: 'declined-alias' },
    { loc: 'previously declined address' }, {}, reference('pending-delete')
  ])];
  const localRows = [favorites([{ id: 'saved-uuid', placeId: 'already-under-uuid', name: '현재 계정 이름' }])];
  const remoteRecords = [
    { type: 'savedPlace', recordID: 'removed', deletedAt: 'yesterday', payload: null },
    { type: 'savedPlace', recordID: 'edited', payload: { id: 'edited', name: '직접 수정' } },
    { type: 'savedPlace', recordID: 'saved-uuid', payload: localRows[0].value[0] }
  ];
  const fingerprint = await hashLegacySnapshot([...cloudRows, ...deviceRows]);
  const inputs = { userID: 'account', cloudRows, deviceRows, localRows, remoteRecords,
    pendingKeys: new Set(['savedPlace:pending-delete']), fingerprint };
  const before = await sync.prepareLegacyMigrationSources({ ...inputs, marker: { completed: true, legacyFingerprint: fingerprint } });
  const review = await preview('account', before.legacyRows, remoteRecords);
  assert.deepEqual(review.importable.map(record => record.recordID).sort(), ['cloud-only', 'device-only', 'same']);
  assert.deepEqual(review.conflicts, []);
  assert.deepEqual(review.invalidEntries, []);
  assert.deepEqual(before.localRows, localRows);
  // Choosing cloud only keeps the remote snapshot unchanged. Safe import adds the offered records.
  for (const remote of [remoteRecords, [...remoteRecords, ...review.importable]]) {
    const after = await sync.prepareLegacyMigrationSources({ ...inputs, remoteRecords: remote, marker: before.completionMarker });
    assert.deepEqual((await preview('account', after.legacyRows, remote)).records, []);
  }
  // Expanding another source cannot reoffer a reference the user declined.
  const changed = await sync.prepareLegacyMigrationSources({ ...inputs, fingerprint: 'changed',
    deviceRows: [favorites([...deviceRows[0].value, reference('new-device')])], marker: before.completionMarker });
  const changedReview = await preview('account', changed.legacyRows, remoteRecords);
  assert.deepEqual(changedReview.importable.map(record => record.recordID), ['new-device']);
});

test('a raw location reference in the active cache never bypasses review or overrides an edited record', async () => {
  const inputs = { userID: 'account', fingerprint: 'same', marker: { completed: true, legacyFingerprint: 'same' },
    cloudRows: [], deviceRows: [favorites([reference('deleted'), reference('edit')])],
    localRows: [favorites([reference('deleted'), reference('edit'), reference('new')])],
    remoteRecords: [{ type: 'savedPlace', recordID: 'deleted', deletedAt: 'yesterday', payload: null },
      { type: 'savedPlace', recordID: 'edit', payload: { id: 'edit', name: '내 이름' } }] };
  const result = await sync.prepareLegacyMigrationSources(inputs);
  assert.deepEqual(result.localRows, [favorites([])]);
  assert.deepEqual((await preview('account', result.legacyRows, inputs.remoteRecords)).importable.map(record => record.recordID), ['new']);
});
