-- =====================================================================
-- Headcount 007: one-tap In / Out links + the automatic sub list
-- Safe to run on top of schema.sql and 002–006 (and safe to run twice).
-- =====================================================================

-- ---------- personal links ----------
-- Each player gets one private code. Whoever has the link can answer for that player and nothing else:
-- no login, no email, no other names.
create table if not exists public.player_links (
  player_id  uuid primary key references public.players(id) on delete cascade,
  token      text not null unique default replace(gen_random_uuid()::text, '-', ''),
  created_at timestamptz not null default now()
);
alter table public.player_links enable row level security;   -- no policies: only the functions below can read it
revoke all on public.player_links from anon, authenticated;

-- A captain gets everyone's code (missing ones are made on the spot).
create or replace function public.player_link_codes(t uuid) returns table (player_id uuid, token text)
language plpgsql security definer set search_path = public as $$
begin
  if not is_captain(t) then raise exception 'Only a captain can do this'; end if;
  insert into player_links (player_id) select p.id from players p where p.team_id = t
    on conflict on constraint player_links_pkey do nothing;
  return query select l.player_id, l.token from player_links l join players p on p.id = l.player_id where p.team_id = t;
end $$;

-- A captain can swap one player's link if it got passed around.
create or replace function public.reset_player_link(p uuid) returns text
language plpgsql security definer set search_path = public as $$
declare c text := replace(gen_random_uuid()::text, '-', '');
begin
  if not coalesce(is_captain(player_team(p)), false) then raise exception 'Only a captain can do this'; end if;
  insert into player_links (player_id, token) values (p, c)
    on conflict on constraint player_links_pkey do update set token = excluded.token;
  return c;
end $$;

-- What the link opens: look at the game, and answer if a status is given.
create or replace function public.rsvp(code text, g uuid default null, answer text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pl players; tm teams; gm games; moved boolean := false; st text; n int;
begin
  select p.* into pl from player_links l join players p on p.id = l.player_id where l.token = code;
  if pl.id is null then raise exception 'That link isn''t valid anymore. Ask your captain for a new one.'; end if;
  if answer is not null and answer not in ('in','maybe','out') then raise exception 'Pick In, Maybe or Out'; end if;
  select * into tm from teams where id = pl.team_id;
  if g is not null then
    select * into gm from games where id = g and (home_team_id = tm.id or away_team_id = tm.id)
      and status = 'scheduled' and starts_at > now() - interval '3 hours';
  end if;
  if gm.id is null then      -- played, moved or cancelled: show the next one, but don't answer for it
    moved := g is not null;
    select * into gm from games where (home_team_id = tm.id or away_team_id = tm.id)
      and status = 'scheduled' and starts_at > now() - interval '3 hours'
      and (pl.guest_game is null or id = pl.guest_game) order by starts_at limit 1;
  end if;
  if gm.id is not null and answer is not null and not moved then
    insert into availability (game_id, player_id, status) values (gm.id, pl.id, answer)
      on conflict (game_id, player_id) do update set status = excluded.status, updated_at = now();
  end if;
  if gm.id is not null then
    select status into st from availability where game_id = gm.id and player_id = pl.id;
    select count(*) into n from availability a join players p on p.id = a.player_id where a.game_id = gm.id and p.team_id = tm.id and a.status = 'in';
  end if;
  return jsonb_build_object('first', pl.first_name, 'team', tm.name, 'sport', tm.sport, 'moved', moved,
    'game', case when gm.id is null then null else jsonb_build_object('id', gm.id, 'starts_at', gm.starts_at, 'venue', gm.venue,
      'home', gm.home_team_id = tm.id, 'opp', case when gm.home_team_id = tm.id then gm.away_name else gm.home_name end) end,
    'status', st, 'in', coalesce(n, 0));
end $$;

-- ---------- the sub list: who was asked for which game ----------
create table if not exists public.spare_asks (
  game_id    uuid not null references public.games(id) on delete cascade,
  player_id  uuid not null references public.players(id) on delete cascade,
  team_id    uuid not null references public.teams(id) on delete cascade,
  need       text not null default '' check (char_length(need) <= 40),   -- what they were asked to fill, e.g. "Goalie"
  asked_at   timestamptz not null default now(),
  primary key (game_id, player_id)
);
alter table public.spare_asks enable row level security;
drop policy if exists "spare_asks: read" on public.spare_asks;
drop policy if exists "spare_asks: write" on public.spare_asks;
create policy "spare_asks: read"  on public.spare_asks for select to authenticated using (is_member(team_id));
create policy "spare_asks: write" on public.spare_asks for all to authenticated
  using (is_captain(team_id)) with check (is_captain(team_id) and game_team_ok(game_id, team_id) and player_team(player_id) = team_id);
grant select, insert, update, delete on public.spare_asks to authenticated;
revoke all on public.spare_asks from anon;

revoke all on function public.player_link_codes(uuid), public.reset_player_link(uuid), public.rsvp(text, uuid, text) from public, anon;
grant execute on function public.player_link_codes(uuid), public.reset_player_link(uuid) to authenticated;
grant execute on function public.rsvp(text, uuid, text) to anon, authenticated;
