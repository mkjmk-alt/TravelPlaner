import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { MAX_BACKUP_BYTES, planTripRestore, readTripBackup } from '../src/tripBackupImport.js';

const base = { id: 'trip', name: '여행', itinerary: [{ day: 1, items: [] }] };
test('restores day and reserve places named only by their display name', async () => {
  const bytes = await readFile(new URL('../contracts/native/fixtures/display-name-backup.json', import.meta.url));
  const { data } = await readTripBackup(new Blob([bytes]));
  for (const item of [data.itinerary[0].items[0], data.reserveItems[0]]) {
    assert.equal(item.name, '별칭');
    assert.equal(item.googlePlaceId, 'g');
    assert.deepEqual(item.extra, { nested: true });
  }
});
test('same backup opens original, edited import or requests explicit restoration after deletion', async () => {
  const file = new Blob([JSON.stringify({ ...base, sharedManagementToken: 'excluded', sharedId: 'excluded', sharedSourceTripID: 'original', shareMode: 'collaborative' })]);
  const { data, digest } = await readTripBackup(file);
  assert.deepEqual(data, base);
  assert.equal(digest.length, 64);
  assert.deepEqual(planTripRestore(data, digest, [], null), { kind: 'new', id: 'trip' });
  assert.deepEqual(planTripRestore(data, digest, [base], null), { kind: 'existing', id: 'trip' });
  const edited = { ...base, name: '편집' };
  assert.deepEqual(planTripRestore(data, digest, [edited], null), { kind: 'conflict' });
  assert.deepEqual(planTripRestore(data, digest, [edited], 'trip'), { kind: 'existing', id: 'trip' });
  assert.deepEqual(planTripRestore(data, digest, [], 'trip'), { kind: 'deleted' });
});
test('rejects oversized and malformed backups before any write', async () => {
  await assert.rejects(readTripBackup({ size: MAX_BACKUP_BYTES + 1 }), /20 MiB/);
  await assert.rejects(readTripBackup(new Blob([JSON.stringify({ ...base, expenses: {} })])), /목록/);
});
test('preserves legacy reference types and assigns the same missing item IDs as iOS', async () => {
  const backup = { ...base, id: 7, startDate: '2026-12-01', itinerary: [
    { day: '1일차', items: [{ name: '역' }, { id: 1, name: '공원' }] },
    { day: '2일차', items: [{ id: '1', name: '식당' }] }
  ] };
  const { digest, data } = await readTripBackup(new Blob([JSON.stringify(backup)]));
  assert.equal(data.id, '7');
  assert.equal(data.endDate, '2026-12-02');
  assert.equal(data.itinerary[0].items[0].id, 'import-' + digest + '-day-1-item-0');
  assert.equal(data.itinerary[1].day, 2);
  assert.equal(data.itinerary[0].items[1].id, 1);
  assert.equal(data.itinerary[1].items[0].id, '1');
  backup.reserveItems = [{ id: '1', name: '중복' }];
  await assert.rejects(readTripBackup(new Blob([JSON.stringify(backup)])), /중복/);
});

test('old joined backups are restored independently of the live link, even when sharedId was removed', async () => {
  const old = { ...base, id: 'shared-11111111-2222-4333-8444-555555555555', localOnly: true };
  const { data, digest } = await readTripBackup(new Blob([JSON.stringify(old)]));
  assert.equal(data.id, undefined);
  assert.equal(data.localOnly, undefined);
  assert.deepEqual(planTripRestore(data, digest, [old], null), { kind: 'new', id: 'import-' + digest });
});
