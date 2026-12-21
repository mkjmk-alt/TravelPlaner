begin;

-- Both an account cascade and the trip owner's delete action take the same
-- trip row lock used by tripplot_team('write', ...). Move only live personal
-- entries before the child FK cascades run, inside that same transaction.
create or replace function public.tripplot_preserve_team_private()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  with authors as (
    select distinct e.private_to
    from public.team_entries e
    join auth.users u on u.id = e.private_to
    where e.trip_id = old.id and e.private_to <> old.owner_id and e.data is not null
  ), recovered as (
    insert into public.team_trips (id, owner_id, name)
      select gen_random_uuid(), private_to, left('내 기록 · ' || old.name, 160)
      from authors
    returning id, owner_id
  )
  update public.team_entries e set trip_id = r.id
  from recovered r
  where e.trip_id = old.id and e.private_to = r.owner_id and e.data is not null;
  -- The existing private_to restrictions still apply. No participant, invite,
  -- shared item, tombstone, undo data or write history is transferred.
  return old;
end $$;
revoke all on function public.tripplot_preserve_team_private() from public, anon, authenticated, service_role;

drop trigger if exists preserve_team_private on public.team_trips;
create trigger preserve_team_private before delete on public.team_trips
for each row execute function public.tripplot_preserve_team_private();

-- Clients must defer destructive actions while a deployment lacks the trigger.
create or replace function public.tripplot_private_recovery_ready()
returns boolean language sql stable security invoker set search_path = '' as $$
  select exists (
    select from pg_catalog.pg_trigger
    where tgrelid = 'public.team_trips'::regclass
      and tgname = 'preserve_team_private'
      and tgfoid = 'public.tripplot_preserve_team_private()'::regprocedure
      and tgtype = 11 -- ROW | BEFORE | DELETE
      and tgenabled in ('O', 'A')
  );
$$;
revoke all on function public.tripplot_private_recovery_ready() from public, anon;
grant execute on function public.tripplot_private_recovery_ready() to authenticated, service_role;
notify pgrst, 'reload schema';
commit;
