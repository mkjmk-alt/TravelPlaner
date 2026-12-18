import test from 'node:test';
import assert from 'node:assert/strict';
import { groupTripsByStatus, isCollaborativeCopy, removeShareMetadata, tripDisplayTitle } from '../src/tripWorkflow.js';

test('trip groups show in-progress trips, upcoming departures, past trips and undated trips in order', () => {
  const trips = [
    { id: 'far', startDate: '2026-12-08' },
    { id: 'recent', startDate: '2026-11-20', endDate: '2026-11-25' },
    { id: 'invalid', startDate: '2026-02-30' },
    { id: 'near', startDate: '2026-11-28' },
    { id: 'ongoing', startDate: '2026-11-24', endDate: '2026-11-27' },
    { id: 'older', startDate: '2026-11-18' },
    { id: 'today', startDate: '2026-11-27' }
  ];

  assert.deepEqual(groupTripsByStatus(trips, '2026-11-27').map(({ key, trips }) => [
    key, trips.map(trip => trip.id)
  ]), [
    ['ongoing', ['today', 'ongoing']],
    ['upcoming', ['near', 'far']],
    ['past', ['recent', 'older']],
    ['unknown', ['invalid']]
  ]);
});

test('identifies a collaborative copy without renaming its source or retaining linkage when duplicated', () => {
  const original = { id: 'owner', name: '같은 여행' };
  const copy = { ...original, id: 'shared-code', sharedId: 'code', sharedSourceTripID: 'owner', shareMode: 'collaborative' };
  assert.equal(tripDisplayTitle(original), original.name);
  assert.equal(tripDisplayTitle(copy), '공동 편집본 · 같은 여행');
  assert.equal(isCollaborativeCopy({ ...original, sharedId: 'code' }), false);
  assert.equal(isCollaborativeCopy({ ...original, sharedSourceTripID: 'old' }), false);
  assert.deepEqual(removeShareMetadata(copy), { id: 'shared-code', name: original.name });
  assert.equal(copy.sharedId, 'code');
});

test('inclusive calendar days stay identical across both daylight saving transitions', async () => {
  const { tripDayCount } = await import('../src/tripWorkflow.js');
  assert.equal(typeof tripDayCount, 'function');
  assert.equal(tripDayCount('2026-11-01', '2026-11-02'), 2);
  assert.equal(tripDayCount('2026-03-08', '2026-03-09'), 2);
  assert.equal(tripDayCount('2028-02-28', '2028-03-01'), 3);
  assert.equal(tripDayCount('2026-04-01', '2026-04-01'), 1);
  assert.equal(tripDayCount('2026-04-02', '2026-04-01'), 0);
  assert.equal(tripDayCount('2026-02-29', '2026-03-01'), 0);
  assert.equal(tripDayCount('', ''), 0);
  assert.equal(tripDayCount('2026-09-01', '2026-12-09'), 100);
});
