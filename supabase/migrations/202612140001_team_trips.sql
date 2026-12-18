begin;

-- Team trips have a single shared collection. Legacy links and account backups stay intact.
create table public.team_trips (
  id uuid primary key,
  owner_id uuid not null references auth.users on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 160),
  cursor bigint not null default 1,
  created_at timestamptz not null default now()
);
create index team_trips_owner on public.team_trips(owner_id);

create table public.team_members (
  trip_id uuid not null references public.team_trips on delete cascade,
  member_id uuid not null references auth.users on delete cascade,
  access text not null check (access in ('editor','viewer')),
  label text,
  primary key (trip_id, member_id)
);
create index team_members_account on public.team_members(member_id);

create table public.team_invites (
  code uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.team_trips on delete cascade,
  access text not null check (access in ('editor','viewer')),
  expires_at timestamptz not null default now() + interval '24 hours',
  unique(trip_id,access)
);

create table public.team_entries (
  trip_id uuid not null references public.team_trips on delete cascade,
  id uuid not null,
  kind text not null check (kind in ('place','expense','check','note','personal')),
  private_to uuid references auth.users on delete cascade,
  data jsonb,
  revision bigint not null default 1,
  created_at timestamptz not null default clock_timestamp(),
  primary key (trip_id,id),
  check ((kind in ('note','personal')) = (private_to is not null)),
  check (data is null or (jsonb_typeof(data) = 'object' and octet_length(data::text) <= 8192
    and jsonb_typeof(data->'name') = 'string' and coalesce(length(btrim(data->>'name')),0) between 1 and 1000
    and (data - array['name','day','time','loc','amount','currency','checked']) = '{}'
    and (not data ? 'day' or (jsonb_typeof(data->'day')='number' and data->>'day' ~ '^([1-9][0-9]?|100)$'))
    and (not data ? 'time' or (jsonb_typeof(data->'time')='string' and data->>'time' ~ '^(([01][0-9]|2[0-3]):[0-5][0-9])?$'))
    and (not data ? 'loc' or jsonb_typeof(data->'loc')='string')
    and (not data ? 'checked' or jsonb_typeof(data->'checked')='boolean')
    and (kind not in ('expense','personal') or
      (coalesce(data->>'amount','') ~ '^[0-9]{1,12}([.][0-9]{1,2})?$' and jsonb_typeof(data->'amount')='string'
        and coalesce(data->>'currency','') ~ '^[A-Z]{3}$'))
  ))
);

-- Retain just the operation fingerprint, never a second copy of a trip.
create table public.team_writes (
  trip_id uuid not null references public.team_trips on delete cascade,
  actor_id uuid not null references auth.users on delete cascade,
  operation uuid not null,
  fingerprint bytea not null,
  primary key(trip_id,actor_id,operation)
);
-- At most one prior item per participant. Never restore over someone else's edit.
create table public.team_undo (
  trip_id uuid not null references public.team_trips on delete cascade,
  actor_id uuid not null references auth.users on delete cascade,
  operation uuid not null,
  entry_id uuid not null,
  expected bigint not null,
  before_data jsonb,
  primary key (trip_id,actor_id)
);
alter table public.team_undo enable row level security;
alter table public.team_trips enable row level security;
alter table public.team_members enable row level security;
alter table public.team_invites enable row level security;
alter table public.team_entries enable row level security;
alter table public.team_writes enable row level security;
revoke all on public.team_trips, public.team_members, public.team_invites,
  public.team_entries, public.team_writes, public.team_undo from public, anon, authenticated;

