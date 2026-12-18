// Loopback-only test server for the dedicated TripPlot simulator target.
// Never uses project URLs, real accounts or production credentials.
import { createServer } from 'node:http';
import { randomUUID } from 'node:crypto';
import { actors, startDatabase } from './team-postgres.mjs';

const db = await startDatabase();
const [owner, actor, invitee] = actors;
const missing = process.argv.includes('--missing');
const consumeInvitation = process.argv.includes('--consume-invite');
let visibleInvitation;
const id = randomUUID();
const address = '127.0.0.1:19476';
const changeRole = (role) => db.call(owner, 'role', { id, member: actor, role });
let joined = false,
  denied = false,
  restored = false;
const app = createServer(async (request, response) => {
  const reply = (value, status = 200) =>
    response.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(value));
  if (request.headers.host !== address || request.headers.origin) return reply({}, 403);
  try {
    const path = new URL(request.url, 'http://' + address).pathname;
    if (path === '/api/config')
      return reply({ supabaseUrl: 'http://' + address, supabaseAnonKey: 'fixture-only' });
    if (path === '/auth/v1/token')
      return reply({
        user: { id: actor, email: 'test@example.invalid' },
        access_token: 'fixture-test',
        refresh_token: 'fixture-refresh',
        expires_in: 3600,
      });
    if (path !== '/rest/v1/rpc/tripplot_team') return reply([]);
    if (request.headers.authorization !== 'Bearer fixture-test') return reply({}, 401);
    if (missing) return reply({ code: 'PGRST202', message: 'Team function unavailable' }, 404);
    let text = '';
    for await (const chunk of request) text += chunk;
    const { p_action: action, p_input: input } = JSON.parse(text);
    if (joined && !denied && action === 'list') {
      console.log('List unavailable after join');
      return reply({ message: 'Offline test' }, 503);
    }
    if (action === 'write' && input.id === id && !denied) await changeRole('viewer');
    const result = await db.call(actor, action, input);
    // Allow a full refresh interval for the owner to see the active code before joining.
    if (consumeInvitation && action === 'open' && result.inviteActive && input.inviteCode) {
      if (visibleInvitation === input.inviteCode) {
        const accepted = await db.call(invitee, 'join', { code: input.inviteCode });
        if (accepted.status !== 'ok') throw new Error('Could not consume test invitation');
        visibleInvitation = undefined;
      } else {
        visibleInvitation = input.inviteCode;
      }
    }
    if (action === 'join' && result.id === id) joined = true;
    if (action === 'write' && input.id === id && result.status === 'forbidden') denied = true;
    if (action === 'open' && input.id === id && denied && !restored && result.role === 'viewer') {
      await changeRole('editor');
      restored = true;
    }
    console.log(action, result.status, result.role || '', result.items?.length ?? '');
    reply(result);
  } catch {
    reply({}, 400);
  }
});
let closing = false;
async function close() {
  if (closing) return;
  closing = true;
  app.close();
  await db.stop();
}
process.once('SIGTERM', close);
process.once('SIGINT', close);
try {
  await db.call(actor, 'create', { id: randomUUID(), name: 'Osaka QA', items: [] });
  await db.call(owner, 'create', { id, name: 'Approval QA', items: [] });
  const issued = await db.call(owner, 'invite', { id, role: 'editor' });
  app.once('error', async (error) => {
    console.error(error.message);
    process.exitCode = 1;
    await close();
  });
  app.listen(19476, '127.0.0.1', () => console.log('TRIPPLOT_TEAM_TEST_INVITE=' + issued.code));
} catch (error) {
  await close();
  throw error;
}
