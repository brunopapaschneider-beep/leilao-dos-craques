begin;

create table if not exists public.championship_byes_v2 (
  id uuid primary key default gen_random_uuid(),
  championship_id uuid not null,
  round_id uuid not null,
  entry_id uuid not null,
  awarded_points smallint not null default 3 check (awarded_points = 3),
  created_at timestamptz not null default now(),
  foreign key (championship_id, round_id)
    references public.championship_rounds_v2(championship_id, id) on delete cascade,
  foreign key (championship_id, entry_id)
    references public.championship_entries_v2(championship_id, id) on delete cascade,
  unique (round_id, entry_id)
);

create index if not exists championship_byes_v2_championship_idx
  on public.championship_byes_v2(championship_id);

alter table public.championship_byes_v2 enable row level security;
drop policy if exists championship_v2_byes_read on public.championship_byes_v2;
create policy championship_v2_byes_read on public.championship_byes_v2
for select to authenticated
using (public.is_championship_member_v2(championship_id));

revoke all on public.championship_byes_v2 from anon, authenticated;
grant select on public.championship_byes_v2 to authenticated;

create or replace function public.generate_championship_schedule_v2(p_championship_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_champ public.championships_v2;
  v_entries uuid[];
  v_work uuid[];
  v_count integer;
  v_size integer;
  v_rounds integer;
  v_round integer;
  v_i integer;
  v_home uuid;
  v_away uuid;
  v_bye uuid;
  v_round_id uuid;
  v_fixture_count integer:=0;
  v_bye_count integer:=0;
  v_round_count integer:=0;
  v_tmp uuid;
  v_existing integer;
begin
  if auth.uid() is null then raise exception 'Faça login para gerar o calendário.'; end if;
  select * into v_champ from public.championships_v2
   where id=p_championship_id for update;
  if not found then raise exception 'Campeonato não encontrado.'; end if;
  if not exists (select 1 from public.championship_members_v2
    where championship_id=v_champ.id and user_id=auth.uid() and role='organizer') then
    raise exception 'Somente o organizador pode gerar o calendário.';
  end if;
  if v_champ.status not in ('registration','scheduled') then
    raise exception 'O calendário não pode ser alterado nesta fase.';
  end if;
  select coalesce(array_agg(e.id order by e.created_at,e.id),'{}'::uuid[])
   into v_entries from public.championship_entries_v2 e
   where e.championship_id=v_champ.id and e.status='active';
  v_count:=coalesce(array_length(v_entries,1),0);
  if v_count<2 then raise exception 'São necessárias pelo menos duas equipes inscritas.'; end if;
  select count(*) into v_existing from public.championship_fixtures_v2
   where championship_id=v_champ.id;
  if v_existing>0 then
    select count(*) into v_round_count from public.championship_rounds_v2
     where championship_id=v_champ.id;
    select count(*) into v_bye_count from public.championship_byes_v2
     where championship_id=v_champ.id;
    return jsonb_build_object('championship_id',v_champ.id,'rounds_created',0,
      'fixtures_created',0,'byes_created',0,'rounds_total',v_round_count,
      'fixtures_total',v_existing,'byes_total',v_bye_count,
      'already_generated',true,'teams_total',v_count);
  end if;
  v_size:=case when mod(v_count,2)=0 then v_count else v_count+1 end;
  v_rounds:=v_size-1;
  v_work:=array_fill(null::uuid,array[v_size]);
  for v_i in 1..v_count loop v_work[v_i]:=v_entries[v_i]; end loop;
  for v_round in 1..v_rounds loop
    insert into public.championship_rounds_v2(championship_id,round_number,status)
    values(v_champ.id,v_round,'pending') returning id into v_round_id;
    v_round_count:=v_round_count+1;
    for v_i in 1..(v_size/2) loop
      v_home:=v_work[v_i];
      v_away:=v_work[v_size-v_i+1];
      if v_home is null or v_away is null then
        v_bye:=coalesce(v_home,v_away);
        if v_bye is not null then
          insert into public.championship_byes_v2(championship_id,round_id,entry_id,awarded_points)
          values(v_champ.id,v_round_id,v_bye,v_champ.points_win);
          v_bye_count:=v_bye_count+1;
        end if;
      else
        if mod(v_round,2)=0 then v_tmp:=v_home; v_home:=v_away; v_away:=v_tmp; end if;
        insert into public.championship_fixtures_v2(
          championship_id,round_id,home_entry_id,away_entry_id,status
        ) values(v_champ.id,v_round_id,v_home,v_away,'pending');
        v_fixture_count:=v_fixture_count+1;
      end if;
    end loop;
    v_tmp:=v_work[v_size];
    for v_i in reverse v_size..3 loop v_work[v_i]:=v_work[v_i-1]; end loop;
    v_work[2]:=v_tmp;
  end loop;
  update public.championships_v2 set status='scheduled',updated_at=now()
   where id=v_champ.id;
  return jsonb_build_object('championship_id',v_champ.id,
    'rounds_created',v_round_count,'fixtures_created',v_fixture_count,
    'byes_created',v_bye_count,'rounds_total',v_round_count,
    'fixtures_total',v_fixture_count,'byes_total',v_bye_count,
    'already_generated',false,'teams_total',v_count);
end;
$$;

create or replace view public.championship_standings_v2
with (security_invoker=true) as
with completed as (
  select f.*,
    case when f.match_series is not null then coalesce((f.match_series->'wins'->>(
      select e.participant_id::text from public.championship_entries_v2 e where e.id=f.home_entry_id
    ))::integer,0) else null end as home_series_wins,
    case when f.match_series is not null then coalesce((f.match_series->'wins'->>(
      select e.participant_id::text from public.championship_entries_v2 e where e.id=f.away_entry_id
    ))::integer,0) else null end as away_series_wins
  from public.championship_fixtures_v2 f
  where f.status='finished' and f.home_score is not null and f.away_score is not null
),
fixture_stats as (
  select e.id entry_id,e.championship_id,e.participant_id,e.display_name_snapshot,
    e.club_name_snapshot,e.seed,
    count(c.id)::integer played,
    count(c.id) filter (where case when c.match_series is null
      then c.home_score>c.away_score else c.home_series_wins>c.away_series_wins end)::integer wins,
    count(c.id) filter (where case when c.match_series is null
      then c.home_score=c.away_score else c.home_series_wins=c.away_series_wins end)::integer draws,
    count(c.id) filter (where case when c.match_series is null
      then c.home_score<c.away_score else c.home_series_wins<c.away_series_wins end)::integer losses,
    coalesce(sum(c.home_score),0)::integer goals_for,
    coalesce(sum(c.away_score),0)::integer goals_against
  from public.championship_entries_v2 e
  left join completed c on c.home_entry_id=e.id
  where e.status='active'
  group by e.id,e.championship_id,e.participant_id,e.display_name_snapshot,e.club_name_snapshot,e.seed
  union all
  select e.id,e.championship_id,e.participant_id,e.display_name_snapshot,
    e.club_name_snapshot,e.seed,
    count(c.id)::integer,
    count(c.id) filter (where case when c.match_series is null
      then c.away_score>c.home_score else c.away_series_wins>c.home_series_wins end)::integer,
    count(c.id) filter (where case when c.match_series is null
      then c.away_score=c.home_score else c.away_series_wins=c.home_series_wins end)::integer,
    count(c.id) filter (where case when c.match_series is null
      then c.away_score<c.home_score else c.away_series_wins<c.home_series_wins end)::integer,
    coalesce(sum(c.away_score),0)::integer,
    coalesce(sum(c.home_score),0)::integer
  from public.championship_entries_v2 e
  left join completed c on c.away_entry_id=e.id
  where e.status='active'
  group by e.id,e.championship_id,e.participant_id,e.display_name_snapshot,e.club_name_snapshot,e.seed
),
bye_stats as (
  select b.entry_id,b.championship_id,count(*)::integer administrative_wins,
    sum(b.awarded_points)::integer bye_points
  from public.championship_byes_v2 b
  group by b.entry_id,b.championship_id
),
totals as (
  select p.entry_id,p.championship_id,p.participant_id,p.display_name_snapshot,
    p.club_name_snapshot,p.seed,
    sum(p.played)::integer played,
    (sum(p.wins)+coalesce(max(b.administrative_wins),0))::integer wins,
    sum(p.draws)::integer draws,sum(p.losses)::integer losses,
    sum(p.goals_for)::integer goals_for,sum(p.goals_against)::integer goals_against,
    (sum(p.wins)*c.points_win+sum(p.draws)*c.points_draw+sum(p.losses)*c.points_loss
      +coalesce(max(b.bye_points),0))::integer points,
    (sum(p.goals_for)-sum(p.goals_against))::integer goal_difference,
    coalesce(max(b.administrative_wins),0)::integer administrative_wins
  from fixture_stats p
  join public.championships_v2 c on c.id=p.championship_id
  left join bye_stats b on b.entry_id=p.entry_id and b.championship_id=p.championship_id
  group by p.entry_id,p.championship_id,p.participant_id,p.display_name_snapshot,
    p.club_name_snapshot,p.seed,c.points_win,c.points_draw,c.points_loss
)
select t.entry_id,t.championship_id,t.participant_id,t.display_name_snapshot,
  t.club_name_snapshot,t.seed,t.played,t.wins,t.draws,t.losses,t.goals_for,
  t.goals_against,t.points,t.goal_difference,
  rank() over(partition by t.championship_id order by t.points desc,t.wins desc,
    t.goal_difference desc,t.goals_for desc,t.seed nulls last)::integer position,
  t.administrative_wins
from totals t;

grant select on public.championship_standings_v2 to authenticated;
revoke all on function public.generate_championship_schedule_v2(uuid) from public,anon;
grant execute on function public.generate_championship_schedule_v2(uuid) to authenticated;
notify pgrst,'reload schema';
commit;