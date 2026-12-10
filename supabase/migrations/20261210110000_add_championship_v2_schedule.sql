begin;

create or replace function public.guard_championship_v2_round_participation()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  perform 1 from public.championship_rounds_v2 r
   where r.id=new.round_id and r.championship_id=new.championship_id for update;
  if not found then raise exception 'Rodada não encontrada neste campeonato.'; end if;
  if exists (
    select 1 from public.championship_fixtures_v2 f
    where f.round_id=new.round_id
      and f.id<>coalesce(new.id,'00000000-0000-0000-0000-000000000000'::uuid)
      and (f.home_entry_id in (new.home_entry_id,new.away_entry_id)
        or f.away_entry_id in (new.home_entry_id,new.away_entry_id))
  ) then raise exception 'Cada equipe pode disputar apenas uma partida por rodada.'; end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_championship_v2_round_participation on public.championship_fixtures_v2;
create trigger trg_guard_championship_v2_round_participation
before insert or update of round_id,home_entry_id,away_entry_id
on public.championship_fixtures_v2
for each row execute function public.guard_championship_v2_round_participation();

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
  v_round_id uuid;
  v_fixture_count integer:=0;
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
    return jsonb_build_object('championship_id',v_champ.id,'rounds_created',0,
      'fixtures_created',0,'rounds_total',v_round_count,'fixtures_total',v_existing,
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
      v_home:=v_work[v_i]; v_away:=v_work[v_size-v_i+1];
      if v_home is not null and v_away is not null then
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
    'rounds_total',v_round_count,'fixtures_total',v_fixture_count,
    'already_generated',false,'teams_total',v_count);
end;
$$;

revoke all on function public.generate_championship_schedule_v2(uuid) from public,anon;
grant execute on function public.generate_championship_schedule_v2(uuid) to authenticated;
revoke all on function public.guard_championship_v2_round_participation() from public,anon,authenticated;
notify pgrst,'reload schema';
commit;