create table if not exists public.blacksite_profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 nickname text not null check (char_length(nickname) between 3 and 20 and nickname ~ '^[A-Za-z0-9_]+$'),
 nickname_lc text not null unique,
 updated_at timestamptz not null default now()
);
create table if not exists public.blacksite_invites (
 id uuid primary key default gen_random_uuid(),
 from_user uuid not null references public.blacksite_profiles(id) on delete cascade,
 to_user uuid not null references public.blacksite_profiles(id) on delete cascade,
 status text not null default 'pending' check (status in ('pending','accepted','declined','expired')),
 created_at timestamptz not null default now(),
 check (from_user <> to_user)
);
create index if not exists blacksite_invites_to_pending_idx on public.blacksite_invites(to_user, created_at desc) where status='pending';
create table if not exists public.blacksite_matches (
 id uuid primary key default gen_random_uuid(),
 player_one uuid not null references public.blacksite_profiles(id) on delete cascade,
 player_two uuid not null references public.blacksite_profiles(id) on delete cascade,
 team_one text not null check (team_one in ('red','blue')),
 team_two text not null check (team_two in ('red','blue')),
 status text not null default 'ready' check (status in ('ready','playing','finished','cancelled')),
 created_at timestamptz not null default now(),
 check (player_one <> player_two),
 check (team_one <> team_two)
);
alter table public.blacksite_profiles enable row level security;
alter table public.blacksite_invites enable row level security;
alter table public.blacksite_matches enable row level security;
create policy "profiles readable by signed in players" on public.blacksite_profiles for select to authenticated using (true);
create policy "players manage own profile" on public.blacksite_profiles for insert to authenticated with check (id = (select auth.uid()));
create policy "players update own profile" on public.blacksite_profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy "players read own invites" on public.blacksite_invites for select to authenticated using ((select auth.uid()) = from_user or (select auth.uid()) = to_user);
create policy "players send invites as themselves" on public.blacksite_invites for insert to authenticated with check ((select auth.uid()) = from_user);
create policy "participants read matches" on public.blacksite_matches for select to authenticated using ((select auth.uid()) = player_one or (select auth.uid()) = player_two);
create or replace function public.respond_blacksite_invite(p_invite_id uuid, p_accept boolean)
returns table(match_id uuid, opponent_nickname text, assigned_team text)
language plpgsql security definer set search_path = public, auth, pg_temp
as $$
declare v_invite public.blacksite_invites%rowtype; v_nick text; v_match uuid; v_team text;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 select * into v_invite from public.blacksite_invites where id=p_invite_id for update;
 if not found or v_invite.to_user <> auth.uid() then raise exception 'Invite not found'; end if;
 if v_invite.status <> 'pending' then raise exception 'Invite is no longer pending'; end if;
 select nickname into v_nick from public.blacksite_profiles where id=v_invite.from_user;
 if not p_accept then
  update public.blacksite_invites set status='declined' where id=p_invite_id;
  return query select null::uuid, v_nick, null::text; return;
 end if;
 v_team := case when random() < 0.5 then 'red' else 'blue' end; v_match := gen_random_uuid();
 insert into public.blacksite_matches(id,player_one,player_two,team_one,team_two,status)
 values(v_match,v_invite.from_user,v_invite.to_user,case when v_team='red' then 'blue' else 'red' end,v_team,'ready');
 update public.blacksite_invites set status='accepted' where id=p_invite_id;
 return query select v_match, v_nick, v_team;
end; $$;
revoke all on function public.respond_blacksite_invite(uuid, boolean) from public;
grant execute on function public.respond_blacksite_invite(uuid, boolean) to authenticated;
grant select, insert, update on public.blacksite_profiles to authenticated;
grant select, insert on public.blacksite_invites to authenticated;
grant select on public.blacksite_matches to authenticated;