-- Mantem o catalogo comum fora do leilao ate a implantacao controlada dos clubes.
-- Aplicar SOMENTE no projeto Supabase de TESTE.
begin;

alter table public.rooms
  add column if not exists legend_catalog_lock boolean not null default false;

alter table public.rooms
  drop constraint if exists rooms_auction_phase_check;

alter table public.rooms
  add constraint rooms_auction_phase_check
  check (auction_phase in ('legends','legends_complete','players'));

-- Salas criadas a partir desta migracao iniciam obrigatoriamente em modo de lendas.
create or replace function public.initialize_legend_catalog_lock()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
begin
  new.legend_catalog_lock := true;
  new.auction_phase := 'legends';
  return new;
end;
$$;

drop trigger if exists trg_initialize_legend_catalog_lock on public.rooms;
create trigger trg_initialize_legend_catalog_lock
before insert on public.rooms
for each row execute function public.initialize_legend_catalog_lock();

-- Ao registrar a sexta contratacao lendaria, encerra a fase sem liberar o catalogo comum.
create or replace function public.finish_legend_phase_when_complete()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_lock boolean;
  v_phase text;
  v_participants integer;
  v_complete integer;
begin
  if coalesce(new.roster_status,'active') <> 'active' or not coalesce(new.is_legend,false) then
    return new;
  end if;

  select r.legend_catalog_lock, r.auction_phase
    into v_lock, v_phase
  from public.rooms r
  where r.id=new.room_id
  for update;

  if not coalesce(v_lock,false) or v_phase <> 'legends' then
    return new;
  end if;

  select count(*) into v_participants
  from public.participants p
  where p.room_id=new.room_id;

  if v_participants <> 2 then
    return new;
  end if;

  select count(*) into v_complete
  from public.participants p
  where p.room_id=new.room_id
    and (select count(*) from public.roster x
         where x.room_id=new.room_id
           and x.participant_id=p.id
           and x.is_legend=true
           and coalesce(x.roster_status,'active')='active') >= 3;

  if v_complete = 2 then
    update public.rooms
    set auction_phase='legends_complete'
    where id=new.room_id and legend_catalog_lock=true;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_finish_legend_phase_when_complete on public.roster;
create trigger trg_finish_legend_phase_when_complete
after insert or update of is_legend, roster_status, participant_id
on public.roster
for each row execute function public.finish_legend_phase_when_complete();

-- Trava de banco: nem chamadas RPC alternativas podem abrir jogadores comuns
-- enquanto a sala estiver bloqueada para o catalogo de lendas.
create or replace function public.guard_legend_catalog_lots()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_room public.rooms;
  v_is_insert boolean := (tg_op='INSERT');
  v_bid_changed boolean := false;
begin
  select * into v_room
  from public.rooms
  where id=new.room_id;

  if not found or not coalesce(v_room.legend_catalog_lock,false) then
    return new;
  end if;

  if v_room.auction_phase='legends_complete' then
    if v_is_insert or
       (tg_op='UPDATE' and
        (new.current_bid is distinct from old.current_bid or
         new.current_winner is distinct from old.current_winner)) then
      raise exception 'A fase das lendas foi concluida. Aguarde a implantacao dos clubes para liberar novos leiloes.';
    end if;
    return new;
  end if;

  if v_room.auction_phase='legends' and not coalesce(new.is_legend,false) then
    raise exception 'Somente as 66 lendas estao liberadas nesta etapa do projeto.';
  end if;

  if v_room.auction_phase='players' then
    raise exception 'O catalogo de clubes ainda nao foi liberado para esta sala.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_legend_catalog_lots on public.auction_lots;
create trigger trg_guard_legend_catalog_lots
before insert or update of current_bid, current_winner, player_id, is_legend
on public.auction_lots
for each row execute function public.guard_legend_catalog_lots();

-- Segunda barreira: bloqueia insercoes diretas de lances que nao correspondam
-- a um lote lendario aberto em sala ainda bloqueada.
create or replace function public.guard_legend_catalog_bids()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_room public.rooms;
  v_lot public.auction_lots;
begin
  select * into v_lot
  from public.auction_lots
  where id=new.lot_id;

  if not found then
    raise exception 'Lote de leilao inexistente.';
  end if;

  select * into v_room
  from public.rooms
  where id=v_lot.room_id;

  if coalesce(v_room.legend_catalog_lock,false) then
    if v_room.auction_phase <> 'legends_complete'
       and (v_room.auction_phase <> 'legends' or not coalesce(v_lot.is_legend,false)) then
      raise exception 'Somente lendas podem receber lances nesta etapa.';
    end if;
    if v_room.auction_phase='legends_complete' then
      raise exception 'A fase das lendas foi concluida. Novos lances estao bloqueados.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_legend_catalog_bids on public.bids;
create trigger trg_guard_legend_catalog_bids
before insert on public.bids
for each row execute function public.guard_legend_catalog_bids();

comment on column public.rooms.legend_catalog_lock is
'Quando true, restringe a sala a lendas ate liberacao explicita do catalogo de clubes.';

-- Bloqueia tambem preenchimentos diretos de elenco e alteracoes de fase
-- que tentem contornar as funcoes de leilao.
create or replace function public.guard_legend_catalog_roster()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare
  v_room public.rooms;
begin
  select * into v_room from public.rooms where id=new.room_id;
  if found and coalesce(v_room.legend_catalog_lock,false) then
    if v_room.auction_phase='legends_complete' then
      if coalesce(new.is_legend,false)=false then
        raise exception 'A fase das lendas terminou. O elenco comum sera liberado somente apos a implantacao dos clubes.';
      end if;
    elsif v_room.auction_phase='legends' and not coalesce(new.is_legend,false) then
      raise exception 'Nesta etapa, somente as 66 lendas podem entrar no elenco.';
    elsif v_room.auction_phase='players' then
      raise exception 'O catalogo dos clubes ainda nao foi liberado.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_legend_catalog_roster on public.roster;
create trigger trg_guard_legend_catalog_roster
before insert on public.roster
for each row execute function public.guard_legend_catalog_roster();

create or replace function public.guard_locked_room_phase_change()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
begin
  if coalesce(old.legend_catalog_lock,false)
     and new.auction_phase='players'
     and new.legend_catalog_lock=true then
    raise exception 'A liberacao dos jogadores comuns depende da implantacao e validacao dos clubes.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_locked_room_phase_change on public.rooms;
create trigger trg_guard_locked_room_phase_change
before update of auction_phase, legend_catalog_lock
on public.rooms
for each row execute function public.guard_locked_room_phase_change();

notify pgrst,'reload schema';
commit;
