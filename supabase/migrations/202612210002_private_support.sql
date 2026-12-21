begin;
set local lock_timeout = '5s';

-- Operators use the Supabase table editor to review messages and edit only reply.
create table public.tripplot_support_tickets (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  category text not null check (category in ('account','sync','sharing','privacy','other')),
  message text not null check (char_length(btrim(message)) between 5 and 1500),
  reply text check (char_length(btrim(reply)) between 1 and 4000),
  expires_at timestamptz not null default (now() + interval '720 hours'),
  code_digest text not null unique check (code_digest ~ '^[0-9a-f]{64}$')
);
create index tripplot_support_expiry on public.tripplot_support_tickets (expires_at);

create table public.tripplot_support_limits (
  bucket text not null,
  submitting boolean not null,
  used integer not null,
  expires_at timestamptz not null default (now() + interval '1 hour'),
  primary key (bucket, submitting)
);
alter table public.tripplot_support_tickets enable row level security;
alter table public.tripplot_support_limits enable row level security;
revoke all on public.tripplot_support_tickets, public.tripplot_support_limits
  from public, anon, authenticated, service_role;

create function public.tripplot_support(
  p_action text, p_digest text, p_bucket text, p_category text, p_message text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  submitting_ticket boolean := p_action = 'create';
  ticket public.tripplot_support_tickets%rowtype;
begin
  if p_action is null or p_action not in ('create','read','delete')
      or p_digest is null or p_digest !~ '^[0-9a-f]{64}$'
      or p_bucket is null or p_bucket !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid support request';
  end if;

  -- Atomic across Pages instances. Never associate a quota bucket with a ticket.
  insert into public.tripplot_support_limits as counts (bucket, submitting, used)
    values (p_bucket, submitting_ticket, 1)
    on conflict (bucket, submitting) do update set used = counts.used + 1
    where counts.used < case when submitting_ticket then 6 else 120 end;
  if not found then return jsonb_build_object('status','limited'); end if;

  if submitting_ticket then
    insert into public.tripplot_support_tickets (category, message, code_digest)
      values (p_category, p_message, p_digest) returning * into ticket;
    return jsonb_build_object('status','ok','expiresAt',ticket.expires_at);
  end if;

  if p_action = 'delete' then
    delete from public.tripplot_support_tickets
      where code_digest = p_digest and expires_at > now();
    if found then return jsonb_build_object('status','ok','deleted',true); end if;
  else
    select * into ticket from public.tripplot_support_tickets
      where code_digest = p_digest and expires_at > now();
    if found then
      return jsonb_build_object('status','ok','category',ticket.category,
        'message',ticket.message,'reply',ticket.reply,
        'createdAt',ticket.created_at,'expiresAt',ticket.expires_at);
    end if;
  end if;
  return jsonb_build_object('status','missing');
end;
$$;

revoke all on function public.tripplot_support(text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.tripplot_support(text,text,text,text,text) to service_role;

-- Expired tickets are unreadable immediately, even before the hourly purge.
create function public.tripplot_purge_support() returns void
language sql security invoker set search_path = '' as $$
  delete from public.tripplot_support_tickets where expires_at <= now();
  delete from public.tripplot_support_limits where expires_at <= now();
$$;
revoke all on function public.tripplot_purge_support() from public, anon, authenticated, service_role;

create extension if not exists pg_cron;
select cron.schedule('tripplot-expire-support', '17 * * * *', 'select public.tripplot_purge_support()');
notify pgrst, 'reload schema';
commit;
