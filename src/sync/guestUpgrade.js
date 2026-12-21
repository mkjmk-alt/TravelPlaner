import { initializeGuestStorage, isLegacyAccountStorage, guestMigrationKeys, initialScope } from './accountStorage.js';

const pending = '@tripplot.guest.pending';

// Large snapshots cannot always coexist with a second copy in localStorage.
// Wait for the IndexedDB commit before replacing the old value with a marker.
function openStage() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open('tripplot-guest-upgrade', 1);
    request.onupgradeneeded = () => request.result.createObjectStore('snapshots');
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

function stage(db, action) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction('snapshots', 'readwrite');
    const request = action(tx.objectStore('snapshots'));
    tx.oncomplete = () => resolve(request.result);
    tx.onabort = () => reject(tx.error);
  });
}

async function moveLargeGuestData(storage) {
  const db = await openStage();
  try {
    for (const [target, ...sources] of guestMigrationKeys) {
      const source = sources.find(key => storage.getItem(key) !== null);
      if (!source) continue;
      const original = storage.getItem(source);
      if (original !== pending && storage.getItem(target) !== null) continue;
      if (isLegacyAccountStorage(storage)) throw new Error('Cannot migrate unverified data.');
      const saved = original === pending ? await stage(db, store => store.get(source)) : original;
      if (typeof saved !== 'string') throw new Error('Missing staged guest data.');
      if (original !== pending) await stage(db, store => store.put(saved, source));
      if (storage.getItem(source) !== original || isLegacyAccountStorage(storage)) {
        throw new Error('Storage changed during guest migration.');
      }
      // Never overwrite a newer guest snapshot. A crash after the marker is
      // written resumes from IndexedDB, but clearing site data cannot revive it.
      if (storage.getItem(target) === null) {
        storage.setItem(source, pending);
        storage.setItem(target, saved);
      }
      if (storage.getItem(target) !== saved) throw new Error('Guest snapshot changed.');
      storage.removeItem(source);
      await stage(db, store => store.delete(source));
    }
    initializeGuestStorage(storage);
  } finally {
    db.close();
  }
}

export async function upgradeGuestStorage(storage) {
  if (storage.getItem(initialScope)) return;
  const interrupted = () => guestMigrationKeys.some(([, ...sources]) => sources.some(key => storage.getItem(key) === pending));
  const upgrade = () => {
    if (!interrupted()) {
      try {
        return initializeGuestStorage(storage);
      } catch (error) {
        if (error.name !== 'QuotaExceededError' || isLegacyAccountStorage(storage)) throw error;
      }
    }
    return moveLargeGuestData(storage);
  };
  if (globalThis.navigator?.locks?.request) return navigator.locks.request('tripplot.guest.upgrade', upgrade);
  return upgrade();
}
