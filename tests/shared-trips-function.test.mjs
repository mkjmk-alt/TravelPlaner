import assert from 'node:assert/strict';
import test from 'node:test';

import {
  onRequest,
  onRequestDelete,
  onRequestGet,
  onRequestPatch,
  onRequestPost
} from '../functions/api/shared-trips.js';

const env = {
  VITE_SUPABASE_URL: 'https://project.supabase.co',
  VITE_SUPABASE_ANON_KEY: 'anon-key',
  SUPABASE_SECRET_KEY: 'sb_secret_test-key'
};
const tripId = '123e4567-e89b-42d3-a456-426614174000';
const tripData = { id: 'local-trip', name: '테스트 여행', itinerary: [] };

const jsonResponse = (body, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { 'content-type': 'application/json' }
});

const makeRequest = (method, { id = '', body, token = '', managementToken = '', origin = '' } = {}) => {
  const url = new URL('https://travelplaner.example/api/shared-trips');
  if (id) url.searchParams.set('id', id);
  const headers = {};
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (token) headers.authorization = `Bearer ${token}`;
  if (managementToken) headers['x-travelplaner-management-token'] = managementToken;
  if (origin) headers.origin = origin;
  return new Request(url, {
    method,
    headers,
    body: body === undefined ? undefined : (typeof body === 'string' ? body : JSON.stringify(body))
  });
};

const hashToken = async (token) => {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('');
};

