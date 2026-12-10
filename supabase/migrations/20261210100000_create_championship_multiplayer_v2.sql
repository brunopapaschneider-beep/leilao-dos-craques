begin;

create table if not exists public.championships_v2 (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 80),
  invite_code text not null unique check (invite_code ~ '^[A-Z0-9]{8}$'),
  format text not null default 'round_robin' check (format = 'round_robin'),
  status text not null default 'registration'
    check (status in ('registration','scheduled','in_progress','finished','cancelled')),
  points_win smallint not null default 3 check (points_win >= 0),
  points_draw smallint not null default 1 check (points_draw >= 0),
  points_loss smallint not null default 0 check (points_loss >= 0),
  tie_breakers jsonb not null default '["points","wins","head_to_head","goal_difference","goals_for"]'::jsonb
    check (jsonb_typeof(tie_breakers)='array'),
  settings jsonb not null default '{}'::jsonb check (jsonb_typeof(settings)='object'),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.championship_members_v2 (
  championship_id uuid not null references public.championships_v2(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'manager' check (role in ('organizer','manager')),
  joined_at timestamptz not null default now(),
  primary key (championship_id,user_id)
);

create table if not exists public.championship_entries_v2 (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships_v2(id) on delete cascade,
  participant_id uuid not null references public.participants(id) on delete restrict,
  source_room_id uuid not null references public.rooms(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  display_name_snapshot text not null,
  club_name_snapshot text,
  seed integer check (seed is null or seed > 0),
  status text not null default 'active' check (status in ('active','withdrawn','disqualified')),
  created_at timestamptz not null default now(),
  unique (championship_id,participant_id),
  unique (championship_id,id)
);

create table if not exists public.championship_rounds_v2 (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships_v2(id) on delete cascade,
  round_number integer not null check (round_number > 0),
  status text not null default 'pending' check (status in ('pending','in_progress','completed')),
  scheduled_at timestamptz,
  created_at timestamptz not null default now(),
  unique (championship_id,round_number),
  unique (championship_id,id)
);

create table if not exists public.championship_fixtures_v2 (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null references public.championships_v2(id) on delete cascade,
  round_id uuid not null,
  home_entry_id uuid not null,
  away_entry_id uuid not null,
  status text not null default 'pending'
    check (status in ('pending','ready','live','finished','cancelled')),
  match_state jsonb,
  match_history jsonb not null default '[]'::jsonb check (jsonb_typeof(match_history)='array'),
  match_series jsonb,
  home_score integer check (home_score is null or home_score >= 0),
  away_score integer check (away_score is null or away_score >= 0),
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  check (home_entry_id <> away_entry_id),
  foreign key (championship_id,round_id)
    references public.championship_rounds_v2(championship_id,id) on delete cascade,
  foreign key (championship_id,home_entry_id)
    references public.championship_entries_v2(championship_id,id) on delete restrict,
  foreign key (championship_id,away_entry_id)
    references public.championship_entries_v2(championship_id,id) on delete restrict,
  unique (round_id,home_entry_id,away_entry_id)
);

create index if not exists championship_entries_v2_participant_idx
  on public.championship_entries_v2(participant_id);
create index if not exists championship_fixtures_v2_round_status_idx
  on public.championship_fixtures_v2(round_id,status);
create index if not exists championship_fixtures_v2_champ_status_idx
  on public.championship_fixtures_v2(championship_id,status);

create or replace function public.is_championship_member_v2(p_championship_id uuid)
returns boolean language sql stable security definer set search_path=public as $$
  select exists (
    select 1 from public.championship_members_v2 m
    where m.championship_id=p_championship_id and m.user_id=auth.uid()
  );
$$;

create or replace function public.create_championship_v2(p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_id uuid;
  v_code text;
begin
  if auth.uid() is null then raise exception 'Faça login para criar o campeonato.'; end if;
  if p_name is null or length(btrim(p_name)) not between 2 and 80 then
    raise exception 'O nome deve ter entre 2 e 80 caracteres.';
  end if;
  loop
    v_code := upper(substr(encode(gen_random_bytes(8),'hex'),1,8));
    exit when not exists (select 1 from public.championships_v2 c where c.invite_code=v_code);
  end loop;
  insert into public.championships_v2(name,invite_code,created_by)
  values(btrim(p_name),v_code,auth.uid()) returning id into v_id;
  insert into public.championship_members_v2(championship_id,user_id,role)
  values(v_id,auth.uid(),'organizer');
  return jsonb_build_object('championship_id',v_id,'invite_code',v_code,'status','registration');
end;
$$;

create or replace function public.join_championship_v2(p_invite_code text,p_participant_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_champ public.championships_v2;
  v_part public.participants;
  v_entry_id uuid;
begin
  if auth.uid() is null then raise exception 'Faça login para inscrever seu clube.'; end if;
  select * into v_champ from public.championships_v2
   where invite_code=upper(btrim(p_invite_code)) for update;
  if not found then raise exception 'Código de convite inválido.'; end if;
  if v_champ.status<>'registration' then raise exception 'As inscrições estão encerradas.'; end if;
  select * into v_part from public.participants
   where id=p_participant_id and user_id=auth.uid();
  if not found then raise exception 'Você só pode inscrever um clube vinculado à sua conta.'; end if;
  if exists (select 1 from public.championship_entries_v2
             where championship_id=v_champ.id and participant_id=v_part.id) then
    raise exception 'Este clube já está inscrito neste campeonato.';
  end if;
  insert into public.championship_members_v2(championship_id,user_id,role)
  values(v_champ.id,auth.uid(),'manager')
  on conflict (championship_id,user_id) do nothing;
  insert into public.championship_entries_v2(
    championship_id,participant_id,source_room_id,user_id,
    display_name_snapshot,club_name_snapshot,status
  ) values (
    v_champ.id,v_part.id,v_part.room_id,auth.uid(),
    v_part.display_name,v_part.club_name,'active'
  ) returning id into v_entry_id;
  return jsonb_build_object('championship_id',v_champ.id,'entry_id',v_entry_id,
    'club_name',v_part.club_name,'status','active');
end;
$$;

alter table public.championships_v2 enable row level security;
alter table public.championship_members_v2 enable row level security;
alter table public.championship_entries_v2 enable row level security;
alter table public.championship_rounds_v2 enable row level security;
alter table public.championship_fixtures_v2 enable row level security;

drop policy if exists championship_v2_member_read on public.championships_v2;
create policy championship_v2_member_read on public.championships_v2
for select to authenticated using (public.is_championship_member_v2(id));

drop policy if exists championship_v2_members_read on public.championship_members_v2;
create policy championship_v2_members_read on public.championship_members_v2
for select to authenticated using (public.is_championship_member_v2(championship_id));

drop policy if exists championship_v2_entries_read on public.championship_entries_v2;
create policy championship_v2_entries_read on public.championship_entries_v2
for select to authenticated using (public.is_championship_member_v2(championship_id));

drop policy if exists championship_v2_rounds_read on public.championship_rounds_v2;
create policy championship_v2_rounds_read on public.championship_rounds_v2
for select to authenticated using (public.is_championship_member_v2(championship_id));

drop policy if exists championship_v2_fixtures_read on public.championship_fixtures_v2;
create policy championship_v2_fixtures_read on public.championship_fixtures_v2
for select to authenticated using (public.is_championship_member_v2(championship_id));

revoke all on function public.is_championship_member_v2(uuid) from public,anon;
grant execute on function public.is_championship_member_v2(uuid) to authenticated;
revoke all on function public.create_championship_v2(text) from public,anon;
revoke all on function public.join_championship_v2(text,uuid) from public,anon;
grant execute on function public.create_championship_v2(text) to authenticated;
grant execute on function public.join_championship_v2(text,uuid) to authenticated;

revoke insert,update,delete on public.championships_v2,public.championship_members_v2,
  public.championship_entries_v2,public.championship_rounds_v2,public.championship_fixtures_v2
from anon,authenticated;
grant select on public.championships_v2,public.championship_members_v2,
  public.championship_entries_v2,public.championship_rounds_v2,public.championship_fixtures_v2
to authenticated;

notify pgrst,'reload schema';
commit;