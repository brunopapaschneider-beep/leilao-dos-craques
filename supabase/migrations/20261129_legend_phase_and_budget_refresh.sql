-- Leilão dos Craques: novos orçamentos, fase das lendas e limite por participante.
-- Aplicar no Supabase SQL Editor depois de integrar esta migration ao projeto.


begin;
-- Dependencias do leilao: turno, resposta a sobrelance e limites privados.
alter table public.rooms add column if not exists draw_turn_participant_id uuid;
alter table public.auction_lots
  add column if not exists awaiting_response_from uuid,
  add column if not exists awaiting_response_at timestamptz;

create table if not exists public.lot_proxy_settings (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.auction_lots(id) on delete cascade,
  participant_id uuid not null references public.participants(id) on delete cascade,
  max_bid numeric(12,2),
  increment numeric(12,2) not null default 1 check (increment >= 1),
  bid_mode text not null default 'automatic' check (bid_mode in ('automatic','manual')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (lot_id, participant_id),
  check (max_bid is null or max_bid >= 1)
);

alter table public.lot_proxy_settings enable row level security;
drop policy if exists "participants read own lot proxy settings" on public.lot_proxy_settings;
create policy "participants read own lot proxy settings"
  on public.lot_proxy_settings for select to authenticated
  using (exists (
    select 1 from public.participants p
    where p.id = participant_id and p.user_id = auth.uid()
  ));
revoke all on public.lot_proxy_settings from anon, authenticated;
grant select on public.lot_proxy_settings to authenticated;

-- Orçamento persistido por sala. Preserva o valor histórico dos participantes.
alter table public.rooms
  add column if not exists budget numeric(12,2);

update public.rooms r
set budget = coalesce(
  (select p.budget from public.participants p
   where p.room_id = r.id and p.is_host
   order by p.created_at limit 1),
  (select max(p.budget) from public.participants p where p.room_id = r.id),
  1000
)
where r.budget is null;

alter table public.rooms
  alter column budget set default 250,
  alter column budget set not null;

-- Orçamentos: preserva valores de salas antigas, mas novas salas só aceitam a lista atual.
alter table public.rooms alter column budget set default 250;
alter table public.participants alter column budget set default 250;

alter table public.rooms drop constraint if exists rooms_budget_allowed;
alter table public.rooms
  add constraint rooms_budget_allowed
  check (budget in (150, 200, 250, 500, 750, 1000));

create or replace function public.create_auction_room(
  p_name text, p_budget numeric, p_increment numeric, p_player_limit numeric
)
returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  v_room public.rooms;
  v_part public.participants;
  v_code text;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;
  if p_name is null or length(trim(p_name)) < 2
     or p_budget is null or p_budget not in (250, 500, 750, 1000)
     or p_increment is null or p_increment <= 0
     or p_player_limit is null or p_player_limit <= 0
     or p_player_limit > p_budget then
    raise exception 'Dados inválidos: confira nome, orçamento e teto individual.';
  end if;

  v_code := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
  insert into public.rooms(room_code, host_user_id, increment, budget)
  values(v_code, auth.uid(), p_increment, p_budget)
  returning * into v_room;

  insert into public.participants(room_id, user_id, display_name, is_host, budget, max_bid)
  values(v_room.id, auth.uid(), trim(p_name), true, p_budget, p_player_limit)
  returning * into v_part;

  return jsonb_build_object(
    'room_id', v_room.id,
    'room_code', v_code,
    'participant_id', v_part.id,
    'budget', p_budget
  );
end;
$$;


-- A entrada em salas antigas continua possível, mesmo com orçamentos legados.
-- O teto privado inicial é limitado ao orçamento real da sala.
create or replace function public.join_auction_room(
  p_code text, p_name text, p_budget numeric, p_limit numeric
)
returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  v_room public.rooms;
  v_part public.participants;
  v_limit numeric;
begin
  if auth.uid() is null then raise exception 'Faça login primeiro.'; end if;

  select * into v_room
  from public.rooms
  where room_code = upper(trim(p_code)) and status = 'waiting'
  for update;

  if not found then raise exception 'Sala não encontrada ou já iniciada.'; end if;
  if (select count(*) from public.participants where room_id = v_room.id) >= 2 then
    raise exception 'Sala cheia.';
  end if;
  if p_name is null or length(trim(p_name)) < 2 or p_limit is null or p_limit <= 0 then
    raise exception 'Dados inválidos: confira nome e teto individual.';
  end if;

  v_limit := least(p_limit, v_room.budget);

  insert into public.participants(room_id, user_id, display_name, budget, max_bid)
  values(v_room.id, auth.uid(), trim(p_name), v_room.budget, v_limit)
  returning * into v_part;

  return jsonb_build_object(
    'room_id', v_room.id,
    'participant_id', v_part.id,
    'budget', v_room.budget
  );
end;
$$;

-- A coluna é adicionada sem apagar classificações já existentes no catálogo.
alter table public.player_catalog
  add column if not exists is_legend boolean;
update public.player_catalog set is_legend = false where is_legend is null;
alter table public.player_catalog
  alter column is_legend set default false,
  alter column is_legend set not null;

alter table public.auction_lots
  add column if not exists is_legend boolean;
update public.auction_lots l
set is_legend = coalesce(c.is_legend, false)
from public.player_catalog c
where l.player_id = c.id;
update public.auction_lots l
set is_legend = c.is_legend
from public.player_catalog c
where lower(trim(l.player_name)) = lower(trim(c.player_name))
  and l.player_id is null;
update public.auction_lots set is_legend = false where is_legend is null;
alter table public.auction_lots
  alter column is_legend set default false,
  alter column is_legend set not null;

-- Desativa a trava antes do backfill: elencos históricos podem ter mais de 3 lendas.
drop trigger if exists trg_guard_legend_roster_limit on public.roster;

alter table public.roster
  add column if not exists is_legend boolean;
update public.roster r
set is_legend = coalesce(c.is_legend, false)
from public.player_catalog c
where lower(trim(r.player_name)) = lower(trim(c.player_name));
update public.roster set is_legend = false where is_legend is null;
alter table public.roster
  alter column is_legend set default false,
  alter column is_legend set not null;

-- Salas antigas que já tiveram lotes começam na fase normal; salas novas começam em lendas.
alter table public.rooms add column if not exists auction_phase text;
update public.rooms r
set auction_phase = case
  when exists (select 1 from public.auction_lots l where l.room_id = r.id)
    or exists (select 1 from public.roster t where t.room_id = r.id)
    then 'players'
  else 'legends'
end
where auction_phase is null;
alter table public.rooms
  alter column auction_phase set default 'legends',
  alter column auction_phase set not null;
alter table public.rooms drop constraint if exists rooms_auction_phase_check;
alter table public.rooms
  add constraint rooms_auction_phase_check
  check (auction_phase in ('legends', 'players'));

-- Mantém o sinalizador de lenda sincronizado com o catálogo no lote.
create or replace function public.sync_auction_lot_legend()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_legend boolean;
begin
  select c.is_legend into v_legend
  from public.player_catalog c
  where (new.player_id is not null and c.id = new.player_id)
     or lower(trim(c.player_name)) = lower(trim(new.player_name))
  order by case when c.id = new.player_id then 0 else 1 end
  limit 1;
  if found then new.is_legend := coalesce(v_legend, false); end if;
  return new;
end;
$$;

drop trigger if exists trg_sync_auction_lot_legend on public.auction_lots;
create trigger trg_sync_auction_lot_legend
before insert or update of player_id, player_name, is_legend
on public.auction_lots
for each row execute function public.sync_auction_lot_legend();

-- A trava final no roster impede que qualquer fluxo ultrapasse três lendas.
create or replace function public.guard_legend_roster_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_legend boolean;
  v_count integer;
  v_exclude_id uuid;
begin
  if tg_op = 'UPDATE' then
    v_exclude_id := old.id;
    -- Preserva linhas lendárias históricas já existentes no mesmo elenco.
    -- A trava vale para novas contratações, não para revalidar o passado.
    if old.is_legend is true
       and new.is_legend is true
       and old.room_id = new.room_id
       and old.participant_id = new.participant_id then
      return new;
    end if;
  end if;

  select c.is_legend into v_legend
  from public.player_catalog c
  where lower(trim(c.player_name)) = lower(trim(new.player_name))
  limit 1;

  if not found then
    select l.is_legend into v_legend
    from public.auction_lots l
    where l.room_id = new.room_id
      and lower(trim(l.player_name)) = lower(trim(new.player_name))
    order by l.created_at desc
    limit 1;
  end if;

  new.is_legend := coalesce(v_legend, new.is_legend, false);
  if not new.is_legend then return new; end if;

  perform 1
  from public.participants p
  where p.id = new.participant_id and p.room_id = new.room_id
  for update;

  if not found then raise exception 'Participante inválido para este elenco.'; end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id = new.room_id
    and r.participant_id = new.participant_id
    and r.is_legend
    and (v_exclude_id is null or r.id <> v_exclude_id);

  if v_count >= 3 then
    raise exception 'Limite atingido: cada participante pode contratar no máximo 3 lendas.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_legend_roster_limit on public.roster;
create trigger trg_guard_legend_roster_limit
before insert or update of room_id, participant_id, player_name, is_legend
on public.roster
for each row execute function public.guard_legend_roster_limit();

-- Impede lances manuais e automáticos para uma quarta lenda.
create or replace function public.guard_legend_bid_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_room_id uuid;
  v_is_legend boolean;
  v_count integer;
begin
  select l.room_id, l.is_legend into v_room_id, v_is_legend
  from public.auction_lots l
  where l.id = new.lot_id
  for update;

  if not found or not coalesce(v_is_legend, false) then return new; end if;

  perform 1
  from public.participants p
  where p.id = new.participant_id and p.room_id = v_room_id
  for update;

  if not found then raise exception 'Participante inválido para este lote.'; end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id = v_room_id
    and r.participant_id = new.participant_id
    and r.is_legend;

  if v_count >= 3 then
    raise exception 'Você já contratou 3 lendas e não pode disputar outra.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_legend_bid_limit on public.bids;
create trigger trg_guard_legend_bid_limit
before insert on public.bids
for each row execute function public.guard_legend_bid_limit();

-- Também impede configurar proxy para uma lenda quando o limite já foi atingido.
create or replace function public.guard_legend_proxy_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_room_id uuid;
  v_is_legend boolean;
  v_count integer;
begin
  select l.room_id, l.is_legend into v_room_id, v_is_legend
  from public.auction_lots l
  where l.id = new.lot_id;

  if not found or not coalesce(v_is_legend, false) then return new; end if;

  perform 1
  from public.participants p
  where p.id = new.participant_id and p.room_id = v_room_id
  for update;

  if not found then raise exception 'Participante inválido para este lote.'; end if;

  select count(*) into v_count
  from public.roster r
  where r.room_id = v_room_id
    and r.participant_id = new.participant_id
    and r.is_legend;

  if v_count >= 3 then
    raise exception 'Você já contratou 3 lendas e não pode configurar lances para outra.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_legend_proxy_limit on public.lot_proxy_settings;
create trigger trg_guard_legend_proxy_limit
before insert or update on public.lot_proxy_settings
for each row execute function public.guard_legend_proxy_limit();

-- Sorteio alternado: primeiro todas as lendas disponíveis; depois os demais jogadores.
-- O elenco tem 23 atletas: 18 vagas por posição e 5 vagas adicionais de banco.
create or replace function public.open_random_auction_lot()
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part public.participants;
  v_other public.participants;
  v_room public.rooms;
  v_player public.player_catalog;
  v_lot public.auction_lots;
  v_turn uuid;
  v_phase text;
  v_part_legends integer;
  v_other_legends integer;
begin
  select p.* into v_part
  from public.participants p
  where p.user_id = auth.uid()
  order by p.created_at desc
  limit 1;

  if not found then raise exception 'Participante não encontrado nesta sala.'; end if;

  select r.* into v_room
  from public.rooms r
  where r.id = v_part.room_id
  for update;

  if (select count(*) from public.participants where room_id = v_part.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;

  if exists (
    select 1 from public.auction_lots
    where room_id = v_part.room_id and status = 'open'
  ) then
    raise exception 'Finalize a disputa atual antes de sortear outro jogador.';
  end if;

  v_turn := v_room.draw_turn_participant_id;
  if v_turn is null then
    select p.id into v_turn
    from public.participants p
    where p.room_id = v_part.room_id
    order by p.created_at, p.id
    limit 1;

    update public.rooms
    set draw_turn_participant_id = v_turn
    where id = v_part.room_id;
  end if;

  if v_part.id <> v_turn then
    raise exception 'Ainda não é sua vez de sortear. Aguarde o outro participante.';
  end if;

  select p.* into v_other
  from public.participants p
  where p.room_id = v_part.room_id and p.id <> v_part.id
  order by p.created_at, p.id
  limit 1;

  select count(*) into v_part_legends
  from public.roster r
  where r.room_id = v_part.room_id and r.participant_id = v_part.id and r.is_legend;

  select count(*) into v_other_legends
  from public.roster r
  where r.room_id = v_part.room_id and r.participant_id = v_other.id and r.is_legend;

  v_phase := coalesce(v_room.auction_phase, 'legends');
  if v_part_legends >= 3 and v_other_legends >= 3 then
    v_phase := 'players';
    update public.rooms set auction_phase = 'players' where id = v_part.room_id;
  end if;

  if v_phase = 'legends' then
    select c.* into v_player
    from public.player_catalog c
    where c.active
      and upper(trim(c.nationality)) = 'BRASIL'
      and c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id and lower(r.player_name) = lower(c.player_name)
      )
      and exists (
        select 1
        from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r where r.participant_id = participant.id) < 23
          and (
            (select count(*) from public.roster r where r.participant_id = participant.id) >= 18
            or (
              select count(*) from public.roster r
              where r.participant_id = participant.id and r.position = c.position
            ) < case c.position
                  when 'Goleiro' then 2
                  when 'Lateral-direito' then 2
                  when 'Zagueiro' then 4
                  when 'Lateral-esquerdo' then 2
                  when 'Volante' then 2
                  when 'Meio-campo' then 3
                  when 'Atacante' then 3
                  else 0
                end
          )
      )
    order by random()
    limit 1;

    if not found then
      v_phase := 'players';
      update public.rooms set auction_phase = 'players' where id = v_part.room_id;
    end if;
  end if;

  if v_phase = 'players' then
    select c.* into v_player
    from public.player_catalog c
    where c.active
      and upper(trim(c.nationality)) = 'BRASIL'
      and not c.is_legend
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_part.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_part.room_id and lower(r.player_name) = lower(c.player_name)
      )
      and exists (
        select 1
        from public.participants participant
        where participant.room_id = v_part.room_id
          and (select count(*) from public.roster r where r.participant_id = participant.id) < 23
          and (
            (select count(*) from public.roster r where r.participant_id = participant.id) >= 18
            or (
              select count(*) from public.roster r
              where r.participant_id = participant.id and r.position = c.position
            ) < case c.position
                  when 'Goleiro' then 2
                  when 'Lateral-direito' then 2
                  when 'Zagueiro' then 4
                  when 'Lateral-esquerdo' then 2
                  when 'Volante' then 2
                  when 'Meio-campo' then 3
                  when 'Atacante' then 3
                  else 0
                end
          )
      )
    order by random()
    limit 1;
  end if;

  if not found then
    raise exception 'Não há jogadores brasileiros disponíveis para as vagas restantes dos elencos.';
  end if;

  insert into public.auction_lots
    (room_id, player_id, player_name, position, nationality, wiki_title, rating,
     is_superstar, is_legend, starting_bid, current_bid)
  values
    (v_part.room_id, v_player.id, v_player.player_name, v_player.position,
     v_player.nationality, v_player.wiki_title, v_player.rating,
     v_player.is_superstar, v_player.is_legend, 1, 1)
  returning * into v_lot;

  update public.rooms
  set status = 'active',
      auction_phase = v_phase,
      draw_turn_participant_id = v_other.id
  where id = v_part.room_id;

  return v_lot.id;
