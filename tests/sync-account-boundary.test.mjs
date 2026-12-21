import assert from 'node:assert/strict';
import test from 'node:test';
import { createClient } from '@supabase/supabase-js';
import { createSyncV2Repository } from '../src/sync/syncV2Repository.js';
import { IndexedDBQueueStore } from '../src/sync/indexedDBQueueStore.js';
import * as media from '../src/portableMedia.js';

const operation = {
  userID: 'account-A', operationID: '11111111-1111-4111-8111-111111111111', expectedRevision: 0,
  type: 'trip', recordID: 'jeju', payload: { id: 'jeju', name: 'A의 여행' }
};

function fixture(session, response) {
  const requests = [];
  const pending = [];
  const supabase = createClient('https://tripplot.invalid', 'mock', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: async (_, init) => {
      requests.push(init.headers.get('Authorization'));
      return Response.json(response);
    } }
  });
  // The SDK also queries the session right before sending a PostgREST request.
  supabase.auth.getSession = async () => ({ data: { session: session() }, error: null });
  const repository = createSyncV2Repository({
    supabase,
    queueStore: {
      async put(op) { pending.push(op); },
      async list() { return pending; },
      async remove() { pending.pop(); }
    }
  });
  return { repository, requests, pending };
}

const account = name => ({ user: { id: 'account-' + name }, access_token: 'test-' + name });

test('an operation remains queued and sends no request after switching accounts or signing out', async () => {
  for (const current of [null, account('B')]) {
    const { repository, requests, pending } = fixture(() => current, { status: 'applied' });
    await assert.rejects(repository.applyOperation(operation), /계정/);
    assert.deepEqual(requests, []);
    assert.deepEqual(pending, [operation]);
  }
});

test('the installed Supabase client pins the original account if another tab signs in during dispatch', async () => {
  const observed = [];
  const { repository, requests, pending } = fixture(() => {
    const session = account(observed.length ? 'B' : 'A');
    observed.push(session.user.id);
    return session;
  }, { status: 'applied', record: { user_id: 'account-A' } });
  await repository.applyOperation(operation);
  assert.deepEqual(observed, ['account-A', 'account-B']);
  assert.deepEqual(requests, ['Bearer test-A']);
  assert.deepEqual(pending, []);
});

test('a result for another account cannot replace local records or acknowledge a queued operation', async () => {
  const foreign = { user_id: 'account-B', record_type: 'trip', record_id: 'jeju', payload: { id: 'jeju' } };
  const read = fixture(() => account('A'), [foreign]);
  await assert.rejects(read.repository.listAllRecords('account-A'), /계정/);
  const write = fixture(() => account('A'), { status: 'applied', record: foreign });
  await assert.rejects(write.repository.applyOperation(operation), /계정/);
  assert.deepEqual(write.pending, [operation]);
});

test('account deletion and sync never open the guest media store or an unscoped queue', async () => {
  const queueStore = new IndexedDBQueueStore({ indexedDB: { open: assert.fail } });
  const repository = createSyncV2Repository({ supabase: { from() {}, rpc() {} }, queueStore });
  for (const key of [null, undefined, '', ' ', 'guest', []]) {
    await assert.rejects(media.removeAccountMedia(key), TypeError);
    await assert.rejects(repository.removeAccountQueue(key), TypeError);
    await assert.rejects(queueStore.put({ ...operation, userID: key }), TypeError);
    await assert.rejects(queueStore.list(key), TypeError);
    await assert.rejects(queueStore.remove(operation.operationID, key), TypeError);
  }
});
