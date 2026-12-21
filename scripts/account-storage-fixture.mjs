import assert from 'node:assert/strict';

// Exercise the browser's actual IndexedDB implementations in isolated profiles.
// Deliberately reuse the same trip, owner and operation IDs between accounts.
const fixture = (page, actor, other, seed) => page.evaluate(async ([actor, other, seed]) => {
  const edit = async (name, storeName, create, records) => {
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open(name, 1);
      request.onupgradeneeded = () => create(request.result);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    try {
      return await new Promise((resolve, reject) => {
        const tx = db.transaction(storeName, 'readwrite');
        const store = tx.objectStore(storeName);
        if (seed) for (const record of records) store.add(record);
        const keys = records.map(record => Array.isArray(store.keyPath)
          ? store.keyPath.map(field => record[field]) : record[store.keyPath]);
        const checks = keys.map(key => store.getKey(key));
        // Remove only the fixture rows after checking, before any new login.
        if (!seed) for (const key of keys) store.delete(key);
        tx.oncomplete = () => resolve(checks.map(check => check.result !== undefined));
        tx.onabort = () => reject(tx.error);
      });
    } finally { db.close(); }
  };
  const media = await edit('tripplot-private-media', 'files', db => {
    const store = db.createObjectStore('files', { keyPath: ['account', 'trip', 'kind', 'owner', 'id'] });
    store.createIndex('trip', ['account', 'trip']);
  }, [actor, other, 'guest'].flatMap(account => [
    { account, trip: 'fixture', owner: 1, kind: 'photo', id: 'photo', url: 'data:image/png;base64,AA==' },
    { account, trip: 123, owner: '1', kind: 'reservation', id: 'file', name: 'test.pdf', base64: 'JVBERg==' }
  ]));
  const queue = await edit('tripplot-sync-queue', 'operations', db => {
    const store = db.createObjectStore('operations', { keyPath: 'queueKey' });
    store.createIndex('userID', 'userID');
    store.createIndex('operationID', 'operationID');
  }, [actor, other].flatMap(userID => ['pending-trip', 'pending-place'].map(operationID => ({
    queueKey: userID + ':' + operationID, userID, operationID,
    operation: { userID, operationID, payload: { id: 'fixture' } }
  }))));
  return { media, queue };
}, [actor, other, seed]);

function verify({ media, queue }, deleted) {
  assert.deepEqual(media, [!deleted, !deleted, true, true, true, true], 'media by account and guest');
  assert.deepEqual(queue, [!deleted, !deleted, true, true], 'pending operations by account');
}

export async function seedAccountStores(page, actor, other) {
  verify(await fixture(page, actor, other, true), false);
}

export async function verifyAccountStores(page, actor, other, deleted) {
  verify(await fixture(page, actor, other, false), deleted);
}