test('rejects a malformed shared id before querying Supabase', async () => {
  const originalFetch = globalThis.fetch;
  let called = false;
  globalThis.fetch = async () => {
    called = true;
    return jsonResponse([]);
  };
  try {
    const response = await onRequestGet({ request: makeRequest('GET', { id: 'not-a-uuid' }), env });
    assert.equal(response.status, 400);
    assert.equal(called, false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('loads only the exact shared trip and keeps sb_secret out of Authorization', async () => {
  const originalFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (input, options = {}) => {
    captured = { url: new URL(String(input)), options };
    return jsonResponse([{ id: tripId, trip_data: tripData, updated_at: '2026-09-01T00:00:00Z' }]);
  };
  try {
    const response = await onRequestGet({ request: makeRequest('GET', { id: tripId }), env });
    assert.equal(response.status, 200);
    assert.equal((await response.json()).trip.id, tripId);
    assert.equal(captured.url.searchParams.get('id'), `eq.${tripId}`);
    assert.equal(captured.url.searchParams.get('limit'), '1');
    assert.equal(captured.options.headers.apikey, env.SUPABASE_SECRET_KEY);
    assert.equal(captured.options.headers.authorization, undefined);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('creates an anonymous shared trip with a null owner', async () => {
  const originalFetch = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (input, options = {}) => {
    calls.push({ url: new URL(String(input)), options });
    return jsonResponse([{ id: tripId, trip_data: tripData, updated_at: null }]);
  };
  try {
    const response = await onRequestPost({
      request: makeRequest('POST', { body: { trip_data: tripData }, origin: 'https://travelplaner.example' }),
      env
    });
    assert.equal(response.status, 201);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].options.method, 'POST');
    const payload = await response.json();
    const requestBody = JSON.parse(calls[0].options.body);
    assert.equal(typeof payload.management_token, 'string');
    assert.equal(payload.management_token.length >= 40, true);
    assert.deepEqual(requestBody.trip_data, tripData);
    assert.equal(requestBody.owner_id, null);
    assert.match(requestBody.management_token_hash, /^[0-9a-f]{64}$/);
    assert.equal(requestBody.management_token_hash, await hashToken(payload.management_token));
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('verifies a supplied session and assigns the authenticated owner', async () => {
  const originalFetch = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (input, options = {}) => {
    const url = new URL(String(input));
    calls.push({ url, options });
    if (url.pathname === '/auth/v1/user') return jsonResponse({ id: 'user-123' });
    return jsonResponse([{ id: tripId, trip_data: tripData, updated_at: null }]);
  };
  try {
    const response = await onRequestPost({
      request: makeRequest('POST', { body: { trip_data: tripData }, token: 'valid-token' }),
      env
    });
    assert.equal(response.status, 201);
    assert.equal(calls[0].options.headers.authorization, 'Bearer valid-token');
    const requestBody = JSON.parse(calls[1].options.body);
    assert.deepEqual(requestBody.trip_data, tripData);
    assert.equal(requestBody.owner_id, 'user-123');
    assert.match(requestBody.management_token_hash, /^[0-9a-f]{64}$/);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects an invalid supplied session instead of creating anonymously', async () => {
  const originalFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = async () => {
    calls += 1;
    return jsonResponse({ message: 'expired' }, 401);
  };
  try {
    const response = await onRequestPost({
      request: makeRequest('POST', { body: { trip_data: tripData }, token: 'expired-token' }),
      env
    });
    assert.equal(response.status, 401);
    assert.equal(calls, 1);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('patches trip data and its server timestamp for the exact shared id', async () => {
  const originalFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (input, options = {}) => {
    captured = { url: new URL(String(input)), options };
    return jsonResponse([{ id: tripId, trip_data: tripData, updated_at: '2026-09-01T00:00:00Z' }]);
  };
  try {
    const response = await onRequestPatch({
      request: makeRequest('PATCH', { id: tripId, body: { trip_data: tripData, expected_updated_at: '2026-09-01T00:00:00Z' } }),
      env
    });
    assert.equal(response.status, 200);
    assert.equal(captured.url.searchParams.get('id'), `eq.${tripId}`);
    const body = JSON.parse(captured.options.body);
    assert.deepEqual(body.trip_data, tripData);
    assert.ok(Number.isFinite(Date.parse(body.updated_at)));
    assert.deepEqual(Object.keys(body).sort(), ['trip_data', 'updated_at']);
    assert.equal(captured.url.searchParams.get('or'), '(trip_data->>shareMode.is.null,trip_data->>shareMode.neq.readOnly)');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects a concurrent shared edit with an atomic timestamp match', async () => {
  const originalFetch = globalThis.fetch;
  const expected = '2026-12-05T10:32:00.123456+00:00';
  globalThis.fetch = async (input, options) => {
    const url = new URL(String(input));
    assert.equal(options.method, 'PATCH');
    assert.equal(url.searchParams.get('updated_at'), 'eq.' + expected);
    assert.match(url.searchParams.get('or'), /readOnly/);
    assert.ok(Date.parse(JSON.parse(options.body).updated_at) > Date.parse(expected));
    return jsonResponse([]);
  };
  try {
    const request = makeRequest('PATCH', { id: tripId, body: { trip_data: tripData, expected_updated_at: expected } });
    assert.equal((await onRequestPatch({ request, env })).status, 409);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('an update cannot turn a collaborative trip into a read-only snapshot', async () => {
  const request = makeRequest('PATCH', { id: tripId, body: { trip_data: { ...tripData, shareMode: 'readOnly' } } });
  assert.equal((await onRequestPatch({ request, env })).status, 403);
});

test('rejects malformed and oversized request bodies', async () => {
  const malformed = await onRequestPost({ request: makeRequest('POST', { body: '{' }), env });
  assert.equal(malformed.status, 400);

  const oversized = await onRequestPost({
    request: makeRequest('POST', { body: { trip_data: { text: 'x'.repeat(1024 * 1024) } } }),
    env
  });
  assert.equal(oversized.status, 413);
});

test('rejects cross-origin writes', async () => {
  const response = await onRequestPost({
    request: makeRequest('POST', {
      body: { trip_data: tripData },
      origin: 'https://attacker.example'
    }),
    env
  });
  assert.equal(response.status, 403);
});

test('deletes a shared trip with its creator management token', async () => {
  const originalFetch = globalThis.fetch;
  const managementToken = 'creator-only-token';
  const calls = [];
  globalThis.fetch = async (input, options = {}) => {
    const url = new URL(String(input));
    calls.push({ url, options });
    if (options.method === 'DELETE') return jsonResponse([{ id: tripId }]);
    return jsonResponse([{
      id: tripId,
      owner_id: null,
      management_token_hash: await hashToken(managementToken)
    }]);
  };
  try {
    const response = await onRequestDelete({
      request: makeRequest('DELETE', {
        id: tripId,
        managementToken,
        origin: 'https://travelplaner.example'
      }),
      env
    });
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { deleted: true, id: tripId });
    assert.equal(calls.length, 2);
    assert.equal(calls[1].options.method, 'DELETE');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('allows the authenticated owner to delete a legacy shared trip', async () => {
  const originalFetch = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (input, options = {}) => {
    const url = new URL(String(input));
    calls.push({ url, options });
    if (url.pathname === '/auth/v1/user') return jsonResponse({ id: 'user-123' });
    if (options.method === 'DELETE') return jsonResponse([{ id: tripId }]);
    return jsonResponse([{ id: tripId, owner_id: 'user-123', management_token_hash: null }]);
  };
  try {
    const response = await onRequestDelete({
      request: makeRequest('DELETE', { id: tripId, token: 'valid-token' }),
      env
    });
    assert.equal(response.status, 200);
    assert.equal(calls.length, 3);
    assert.equal(calls[2].options.method, 'DELETE');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects shared trip deletion without owner credentials', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => jsonResponse([{
    id: tripId,
    owner_id: null,
    management_token_hash: await hashToken('correct-token')
  }]);
  try {
    const response = await onRequestDelete({
      request: makeRequest('DELETE', { id: tripId, managementToken: 'wrong-token' }),
      env
    });
    assert.equal(response.status, 403);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('returns 404 when the exact shared trip does not exist', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => jsonResponse([]);
  try {
    const response = await onRequestGet({ request: makeRequest('GET', { id: tripId }), env });
    assert.equal(response.status, 404);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('allows only GET, POST, PATCH, and DELETE on the endpoint', async () => {
  const response = await onRequest({ request: makeRequest('PUT') });
  assert.equal(response.status, 405);
});

test('requires a saved baseline before a legacy shared edit can write', async () => {
  const old = globalThis.fetch;
  let writes = 0;
  globalThis.fetch = async () => { writes++; return jsonResponse([]); };
  try {
    const request = makeRequest('PATCH', { id: tripId, body: { trip_data: tripData } });
    assert.equal((await onRequestPatch({ request, env })).status, 428);
    assert.equal(writes, 0);
  } finally { globalThis.fetch = old; }
});

test('old and new shared links only transport public itinerary fields, even for stale clients', async () => {
  const privateTrip = {
    ...tripData, country: '대한민국', shareMode: 'collaborative',
    journalEntries: [{ body: 'private' }], expenses: [{ memo: 'private' }],
    travelDetails: { stayAddress: 'private', flightNumber: 'private' },
    checklist: [{label:'private'}], sharedManagementToken: 'private', sharedId: 'private',
    sharedDraft: { base: 'private' }, extra: 'private', lodgings: ['private'],
    itinerary: [{ day: 1, memo: 'private', items: [{
      id: 'place1', name: '전망대', time: '11:00', loc: '제주', lat: 33.5, lng: 126.5,
      memo: 'private', reservation: 'private', emoji: { data: 'private' }, attachments: ['private']
    }] }],
    reserveItems: [{ id: 'place2', name: '해변', menuUrl: 'private' }]
  };
  const timestamp = '2026-09-01T00:00:00Z';
  const oldFetch = globalThis.fetch;
  try {
    const writes = [];
    globalThis.fetch = async (_url, options) => {
      if (options.body) writes.push(JSON.parse(options.body).trip_data);
      return jsonResponse([{ id: tripId, trip_data: privateTrip, updated_at: timestamp }]);
    };
    for (const [method, handler] of [['GET', onRequestGet], ['POST', onRequestPost], ['PATCH', onRequestPatch]]) {
      const body = method === 'GET' ? undefined : { trip_data: privateTrip, expected_updated_at: timestamp };
      const response = await handler({ request: makeRequest(method, { id: tripId, body }), env });
      const data = (await response.json()).trip.trip_data;
      assert.equal(data.shareMode, 'collaborative');
      assert.equal(data.itinerary[0].items[0].time, '11:00');
      assert.equal(data.reserveItems[0].name, '해변');
      assert.doesNotMatch(JSON.stringify(data), /private/, method);
    }
    assert.equal(writes.length, 2);
    assert.doesNotMatch(JSON.stringify(writes), /private/);
    assert.equal(privateTrip.journalEntries[0].body, 'private');
  } finally {
    globalThis.fetch = oldFetch;
  }
});

test('a missing or damaged day cannot replace a working schedule with an empty one', async () => {
  const original = globalThis.fetch;
  let writes = 0;
  globalThis.fetch = async () => {
    writes++;
    return jsonResponse([{ id: tripId, trip_data: tripData, updated_at: null }]);
  };
  try {
    for (const bad of [
      { expenses: [{}] }, { ...tripData, name: ' ' }, { ...tripData, itinerary: [null] },
      { ...tripData, itinerary: [{ day: 1, items: {} }] },
      { ...tripData, itinerary: [{ day: 1, items: [null] }] },
      { ...tripData, reserveItems: 'incomplete' },
      { ...tripData, shareMode: 'unsupported' }
    ]) {
      const body = { trip_data: bad, expected_updated_at: '2026-12-01T00:00:00Z' };
      const created = await onRequestPost({ request: makeRequest('POST', { body }), env });
      assert.equal(created.status, 400);
      const patched = await onRequestPatch({ request: makeRequest('PATCH', { id: tripId, body }), env });
      assert.equal(patched.status, 400);
    }
    assert.equal(writes, 0);
  } finally {
    globalThis.fetch = original;
  }
});