create function public.tripplot_team(p_action text, p_input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  tid uuid := (p_input->>'id')::uuid;
  access_level text;
  room public.team_trips%rowtype;
  invitation public.team_invites%rowtype;
  invite_state jsonb := '{}'::jsonb;
  entry public.team_entries%rowtype;
  undo_row public.team_undo%rowtype;
  item jsonb := p_input->'item';
  entry_id uuid;
  target uuid;
  op uuid;
  digest bytea;
  existing bytea;
  personal boolean;
  removing boolean;
  failure constant jsonb := '{"status":"forbidden"}';
  invalid constant jsonb := '{"status":"invalid"}';
  ok constant jsonb := '{"status":"ok"}';
begin
  if actor is null or actor is distinct from (p_input->>'actor')::uuid then return failure; end if;
  if p_action='list' then
    return ok || jsonb_build_object('trips',coalesce((
      select jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,
        'role',case when t.owner_id=actor then 'owner' else m.access end) order by t.created_at desc)
      from public.team_trips t left join public.team_members m on m.trip_id=t.id and m.member_id=actor
      where t.owner_id=actor or m.member_id is not null
    ),'[]'::jsonb));
  end if;
  if p_action='create' then
    if tid is null or jsonb_typeof(p_input->'items') is distinct from 'array'
       or jsonb_array_length(p_input->'items')>1000 then return invalid; end if;
    insert into public.team_trips(id,owner_id,name) values (tid,actor,p_input->>'name')
        on conflict do nothing;
    if found then
      for item in select value from jsonb_array_elements(p_input->'items') loop
        if item->>'kind' is distinct from 'place' or item->'data' is null then
          raise check_violation;
        end if;
        insert into public.team_entries(trip_id,id,kind,data)
          values (tid,(item->>'id')::uuid,'place',item->'data');
      end loop;
    elsif not exists (select from public.team_trips where id=tid and owner_id=actor) then
      return failure;
    end if;
    return ok || jsonb_build_object('id',tid);
  end if;
  if p_action='join' then
    select trip_id into tid from public.team_invites where code=(p_input->>'code')::uuid;
    if not found then return invalid; end if;
  end if;
  -- Lock order is always trip, membership/invite, then one entry.
  -- Shared read locks also prevent a revoke racing an authorized response.
  if p_action='open' then
    select * into room from public.team_trips where id=tid for share;
  else
    select * into room from public.team_trips where id=tid for update;
  end if;
  if not found then return failure; end if;
  if room.owner_id=actor then access_level:='owner';
  else
    select access into access_level from public.team_members where trip_id=tid and member_id=actor;
  end if;
  if p_action='join' then
    if access_level is not null then return ok || jsonb_build_object('id',tid); end if;
    delete from public.team_invites where trip_id=tid and code=(p_input->>'code')::uuid
      and expires_at>clock_timestamp() returning * into invitation;
    if not found then return invalid; end if;
    insert into public.team_members values (tid,actor,invitation.access,nullif(left(btrim(p_input->>'name'),24),''));
    update public.team_trips set cursor=cursor+1 where id=tid;
    return ok || jsonb_build_object('id',tid);
  end if;
  if access_level is null then return failure; end if;
  if p_action='open' then
    -- Expiration, cancellation and replacement do not advance the trip cursor.
    -- Only confirm the owner's current code. Never expose codes in a snapshot.
    if access_level='owner' and p_input ? 'inviteCode' then
      invite_state := jsonb_build_object('inviteActive', exists (
        select 1 from public.team_invites where trip_id=tid
          and code=(p_input->>'inviteCode')::uuid and expires_at>clock_timestamp()
      ));
    end if;
    if (p_input->>'since')::bigint=room.cursor then
      return '{"status":"unchanged"}'::jsonb || invite_state;
    end if;
    return ok || invite_state || jsonb_build_object('id',tid,'role',access_level,'name',room.name,'cursor',room.cursor,
      'undo',(select jsonb_build_object('operation',u.operation,'name',coalesce(e.data,u.before_data)->>'name')
        from public.team_undo u join public.team_entries e on e.trip_id=u.trip_id and e.id=u.entry_id
        where u.trip_id=tid and u.actor_id=actor and e.revision=u.expected
          and (access_level<>'viewer' or e.private_to=actor)),
      'members',case when access_level='owner' then
        jsonb_build_array(jsonb_build_object('id',actor,'role','owner')) || coalesce((
          select jsonb_agg(jsonb_build_object('id',member_id,'role',access,'name',label) order by member_id)
          from public.team_members where trip_id=tid
        ),'[]'::jsonb) else '[]'::jsonb end,
      'items',coalesce((
        select jsonb_agg(jsonb_build_object('id',id,'kind',kind,'data',data,'revision',revision)
          order by (data->>'day')::int, data->>'time', created_at, id)
        from public.team_entries where trip_id=tid and data is not null
          and (private_to is null or private_to=actor)
      ),'[]'::jsonb));
  elsif p_action='write' then
    op:=(p_input->>'operation')::uuid;
    entry_id:=(item->>'id')::uuid;
    personal:=item->>'kind' in ('note','personal');
    removing:=coalesce((p_input->>'remove')::boolean,false);
    if op is null or entry_id is null or personal is null or (p_input->>'revision') is null
       or (not removing and item->'data' is null) then return invalid; end if;
    if not personal and access_level='viewer' then return failure; end if;
    digest:=sha256(convert_to(p_input::text,'UTF8'));
    select fingerprint into existing from public.team_writes
      where trip_id=tid and actor_id=actor and operation=op;
    if found then return case when existing=digest then ok else invalid end; end if;
    select * into entry from public.team_entries where trip_id=tid and id=entry_id;
    if found and (entry.kind<>item->>'kind' or (entry.private_to is not null and entry.private_to<>actor))
      then return failure; end if;
    if (p_input->>'revision')::bigint<>coalesce(entry.revision,0)
       or (entry.id is null and removing) or (entry.id is not null and entry.data is null) then
      return jsonb_build_object('status','conflict','current',case when entry.data is not null
        then jsonb_build_object('id',entry.id,'kind',entry.kind,'revision',entry.revision,'data',entry.data) end);
    end if;
    if entry.id is null then
      insert into public.team_entries(trip_id,id,kind,private_to,data)
        values(tid,entry_id,item->>'kind',case when personal then actor end,item->'data');
    else
      update public.team_entries set data=case when not removing then item->'data' end,revision=revision+1
        where trip_id=tid and id=entry_id;
    end if;
    insert into public.team_writes values (tid,actor,op,digest);
    insert into public.team_undo values(tid,actor,op,entry_id,coalesce(entry.revision,0)+1,entry.data)
      on conflict (trip_id,actor_id) do update set operation=excluded.operation,entry_id=excluded.entry_id,
        expected=excluded.expected,before_data=excluded.before_data;
  elsif p_action='undo' then
    select * into undo_row from public.team_undo where trip_id=tid and actor_id=actor
      and operation=(p_input->>'operation')::uuid;
    if not found then return invalid; end if;
    select * into entry from public.team_entries where trip_id=tid and id=undo_row.entry_id;
    if (entry.private_to is null and access_level='viewer') or
       (entry.private_to is not null and entry.private_to<>actor) then return failure; end if;
    if entry.revision is distinct from undo_row.expected then return '{"status":"conflict"}'; end if;
    update public.team_entries set data=undo_row.before_data,revision=revision+1 where trip_id=tid and id=entry.id;
    delete from public.team_undo where trip_id=tid and actor_id=actor;
  elsif access_level<>'owner' then return failure;
  elsif p_action='invite' and p_input->>'role' in ('viewer','editor') then
    insert into public.team_invites(trip_id,access) values(tid,p_input->>'role')
      on conflict(trip_id,access) do update set code=gen_random_uuid(),expires_at=now()+interval '24 hours'
      returning * into invitation;
    return ok || jsonb_build_object('code',invitation.code,
      'expiresAt',floor(extract(epoch from invitation.expires_at)*1000)::bigint);
  elsif p_action='cancel' then
    delete from public.team_invites where trip_id=tid;
    return ok;
  elsif p_action='role' then
    target:=(p_input->>'member')::uuid;
    if p_input->>'role'='remove' then
      delete from public.team_members where trip_id=tid and member_id=target;
    elsif p_input->>'role' in ('viewer','editor') then
      update public.team_members set access=p_input->>'role' where trip_id=tid and member_id=target;
    else return invalid;
    end if;
    if not found then return invalid; end if;
    delete from public.team_invites where trip_id=tid;
    delete from public.team_undo where trip_id=tid and actor_id=target;
  elsif p_action='delete' then
    delete from public.team_trips where id=tid;
    return ok;
  else return invalid;
  end if;
  update public.team_trips set cursor=cursor+1 where id=tid;
  return ok;
exception
  when invalid_text_representation or check_violation or not_null_violation
    or numeric_value_out_of_range or unique_violation then return invalid;
end $$;
revoke all on function public.tripplot_team(text,jsonb) from public,anon;
grant execute on function public.tripplot_team(text,jsonb) to authenticated;
notify pgrst, 'reload schema';
commit;
