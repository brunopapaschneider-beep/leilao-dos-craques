-- Championship foundation: isolated tournament records without changing existing rooms or matches.
begin;

create table if not exists public.championships (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null unique references public.rooms(id) on delete cascade,
  name text not null check (length(btrim(name)) between 2 and 80),
  format text not null default 'round_robin' check (format in ('round_robin')),
  status text not null default 'draft'
    check (status in ('draft','registration','scheduled','in_progress','finished','cancelled')),
  points_win smallint not null default 3 check (points_win >= 0),
  points_draw smallint not null default 1 check (points_draw >= 0),
  points_loss smallint not null default 0 check (points_loss >= 0),
  tie_breakers jsonb not null default '["points","wins","head_to_head","goal_difference","goals_for"]'::jsonb
    check (jsonb_typeof(tie_breakers) = 'array'),
  settings jsonb not null default '{}'::jsonb check (jsonb_typeof(settings) = 'object'),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.championship_entries (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships(id) on delete cascade,
  participant_id uuid not null references public.participants(id) on delete restrict,
  display_name_snapshot text not null,
  club_name_snapshot text,
  seed integer check (seed is null or seed > 0),
  status text not null default 'active' check (status in ('active','withdrawn','disqualified')),
  created_at timestamptz not null default now(),
  constraint championship_entries_championship_id_id_key unique (championship_id,id),
  constraint championship_entries_championship_participant_key unique (championship_id,participant_id)
);

create table if not exists public.championship_rounds (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships(id) on delete cascade,
  round_number integer not null check (round_number > 0),
  status text not null default 'pending' check (status in ('pending','in_progress','completed')),
  scheduled_at timestamptz,
  created_at timestamptz not null default now(),
  constraint championship_rounds_championship_round_key unique (championship_id,round_number),
  constraint championship_rounds_championship_id_id_key unique (championship_id,id)
);

create table if not exists public.championship_fixtures (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships(id) on delete cascade,
  round_id uuid not null,
  home_entry_id uuid not null,
  away_entry_id uuid not null,
  status text not null default 'pending'
    check (status in ('pending','ready','live','finished','cancelled')),
  match_state jsonb,
  match_history jsonb not null default '[]'::jsonb check (jsonb_typeof(match_history) = 'array'),
  match_series jsonb,
  home_score integer check (home_score is null or home_score >= 0),
  away_score integer check (away_score is null or away_score >= 0),
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  constraint championship_fixtures_different_teams check (home_entry_id <> away_entry_id),
  constraint championship_fixtures_round_fk
    foreign key (championship_id,round_id)
    references public.championship_rounds(championship_id,id) on delete cascade,
  constraint championship_fixtures_home_fk
    foreign key (championship_id,home_entry_id)
    references public.championship_entries(championship_id,id) on delete restrict,
  constraint championship_fixtures_away_fk
    foreign key (championship_id,away_entry_id)
    references public.championship_entries(championship_id,id) on delete restrict,
  constraint championship_fixtures_pair_key unique (round_id,home_entry_id,away_entry_id)
);

create index if not exists championship_entries_participant_idx
  on public.championship_entries(participant_id);
create index if not exists championship_rounds_championship_idx
  on public.championship_rounds(championship_id,round_number);
create index if not exists championship_fixtures_round_status_idx
  on public.championship_fixtures(round_id,status);
create index if not exists championship_fixtures_championship_status_idx
  on public.championship_fixtures(championship_id,status);

-- Enforce that each entry belongs to a participant in the championship's room.
create or replace function public.guard_championship_entry_room()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_room_id uuid;
begin
  select c.room_id into v_room_id
  from public.championships c
  where c.id = new.championship_id;

  if v_room_id is null or not exists (
    select 1 from public.participants p
    where p.id = new.participant_id and p.room_id = v_room_id
  ) then
    raise exception 'A equipe precisa pertencer à mesma sala do campeonato.';
  end if;

  if new.display_name_snapshot is null or length(btrim(new.display_name_snapshot)) < 1 then
    raise exception 'O nome da equipe é obrigatório.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_championship_entry_room on public.championship_entries;
create trigger trg_guard_championship_entry_room
before insert or update of championship_id,participant_id,display_name_snapshot
on public.championship_entries
for each row execute function public.guard_championship_entry_room();

-- A team can appear only once in a round, regardless of home/away position.
create or replace function public.guard_championship_round_participation()
returns trigger
language plpgsql
security definer
set search_path = public
as $fn$
begin
  -- Serialize fixture writes per round so concurrent requests cannot schedule
  -- the same team twice in that round.
  perform 1
  from public.championship_rounds r
  where r.id = new.round_id
    and r.championship_id = new.championship_id
  for update;

  if not found then
    raise exception 'Rodada não encontrada neste campeonato.';
  end if;

  if exists (
    select 1
    from public.championship_fixtures f
    where f.round_id = new.round_id
      and f.id <> coalesce(new.id,'00000000-0000-0000-0000-000000000000'::uuid)
      and (
        f.home_entry_id in (new.home_entry_id,new.away_entry_id)
        or f.away_entry_id in (new.home_entry_id,new.away_entry_id)
      )
  ) then
    raise exception 'Cada equipe pode disputar apenas uma partida por rodada.';
  end if;

  return new;
end;
$fn$;

drop trigger if exists trg_guard_championship_round_participation on public.championship_fixtures;
create trigger trg_guard_championship_round_participation
before insert or update of round_id,home_entry_id,away_entry_id
on public.championship_fixtures
for each row execute function public.guard_championship_round_participation();

alter table public.championships enable row level security;
alter table public.championship_entries enable row level security;
alter table public.championship_rounds enable row level security;
alter table public.championship_fixtures enable row level security;

drop policy if exists "room members read championships" on public.championships;
create policy "room members read championships"
on public.championships for select to authenticated
using (public.is_room_member(room_id));

drop policy if exists "room members read championship entries" on public.championship_entries;
create policy "room members read championship entries"
on public.championship_entries for select to authenticated
using (exists (
  select 1 from public.championships c
  where c.id = championship_id and public.is_room_member(c.room_id)
));

drop policy if exists "room members read championship rounds" on public.championship_rounds;
create policy "room members read championship rounds"
on public.championship_rounds for select to authenticated
using (exists (
  select 1 from public.championships c
  where c.id = championship_id and public.is_room_member(c.room_id)
));

drop policy if exists "room members read championship fixtures" on public.championship_fixtures;
create policy "room members read championship fixtures"
on public.championship_fixtures for select to authenticated
using (exists (
  select 1 from public.championships c
  where c.id = championship_id and public.is_room_member(c.room_id)
));

-- No direct authenticated writes: all mutations will go through validated RPCs.
revoke insert, update, delete on public.championships from anon, authenticated;
revoke insert, update, delete on public.championship_entries from anon, authenticated;
revoke insert, update, delete on public.championship_rounds from anon, authenticated;
revoke insert, update, delete on public.championship_fixtures from anon, authenticated;
grant select on public.championships, public.championship_entries,
  public.championship_rounds, public.championship_fixtures to authenticated;

commit;
