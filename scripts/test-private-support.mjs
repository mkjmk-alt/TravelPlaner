// Run only against an ephemeral PostgreSQL cluster. pg_cron itself runs on Supabase.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { startDatabase } from './team-postgres.mjs';

const migration = await readFile('supabase/migrations/202612210002_private_support.sql', 'utf8');
const db = await startDatabase();
const a = 'a'.repeat(64);
const b = 'b'.repeat(64);
const request = async (action, code = a, bucket = a, role = 'service_role') => {
  const details = action === 'create' ? "'sync','동기화 테스트입니다.'" : 'null,null';
  const result = await db.sql(`set role ${role}; select public.tripplot_support('${action}','${code}','${bucket}',${details})`);
  return JSON.parse(result);
};
try {
  await db.sql(migration.replace('create extension if not exists pg_cron;', () => `
    create schema cron;
    create table cron.jobs(name text, schedule text, command text);
    create function cron.schedule(text,text,text) returns void language sql as
      $$insert into cron.jobs values ($1,$2,$3)$$;
  `));
  assert.equal(await db.sql('select * from cron.jobs'), 'tripplot-expire-support|17 * * * *|select public.tripplot_purge_support()');
  for (const role of ['anon', 'authenticated', 'service_role']) {
    for (const table of ['tripplot_support_tickets','tripplot_support_limits']) {
      assert.equal(await db.sql(`select relrowsecurity from pg_class where oid='public.${table}'::regclass`), 't');
      assert.equal(await db.sql(`select has_table_privilege('${role}', 'public.${table}', 'select,insert,update,delete')`), 'f');
    }
    await assert.rejects(db.sql(`set role ${role}; select public.tripplot_purge_support()`), /permission denied/);
    if (role !== 'service_role') await assert.rejects(request('read', a, a, role), /permission denied/);
  }
  await assert.rejects(request('answer'), /Invalid support request/);
  const ticket = await request('create');
  assert.equal(ticket.status, 'ok');
  const initial = await request('read');
  assert.equal(initial.reply, null);
  assert.equal(initial.message, '동기화 테스트입니다.');
  assert.equal(Date.parse(ticket.expiresAt) - Date.parse(initial.createdAt), 30 * 86400000);
  assert.deepEqual(await request('read', b), {status:'missing'});
  assert.deepEqual(await request('delete', b), {status:'missing'});
  await db.sql("update public.tripplot_support_tickets set reply = '답변입니다.'");
  assert.equal((await request('read', a, b)).reply, '답변입니다.');
  assert.deepEqual(await request('delete'), {status:'ok', deleted:true});
  assert.deepEqual(await request('read'), {status:'missing'});
  assert.equal(await db.sql('select count(*) from public.tripplot_support_tickets'), '0');
  const attempts = await Promise.all(Array.from({length:9}, (_,i) => request('create',String(i).repeat(64), b)));
  assert.equal(attempts.filter(r=>r.status==='ok').length, 6);
  assert.equal(attempts.filter(r=>r.status==='limited').length, 3);
  await db.sql(`update public.tripplot_support_tickets set expires_at = now() - interval '1 second';
    update public.tripplot_support_limits set expires_at = now() - interval '1 second';`);
  const expired = await db.sql('select code_digest from public.tripplot_support_tickets limit 1');
  assert.deepEqual(await request('read',expired), {status:'missing'});
  await request('create', a, 'c'.repeat(64));
  await db.sql('select public.tripplot_purge_support()');
  assert.equal(await db.sql('select count(*) from public.tripplot_support_tickets'), '1');
  assert.equal(await db.sql('select count(*) from public.tripplot_support_limits'), '1');
  assert.equal((await request('read')).status, 'ok');
  console.log('PASS support roles, lifecycle, operator reply, concurrent quotas, expiry and purge');
} finally {
  await db.stop();
}
