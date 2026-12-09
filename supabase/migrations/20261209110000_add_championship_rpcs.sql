-- Championship RPCs: organizer-controlled creation, enrollment and deterministic round-robin schedule.
begin;

create or replace function public.create_championship(
  p_room_id uuid,
  p_name text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_host public.participants;
  v_room public.rooms;
  v_championship public.championships;
begin
  if auth.uid() is null then
    raise exception 'Faça login para criar o campeonato.';
  end if;

  select * into v_host
  from public.participants
  where room_id = p_room_id and user_id = auth.uid() and is_host = true
  limit 1;

  if not found then
    raise exception 'Somente o organizador da sala pode criar o campeonato.';
  end if;

  select * into v_room
  from public.rooms
  where id = p_room_id
  for update;

  if not found then
    raise exception 'Sala não encontrada.';
  end if;

  if v_room.status <> 'waiting' then
    raise exception 'O campeonato deve ser criado antes do início do leilão.';
  end if;

  insert into public.championships(room_id,name,created_by,status)
  values(p_room_id,btrim(p_name),auth.uid(),'registration')
  returning * into v_championship;

  return jsonb_build_object(
    'championship_id',v_championship.id,
    'room_id',v_championship.room_id,
    'name',v_championship.name,
    'status',v_championship.status
  );
exception
  when unique_violation then
    raise exception 'Esta sala já possui um campeonato cadastrado.';
end;
$$;

create or replace function public.register_championship_entries(
  p_championship_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_champ public.championships;
  v_host public.participants;
  v_inserted integer := 0;
  v_total integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Faça login para inscrever as equipes.';
  end if;

  select * into v_champ
  from public.championships
  where id = p_championship_id
  for update;

  if not found then
    raise exception 'Campeonato não encontrado.';
  end if;

  select * into v_host
  from public.participants
  where room_id = v_champ.room_id
    and user_id = auth.uid()
    and is_host = true
  limit 1;

  if not found then
    raise exception 'Somente o organizador da sala pode inscrever as equipes.';
  end if;

  if v_champ.status not in ('registration','draft') then
    raise exception 'As inscrições deste campeonato já foram encerradas.';
  end if;

  insert into public.championship_entries(
    championship_id,participant_id,display_name_snapshot,club_name_snapshot,seed,status
  )
  select
    v_champ.id,p.id,p.display_name,p.club_name,
    row_number() over(order by p.created_at,p.id)::integer,'active'
  from public.participants p
  where p.room_id = v_champ.room_id
  on conflict (championship_id,participant_id) do nothing;

  get diagnostics v_inserted = row_count;

  select count(*) into v_total
  from public.championship_entries
  where championship_id = v_champ.id and status = 'active';

  return jsonb_build_object(
    'championship_id',v_champ.id,
    'entries_added',v_inserted,
    'entries_total',v_total
  );
end;
$$;

create or replace function public.generate_championship_schedule(
  p_championship_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_champ public.championships;
  v_host public.participants;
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
  v_fixture_count integer := 0;
  v_round_count integer := 0;
  v_tmp uuid;
  v_existing integer;
begin
  if auth.uid() is null then
    raise exception 'Faça login para gerar o calendário.';
  end if;

  select * into v_champ
  from public.championships
  where id = p_championship_id
  for update;

  if not found then
    raise exception 'Campeonato não encontrado.';
  end if;

  select * into v_host
  from public.participants
  where room_id = v_champ.room_id
    and user_id = auth.uid()
    and is_host = true
  limit 1;

  if not found then
    raise exception 'Somente o organizador da sala pode gerar o calendário.';
  end if;

  if v_champ.status not in ('registration','draft','scheduled') then
    raise exception 'O calendário não pode ser alterado nesta fase do campeonato.';
  end if;

  select coalesce(array_agg(e.id order by e.seed nulls last,e.display_name_snapshot,e.id),'{}'::uuid[])
  into v_entries
  from public.championship_entries e
  where e.championship_id = v_champ.id and e.status = 'active';

  v_count := coalesce(array_length(v_entries,1),0);
  if v_count < 2 then
    raise exception 'São necessárias pelo menos duas equipes inscritas.';
  end if;

  select count(*) into v_existing
  from public.championship_fixtures
  where championship_id = v_champ.id;

  if v_existing > 0 then
    select count(*) into v_round_count
    from public.championship_rounds
    where championship_id = v_champ.id;

    return jsonb_build_object(
      'championship_id',v_champ.id,
      'rounds_created',0,
      'fixtures_created',0,
      'rounds_total',v_round_count,
      'fixtures_total',v_existing,
      'already_generated',true
    );
  end if;

  v_size := case when mod(v_count,2)=0 then v_count else v_count+1 end;
  v_rounds := v_size-1;
  v_work := array_fill(null::uuid,array[v_size]);

  for v_i in 1..v_count loop
    v_work[v_i] := v_entries[v_i];
  end loop;

  for v_round in 1..v_rounds loop
    insert into public.championship_rounds(championship_id,round_number,status)
    values(v_champ.id,v_round,'pending')
    returning id into v_round_id;
    v_round_count := v_round_count+1;

    for v_i in 1..(v_size/2) loop
      v_home := v_work[v_i];
      v_away := v_work[v_size-v_i+1];

      if v_home is not null and v_away is not null then
        if mod(v_round,2)=0 then
          v_tmp := v_home;
          v_home := v_away;
          v_away := v_tmp;
        end if;

        insert into public.championship_fixtures(
          championship_id,round_id,home_entry_id,away_entry_id,status
        ) values (
          v_champ.id,v_round_id,v_home,v_away,'pending'
        );
        v_fixture_count := v_fixture_count+1;
      end if;
    end loop;

    -- Keep the first team fixed; rotate the remaining teams clockwise.
    v_tmp := v_work[v_size];
    for v_i in reverse v_size..3 loop
      v_work[v_i] := v_work[v_i-1];
    end loop;
    v_work[2] := v_tmp;
  end loop;

  update public.championships
  set status = 'scheduled', updated_at = now()
  where id = v_champ.id;

  return jsonb_build_object(
    'championship_id',v_champ.id,
    'rounds_created',v_round_count,
    'fixtures_created',v_fixture_count,
    'rounds_total',v_round_count,
    'fixtures_total',v_fixture_count,
    'already_generated',false,
    'teams_total',v_count
  );
end;
$$;

revoke all on function public.create_championship(uuid,text) from public,anon;
revoke all on function public.register_championship_entries(uuid) from public,anon;
revoke all on function public.generate_championship_schedule(uuid) from public,anon;
grant execute on function public.create_championship(uuid,text) to authenticated;
grant execute on function public.register_championship_entries(uuid) to authenticated;
grant execute on function public.generate_championship_schedule(uuid) to authenticated;

commit;
