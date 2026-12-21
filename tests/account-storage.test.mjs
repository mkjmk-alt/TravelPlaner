import test from 'node:test';
import assert from 'node:assert/strict';
import { initializeGuestStorage, storageKeys, clearAccountStorage, guestImportSource } from '../src/sync/accountStorage.js';
import { SYNC_CHECKPOINT_PREFIX, SYNC_MIGRATION_COMPLETED_PREFIX, LEGACY_TRIPS_KEY } from '../src/sync/localSyncStorage.js';

function storage() {
  const items = new Map();
  return {
    get length() { return items.size; },
    key: i => [...items.keys()][i],
    getItem: key => items.get(key) ?? null,
    setItem: (key, value) => items.set(key, value),
    removeItem: key => items.delete(key)
  };
}

const oldTrips = 'travelplaner_sync_v2_local_trips';
const oldPlaces = 'travelplaner_sync_v2_local_saved_places';
const guest = storageKeys(null);
const a = storageKeys('A');
const b = storageKeys('B');

test('keeps an existing guest itinerary, places and guest edits after upgrading', () => {
  const db = storage();
  db.setItem(oldTrips, '[{"id":1}]');
  db.setItem(oldPlaces, '[{"id":2}]');
  initializeGuestStorage(db);
  assert.equal(db.getItem(guest.trips), '[{"id":1}]');
  assert.equal(db.getItem(guest.places), '[{"id":2}]');
  db.setItem(guest.trips, '[]');
  initializeGuestStorage(db);
  assert.equal(db.getItem(guest.trips), '[]');
  assert.equal(db.getItem(a.trips), null);
});

test('quarantines unscoped data on devices with prior account use even after deletion and reload', async () => {
  for (const key of [SYNC_CHECKPOINT_PREFIX+'A', SYNC_MIGRATION_COMPLETED_PREFIX+'A', 'sb-project-auth-token']) {
    const db = storage();
    db.setItem(key, '{}');
    for (const name of [oldTrips, oldPlaces, LEGACY_TRIPS_KEY]) db.setItem(name, '[{"id":"private"}]');
    initializeGuestStorage(db);
    clearAccountStorage(db, 'A');
    db.removeItem(key);
    initializeGuestStorage(db);
    for (const name of [guest.trips,guest.places,b.trips,b.places]) assert.equal(db.getItem(name), null);
    assert.equal(db.getItem(oldTrips), '[{"id":"private"}]');
    assert.deepEqual((await guestImportSource(db)).trips, []);
  }
});

test('a failed upgrade never marks old device records safe to expose later', () => {
  const db = storage();
  db.setItem(oldTrips, '[{"id":1}]');
  db.setItem(SYNC_CHECKPOINT_PREFIX+'A', '{}');
  db.setItem = () => { throw new Error('full'); };
  assert.throws(() => initializeGuestStorage(db));
  assert.equal(db.getItem(guest.trips), null);
});

test('guest review only offers guest records and does not repeat until guest data changes', async () => {
  const db = storage();
  db.setItem(a.trips, '[{"id":"account"}]');
  db.setItem(guest.trips, '[{"id":"guest"}]');
  const source = await guestImportSource(db);
  assert.deepEqual(source.trips, [{id:'guest'}]);
  assert.deepEqual((await guestImportSource(db, source.fingerprint)).trips, []);
  db.setItem(guest.places, '[{"id":"new"}]');
  assert.deepEqual((await guestImportSource(db, source.fingerprint)).places, [{id:'new'}]);
});

test('deletion removes only the correct account, including history, team data and receipts', () => {
  const db = storage();
  const retained = [guest.trips,guest.places,b.trips,b.places,'tripplot.team.cache.AB.1','tripplot.team.list.B','other'];
  const deleted = [a.trips,a.places,a.navigation,SYNC_CHECKPOINT_PREFIX+'A',SYNC_MIGRATION_COMPLETED_PREFIX+'A',
    'tripplot.team.list.A','tripplot.team.write.A.trip.pending','tripplot.team.cache.A.trip',
    'tripplot_backup_import_A_digest','travelplaner_sync_legacy_backup_v1_A_123'];
  for (const key of [...retained,...deleted]) db.setItem(key,'1');
  assert.throws(() => clearAccountStorage(db, null));
  clearAccountStorage(db, 'A');
  for (const key of retained) assert.equal(db.getItem(key), '1');
  for (const key of deleted) assert.equal(db.getItem(key), null, key);
});

test('recover device-only link state only for a matching account checkpoint and current cloud link', async () => {
  const { verifiedLegacyLinks } = await import('../src/sync/accountStorage.js');
  const { createSyncCheckpoint } = await import('../src/sync/localSyncStorage.js');
  const db = storage();
  const source = { id: 'trip', name: 'travel', sharedId: 'link', sharedManagementToken: 'device-only' };
  const record = { type: 'trip', recordID: 'trip', userID: 'A', revision: 5, payload: { id: 'trip', sharedId: 'link' } };
  const checkpoint = await createSyncCheckpoint('A', new Map([['trip:trip', { record, payload: source }]]));
  db.setItem(SYNC_CHECKPOINT_PREFIX + 'A', JSON.stringify(checkpoint));
  db.setItem(oldTrips, JSON.stringify([source]));
  initializeGuestStorage(db);
  const restore = (user = 'A', rows = [record]) => verifiedLegacyLinks(db, user, rows);
  assert.deepEqual(await restore(), [source]);
  assert.deepEqual(await restore('B'), []);
  assert.deepEqual(await restore('A', [{ ...record, deletedAt: 'yesterday' }]), []);
  assert.deepEqual(await restore('A', [{ ...record, payload: { sharedId: 'other' } }]), []);
  db.setItem(oldTrips, JSON.stringify([{ ...source, sharedDraft: { actor: 'B' } }]));
  assert.deepEqual(await restore(), []);
  db.setItem(oldTrips, JSON.stringify([{ ...source, name: 'different' }]));
  assert.deepEqual(await restore(), []);
  db.setItem(oldTrips, JSON.stringify([source]));
  db.setItem(a.trips, '[]');
  assert.deepEqual(await restore(), []);
});
