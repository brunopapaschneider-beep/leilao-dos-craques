begin;

create or replace view public.championship_standings
with (security_invoker = true)
as
with finished as (
  select f.championship_id,f.home_entry_id,f.away_entry_id,
         f.home_score,f.away_score
  from public.championship_fixtures f
  where f.status = 'finished'
    and f.home_score is not null
    and f.away_score is not null
),
entry_totals as (
  select
    e.id as entry_id,
    e.championship_id,
    e.participant_id,
    e.display_name_snapshot,
    e.club_name_snapshot,
    e.seed,
    count(f.home_entry_id)::integer as played,
    count(*) filter (where f.home_entry_id is not null and f.home_score > f.away_score)::integer as wins_home,
    count(*) filter (where f.home_entry_id is not null and f.home_score = f.away_score)::integer as draws_home,
    count(*) filter (where f.home_entry_id is not null and f.home_score < f.away_score)::integer as losses_home,
    coalesce(sum(f.home_score),0)::integer as goals_for_home,
    coalesce(sum(f.away_score),0)::integer as goals_against_home
  from public.championship_entries e
  left join finished f on f.home_entry_id=e.id
  where e.status='active'
  group by e.id,e.championship_id,e.participant_id,e.display_name_snapshot,e.club_name_snapshot,e.seed

  union all

  select
    e.id,e.championship_id,e.participant_id,e.display_name_snapshot,e.club_name_snapshot,e.seed,
    count(f.away_entry_id)::integer,
    count(*) filter (where f.away_entry_id is not null and f.away_score > f.home_score)::integer,
    count(*) filter (where f.away_entry_id is not null and f.away_score = f.home_score)::integer,
    count(*) filter (where f.away_entry_id is not null and f.away_score < f.home_score)::integer,
    coalesce(sum(f.away_score),0)::integer,
    coalesce(sum(f.home_score),0)::integer
  from public.championship_entries e
  left join finished f on f.away_entry_id=e.id
  where e.status='active'
  group by e.id,e.championship_id,e.participant_id,e.display_name_snapshot,e.club_name_snapshot,e.seed
),
totals as (
  select
    et.entry_id,et.championship_id,et.participant_id,et.display_name_snapshot,
    et.club_name_snapshot,et.seed,
    sum(et.played)::integer as played,
    sum(et.wins_home)::integer as wins,
    sum(et.draws_home)::integer as draws,
    sum(et.losses_home)::integer as losses,
    sum(et.goals_for_home)::integer as goals_for,
    sum(et.goals_against_home)::integer as goals_against,
    (sum(et.wins_home) * c.points_win + sum(et.draws_home) * c.points_draw
      + sum(et.losses_home) * c.points_loss)::integer as points,
    (sum(et.goals_for_home)-sum(et.goals_against_home))::integer as goal_difference,
    c.points_win
  from entry_totals et
  join public.championships c on c.id=et.championship_id
  group by et.entry_id,et.championship_id,et.participant_id,et.display_name_snapshot,
           et.club_name_snapshot,et.seed,c.points_win,c.points_draw,c.points_loss
),
head_to_head as (
  select
    t.entry_id,
    coalesce(sum(case
      when f.home_entry_id=t.entry_id and f.home_score>f.away_score then c.points_win
      when f.home_entry_id=t.entry_id and f.home_score=f.away_score then c.points_draw
      when f.away_entry_id=t.entry_id and f.away_score>f.home_score then c.points_win
      when f.away_entry_id=t.entry_id and f.away_score=f.home_score then c.points_draw
      else c.points_loss
    end),0)::integer as h2h_points,
    coalesce(sum(case when f.home_entry_id=t.entry_id
      then f.home_score-f.away_score else f.away_score-f.home_score end),0)::integer as h2h_goal_difference,
    coalesce(sum(case when f.home_entry_id=t.entry_id
      then f.home_score else f.away_score end),0)::integer as h2h_goals_for
  from totals t
  join public.championships c on c.id=t.championship_id
  join finished f
    on f.championship_id=t.championship_id
   and (f.home_entry_id=t.entry_id or f.away_entry_id=t.entry_id)
  join totals opponent
    on opponent.championship_id=t.championship_id
   and opponent.entry_id=case when f.home_entry_id=t.entry_id then f.away_entry_id else f.home_entry_id end
   and opponent.points=t.points
   and opponent.wins=t.wins
  group by t.entry_id
)
select
  t.championship_id,t.entry_id,t.participant_id,
  t.display_name_snapshot,t.club_name_snapshot,t.seed,
  t.played,t.wins,t.draws,t.losses,
  t.goals_for,t.goals_against,t.goal_difference,t.points,
  coalesce(h.h2h_points,0)::integer as head_to_head_points,
  coalesce(h.h2h_goal_difference,0)::integer as head_to_head_goal_difference,
  coalesce(h.h2h_goals_for,0)::integer as head_to_head_goals_for,
  case when t.played=0 then 0::numeric
       else round((t.points::numeric/(t.played*t.points_win))*100,2)
  end as points_percentage,
  rank() over (
    partition by t.championship_id
    order by t.points desc,t.wins desc,
      coalesce(h.h2h_points,0) desc,
      coalesce(h.h2h_goal_difference,0) desc,
      coalesce(h.h2h_goals_for,0) desc,
      t.goal_difference desc,t.goals_for desc
  )::integer as position
from totals t
left join head_to_head h on h.entry_id=t.entry_id;

grant select on public.championship_standings to authenticated;

commit;