end;
$$;

-- Preenchimento automático completa até 23 por time, sem ultrapassar o limite de lendas.
create or replace function public.fill_remaining_rosters_randomly()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_host public.participants;
  v_target public.participants;
  v_player public.player_catalog;
  v_added integer := 0;
  v_host_count integer;
  v_room_count integer;
begin
  select * into v_host
  from public.participants
  where user_id = auth.uid() and is_host
  order by created_at desc
  limit 1
  for update;

  if not found then raise exception 'Somente o organizador pode concluir os elencos.'; end if;
  if (select count(*) from public.participants where room_id = v_host.room_id) <> 2 then
    raise exception 'A sala precisa ter exatamente dois participantes.';
  end if;
  if exists (select 1 from public.auction_lots where room_id = v_host.room_id and status = 'open') then
    raise exception 'Conclua ou encerre a disputa atual antes do preenchimento aleatório.';
  end if;
  if exists (
    select 1
    from public.participants p
    where p.room_id = v_host.room_id
      and p.budget > p.spent
      and (select count(*) from public.roster r where r.participant_id = p.id) < 23
  )
  and not exists (
    select 1 from public.participants p
    where p.room_id = v_host.room_id
      and (select count(*) from public.roster r where r.participant_id = p.id) >= 23
  ) then
    raise exception 'O preenchimento aleatório só começa quando os dois saldos estiverem zerados ou um elenco já estiver completo.';
  end if;

  update public.rooms set auction_phase = 'players' where id = v_host.room_id;

  loop
    select p.* into v_target
    from public.participants p
    where p.room_id = v_host.room_id
      and (select count(*) from public.roster r where r.participant_id = p.id) < 23
    order by random()
    limit 1
    for update;

    exit when not found;

    select c.* into v_player
    from public.player_catalog c
    where c.active
      and upper(trim(c.nationality)) = 'BRASIL'
      and not c.is_legend
      and not exists (
        select 1 from public.roster r
        where r.room_id = v_host.room_id and lower(r.player_name) = lower(c.player_name)
      )
      and not exists (
        select 1 from public.auction_lots l
        where l.room_id = v_host.room_id
          and (l.player_id = c.id or lower(l.player_name) = lower(c.player_name))
      )
    order by random()
    limit 1;

    if not found then
      raise exception 'Catálogo sem jogadores brasileiros não lendários suficientes para completar os dois elencos.';
    end if;

    insert into public.roster(room_id, participant_id, player_name, position, winning_bid, is_legend)
    values(v_host.room_id, v_target.id, v_player.player_name, v_player.position, 0, false);
    v_added := v_added + 1;
  end loop;

  select count(*) into v_host_count
  from public.roster r
  where r.room_id = v_host.room_id and r.participant_id = v_host.id;

  select count(*) into v_room_count
  from public.roster r
  where r.room_id = v_host.room_id;

  return jsonb_build_object(
    'completed', true,
    'players_added', v_added,
    'room_roster_count', v_room_count,
    'host_roster_count', v_host_count,
    'target_per_participant', 23
  );
end;
$$;

grant execute on function public.create_auction_room(text, numeric, numeric, numeric) to authenticated;
grant execute on function public.open_random_auction_lot() to authenticated;
grant execute on function public.fill_remaining_rosters_randomly() to authenticated;

notify pgrst, 'reload schema';
commit;
