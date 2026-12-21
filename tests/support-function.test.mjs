import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { onRequest } from '../functions/api/support.js';

const origin = 'https://tripplot.test';
const env = { VITE_SUPABASE_URL: 'https://project.supabase.co', SUPABASE_SECRET_KEY: 'sb_secret_test' };
const create = {action:'create', category:'sync', message:'  동기화가 안 됩니다.  ', consent:true};
const code = 'nYr0UwJ2m8k_a-7G0hjEC4fT';
const read = {action:'read',code};
const expiresAt = '2027-01-20T00:00:00Z';
const submitted = {status:'ok', expiresAt};
const send = (body, extras = {}, overrides = env) => onRequest({
  request: new Request(origin+'/api/support', {
    method:'POST', headers:{origin, 'content-type':'application/json', 'cf-connecting-ip':'192.0.2.10', ...extras},
    body: typeof body === 'string' ? body : JSON.stringify(body)
  }), env:overrides
});

test('accepts only bounded same-origin JSON requests with an explicit action', async t => {
  const fetch = t.mock.method(globalThis, 'fetch', () => { throw Error('unexpected network'); });
  assert.equal((await onRequest({request:new Request(origin+'/api/support'),env})).status,405);
  assert.equal((await send(read,{origin:'https://other.test'})).status,403);
  assert.equal((await send(read,{'content-type':'text/plain'})).status,400);
  assert.equal((await send('A'.repeat(13000))).status,413);
  assert.equal((await send(read,{'content-length':'13000'})).status,413);
  for (const invalid of [
    'null','{',[],{},{...create,consent:false},{...create,consent:'true'},
    {...create,category:'unknown'},{...create,message:'    hi    '},
    {...create,message:'😀'.repeat(4)},{...create,message:'가'.repeat(1501)},
    {...create,message:'문의 내용\0'},{...create,reply:'answer'},{...create,code},
    {action:'answer',code},{action:'delete'},{action:'read',code:'x'.repeat(24)+'/'},
    {...read,code:code.slice(1)}, {...read,code:code.slice(1)+' '}, {...read,code:[code]}
  ]) assert.equal((await send(invalid)).status,400);
  assert.equal(fetch.mock.calls.length,0);
});

test('secret code is issued once, only its digest reaches the database, and quotas exclude raw IPs', async t => {
  const calls = [];
  t.mock.method(globalThis,'fetch',async (url,options) => {
    calls.push({url:String(url), ...options, payload:JSON.parse(options.body)});
    return Response.json({...submitted, internal:'redacted'});
  });
  const codes = new Set();
  for (const message of [create.message,'😀'.repeat(1500)]) {
    const response = await send({...create,message});
    assert.equal(response.status,201);
    assert.match(response.headers.get('cache-control'),/no-store/);
    const ticket = await response.json();
    assert.match(ticket.code,/^[a-zA-Z0-9_-]{24}$/);
    assert.deepEqual(Object.keys(ticket).sort(),['code','expiresAt']);
    codes.add(ticket.code);
    const req = calls.at(-1);
    assert.equal(req.url,env.VITE_SUPABASE_URL+'/rest/v1/rpc/tripplot_support');
    assert.equal(req.method,'POST');
    assert.equal(req.redirect,'manual', 'Pages requires manual mode to reject redirects');
    assert.equal(req.headers.apikey,env.SUPABASE_SECRET_KEY);
    assert.equal(req.headers.authorization,undefined);
    assert.equal(req.payload.p_message,message.trim());
    assert.equal(req.payload.p_digest,createHash('sha256').update(ticket.code).digest('hex'));
    assert.match(req.payload.p_bucket,/^[0-9a-f]{64}$/);
    assert(!req.body.includes('192.0.2.10') && !req.body.includes(ticket.code));
  }
  assert.equal(codes.size,2);
  await send(create,{'cf-connecting-ip':'192.0.2.11'});
  assert.notEqual(calls[0].payload.p_bucket,calls[2].payload.p_bucket);
});

test('only returns public ticket fields, preserves legacy API support and confirms deletion',async t=>{
  const ticket = {createdAt:'2026-12-21T00:00:00Z',expiresAt,category:'sync',message:'문의 원문입니다.',reply:'확인했습니다.'};
  const responses = [{...ticket,status:'ok',code_digest:'private',id:'private'},{status:'ok',deleted:true},{status:'missing'},{status:'limited'}];
  const seen = [];
  t.mock.method(globalThis,'fetch',async (_url,options)=>{
    seen.push(options);
    return Response.json(responses.shift());
  });
  const res = await send(read,{}, {VITE_SUPABASE_URL:env.VITE_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY:'legacy'});
  assert.deepEqual(await res.json(),ticket);
  assert.equal(seen[0].headers.authorization,'Bearer legacy');
  assert.deepEqual(await (await send({action:'delete',code})).json(),{deleted:true});
  assert.equal(JSON.parse(seen[0].body).p_digest,JSON.parse(seen[1].body).p_digest);
  assert.equal((await send(read)).status,404);
  assert.equal((await send(create)).status,429);
});

test('fails closed on unavailable storage and never returns upstream errors',async t=>{
  const unavailable = [
    () => Response.redirect('https://other.test', 307),
    () => Response.json({error:'do not forward'},{status:403}),
    () => Response.json({status:'ok',reply:'do not forward'}),
    () => {throw Error('do not forward');}
  ];
  t.mock.method(globalThis,'fetch',()=>unavailable.shift()());
  for (const params of [{},env,env,env,env]) {
    const res = await send(read,{},params);
    assert.equal(res.status,503);
    assert.doesNotMatch(await res.text(),/do not forward/);
  }
});
