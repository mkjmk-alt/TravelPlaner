// Isolated integration harness. Never reads the app config or connects to a remote DB.
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { mkdtemp, appendFile, rm } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
const exec = promisify(execFile);
export const actors = [randomUUID(), randomUUID(), randomUUID(), randomUUID()];

export async function startDatabase() {
  const dir = await mkdtemp('/tmp/tripplot-pg-');
  const cluster = dir + '/pg';
  const env = { PATH: process.env.PATH, LANG: 'C' };
  const run = async (cmd, ...args) =>
    (await exec(cmd, args, { env, maxBuffer: 4 * 1024 * 1024 })).stdout.trim();
  const psql = (...args) =>
    run(
      'psql',
      '-XqAt',
      '-v',
      'ON_ERROR_STOP=1',
      '-h',
      dir,
      '-p',
      '55439',
      '-U',
      'tester',
      '-d',
      'postgres',
      ...args,
    );
  const sql = (q) => psql('-c', q);
  let running = false;
  const stop = async () => {
    if (running) await run('pg_ctl', '-D', cluster, '-m', 'fast', '-w', 'stop');
    running = false;
    await rm(dir, { recursive: true, force: true });
  };
  try {
    await run(
      'initdb',
      '-D',
      cluster,
      '--no-locale',
      '-E',
      'UTF8',
      '-U',
      'tester',
      '-A',
      'trust',
      '--no-sync',
    );
    await appendFile(
      cluster + '/postgresql.conf',
      "\nlisten_addresses = ''\nunix_socket_directories = '" + dir + "'\nport = 55439\n",
    );
    await run('pg_ctl', '-D', cluster, '-l', dir + '/pg.log', '-w', 'start');
    running = true;
    await sql(
      'create role anon; create role authenticated; create role service_role; create schema auth; create table auth.users(id uuid primary key); ' +
        "create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('app.actor_id',true),'')::uuid$$; " +
        'insert into auth.users values ' +
        actors.map((id) => "('" + id + "')").join(','),
    );
    await psql('-f', 'supabase/migrations/202612140001_team_trips.sql');
    await psql('-f', 'supabase/migrations/202612210001_preserve_team_private_records.sql');
    const quote = (x) => "'" + x.replaceAll("'", "''") + "'";
    const call = async (actor, action, input = {}) => {
      if (!actors.includes(actor)) throw Error('Unknown local account');
      const args = JSON.stringify({ actor, ...input });
      const q =
        'set role authenticated; set app.actor_id = ' +
        quote(actor) +
        '; select public.tripplot_team(' +
        quote(action) +
        ',' +
        quote(args) +
        '::jsonb)';
      return JSON.parse(await sql(q));
    };
    return { call, sql, stop };
  } catch (e) {
    await stop();
    throw e;
  }
}
