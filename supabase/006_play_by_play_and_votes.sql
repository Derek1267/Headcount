-- =====================================================================
-- Headcount 006: play-by-play from live scoring + team vote for play of the season
-- Safe to run once on top of schema.sql and 002–005.
-- =====================================================================

-- Play-by-play saved when a captain finishes a live game. One row per team per game.
create table if not exists public.game_events (
  game_id  uuid not null references public.games(id) on delete cascade,
  team_id  uuid not null references public.teams(id) on delete cascade,
  data     jsonb not null default '{}'::jsonb,          -- {"per":["1st","2nd",...],"ev":[...]}
  primary key (game_id, team_id)
);
alter table public.game_events enable row level security;

-- teammates can read it; only captains write it, and only for games their team played
create policy "game_events: read"  on public.game_events for select to authenticated using (is_member(team_id));
create policy "game_events: write" on public.game_events for all to authenticated
  using (is_captain(team_id)) with check (is_captain(team_id) and game_team_ok(game_id, team_id));

-- Play of the season: each player gets one vote per season (a nominee + a short note).
create table if not exists public.play_votes (
  team_id     uuid not null references public.teams(id) on delete cascade,
  season      text not null check (char_length(season) between 1 and 60),
  voter_id    uuid not null references public.players(id) on delete cascade,
  nominee_id  uuid not null references public.players(id) on delete cascade,
  note        text check (note is null or char_length(note) <= 28),
  primary key (team_id, season, voter_id)
);
alter table public.play_votes enable row level security;

-- teammates see the votes; you can only cast, change or take back your own,
-- and only for someone on your own team
create policy "play_votes: read" on public.play_votes for select to authenticated using (is_member(team_id));
create policy "play_votes: vote" on public.play_votes for all to authenticated
  using (is_my_player(voter_id))
  with check (is_my_player(voter_id) and player_team(voter_id) = team_id and player_team(nominee_id) = team_id);

grant select, insert, update, delete on public.game_events, public.play_votes to authenticated;
revoke all on public.game_events, public.play_votes from anon;
