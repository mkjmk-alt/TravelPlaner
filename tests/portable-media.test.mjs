import assert from 'node:assert/strict';
import test from 'node:test';
import { backupMediaRecords, getPrivateCloudTrip, portableTrip, tripWithoutMedia } from '../src/portableMedia.js';

const photo = 'data:image/png;base64,iVBORw0KGgo=';
const file = { itemId: 1, id: '00000000-0000-4000-8000-00000000abcd', name: '예약.pdf', base64: 'JVBERg==' };
const trip = {
  id: 'sapporo',
  itinerary: [{ day: 1, items: [{ id: 1, name: '호텔' }, { id: '1', name: '역' }] }],
  journalEntries: [{ id: 'j', title: '첫날', imageDataUrl: photo, imageFileName: 'device.png' }],
  reservationAttachments: [file],
  sharedManagementToken: 'test-only'
};

test('an account sync preserves older account photos and excludes local paths, attachments and management credentials', () => {
  const cloud = getPrivateCloudTrip(trip);
  assert.equal(cloud.journalEntries[0].imageDataUrl, photo);
  assert.equal(cloud.journalEntries[0].imageFileName, undefined);
  assert.equal(cloud.reservationAttachments, undefined);
  assert.equal(cloud.sharedManagementToken, undefined);
  assert.equal(tripWithoutMedia(trip).journalEntries[0].imageDataUrl, undefined);
  assert.equal(trip.journalEntries[0].imageFileName, 'device.png');
  const removed = getPrivateCloudTrip({ journalEntries: [{ id: 'j', imageDataUrl: '' }] });
  assert.equal(removed.journalEntries[0].imageDataUrl, '');
});

test('an explicit restore and export keeps photo bytes and the typed owner of a reservation', () => {
  const target = tripWithoutMedia(trip);
  const records = backupMediaRecords(trip, target, 'test-account');
  assert.deepEqual(records.map(row => [row.account, row.trip, row.kind, row.owner]),
    [['test-account', 'sapporo', 'photo', 'j'], ['test-account', 'sapporo', 'reservation', 1]]);
  const exported = portableTrip(target, records);
  assert.deepEqual(exported.reservationAttachments, [file]);
  assert.equal(exported.journalEntries[0].imageDataUrl, photo);
  assert.equal(exported.sharedManagementToken, undefined);
});

test('attachment names and UUIDs must be portable to the native file store', () => {
  const restore = files => backupMediaRecords({ ...trip, reservationAttachments: files }, trip);
  for (const name of ['../secret.pdf', '.hidden.pdf', 'pdf', 'x\u0000.pdf']) {
    assert.throws(() => restore([{ ...file, name }]));
  }
  assert.throws(() => restore([{ ...file, id: 'invalid' }]));
  assert.throws(() => restore([file, { ...file, id: file.id.toUpperCase() }]));
});

test('joined backup omits the link code inside the trip ID but private sync retains it', () => {
  const copy = { ...trip, id: 'shared-code', sharedId: 'code', sharedSourceTripID: 'original', shareMode: 'collaborative' };
  const backup = portableTrip(copy, []);
  for (const field of ['id', 'sharedId', 'sharedManagementToken', 'sharedSourceTripID', 'shareMode']) {
    assert.equal(backup[field], undefined);
  }
  assert.equal(getPrivateCloudTrip(copy).id, copy.id);
  assert.equal(getPrivateCloudTrip(copy).sharedId, 'code');
  assert.equal(portableTrip({ ...trip, sharedId: 'code' }, []).id, trip.id);
});
