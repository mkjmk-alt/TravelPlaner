const categories = new Set(['account', 'sync', 'sharing', 'privacy', 'other']);
const maxBytes = 12 * 1024;
const encoder = new TextEncoder();
const hex = bytes => Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
const json = (data, status = 200) => Response.json(data, {
  status,
  headers: {
    'cache-control': 'private, no-store',
    'x-content-type-options': 'nosniff',
    'referrer-policy': 'no-referrer'
  }
});
const error = (status, message) => json({ error: { message } }, status);
const invalid = () => error(400, '입력한 정보를 확인해 주세요.');
const unavailable = () => error(503, '지금은 문의를 처리할 수 없어요. 잠시 후 다시 시도해 주세요.');

// Limit streamed requests even if Content-Length is missing.
async function readBody(request) {
  const reader = request.body?.getReader();
  if (!reader) return '';
  const buffer = new Uint8Array(maxBytes);
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    if (size + value.length > maxBytes) {
      await reader.cancel();
      return null;
    }
    buffer.set(value, size);
    size += value.length;
  }
  return new TextDecoder('utf-8', { fatal: true }).decode(buffer.subarray(0, size));
}

// A rotating, purpose-specific identifier only goes into the separate quota table.
async function quotaKey(request, secret) {
  const ip = request.headers.get('cf-connecting-ip') || 'local';
  const hour = Math.floor(Date.now() / 3600000);
  const key = await crypto.subtle.importKey(
    'raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']
  );
  return hex(await crypto.subtle.sign('HMAC', key, encoder.encode(`support/${hour}/${ip}`)));
}

function issueCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(18));
  return btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_');
}

export async function onRequest({ request, env }) {
  if (request.method !== 'POST') return error(405, '문의 양식을 이용해 주세요.');
  const url = new URL(request.url);
  if (request.headers.get('origin') !== url.origin || url.search) return error(403, '지원 페이지에서 다시 시도해 주세요.');
  if (request.headers.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json') return invalid();
  const tooLarge = () => error(413, '문의 내용이 너무 길어요.');
  if (Number(request.headers.get('content-length')) > maxBytes) return tooLarge();
  let data;
  try {
    const body = await readBody(request);
    if (body === null) return tooLarge();
    data = JSON.parse(body);
  } catch {
    return invalid();
  }
  const action = data?.action;
  const create = action === 'create';
  if (!create && action !== 'read' && action !== 'delete') return invalid();
  const fields = create ? ['action', 'category', 'message', 'consent'] : ['action', 'code'];
  if (Object.keys(data).some(k => !fields.includes(k))) return invalid();
  const message = typeof data.message === 'string' ? data.message.trim() : '';
  if (create) {
    const length = Array.from(message).length;
    if (data.consent !== true || !categories.has(data.category) || message.includes('\0')
      || length < 5 || length > 1500) return invalid();
  } else if (typeof data.code !== 'string' || !/^[A-Za-z0-9_-]{24}$/.test(data.code)) {
    return invalid();
  }

  const secret = env.SUPABASE_SECRET_KEY || env.SUPABASE_SERVICE_ROLE_KEY;
  if (!env.VITE_SUPABASE_URL || !secret) return unavailable();
  try {
    const code = create ? issueCode() : data.code;
    const digest = hex(await crypto.subtle.digest('SHA-256', encoder.encode(code)));
    const response = await fetch(new URL('/rest/v1/rpc/tripplot_support', env.VITE_SUPABASE_URL), {
      // Workers supports manual redirects. Reject all non-2xx below without forwarding secrets.
      method: 'POST', redirect: 'manual', signal: AbortSignal.timeout(8000),
      headers: {
        apikey: secret, 'content-type': 'application/json',
        ...(secret.startsWith('sb_secret_') ? {} : { authorization: `Bearer ${secret}` })
      },
      body: JSON.stringify({
        p_action: action, p_digest: digest, p_bucket: await quotaKey(request, secret),
        p_category: create ? data.category : null, p_message: create ? message : null
      })
    });
    if (!response.ok) return unavailable();
    const row = await response.json();
    if (row?.status === 'limited') return error(429, '요청이 너무 많아요. 잠시 후 다시 시도해 주세요.');
    if (row?.status === 'missing') return error(404, '확인 코드가 다르거나 보관 기간이 지난 문의입니다.');
    if (row?.status !== 'ok') return unavailable();
    if (action === 'delete') return row.deleted === true ? json({ deleted: true }) : unavailable();
    if (!Number.isFinite(Date.parse(row.expiresAt))) return unavailable();
    if (create) return json({ code, expiresAt: row.expiresAt }, 201);
    const { category, message: content, reply, createdAt, expiresAt } = row;
    if (!categories.has(category) || typeof content !== 'string' || !Number.isFinite(Date.parse(createdAt))
        || (reply !== null && typeof reply !== 'string')) return unavailable();
    return json({ category, message: content, reply, createdAt, expiresAt });
  } catch {
    // Never log tickets, lookup codes or database error details.
    return unavailable();
  }
}
