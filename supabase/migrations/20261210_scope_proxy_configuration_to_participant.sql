-- Require the active participant explicitly and serialize proxy configuration
-- through the room before touching participants or the auction lot.
begin;

create or replace function public.save_lot_proxy(
  p_lot_id uuid,
  p_max_bid numeric,
  p_increment numeric,
  p_mode text,
  p_participant_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_room_id uuid;
  v_participant public.participants;
  v_room public.rooms;
begin
  if auth.uid() is null then
    raise exception 'Faça login primeiro.';
  end if;

  if p_participant_id is null then
    raise exception 'Participante não informado para esta configuração.';
  end if;

  -- Resolve the room without locking the lot; the room is the serialization
  -- boundary shared by auction mutations.
  select l.room_id into v_room_id
  from public.auction_lots l
  where l.id = p_lot_id and l.status = 'open';

  if not found then
    raise exception 'Este lote não está aberto.';
  end if;

  select r.* into v_room
  from public.rooms r
  where r.id = v_room_id
  for update;

  if not found then
    raise exception 'Sala da disputa não encontrada.';
  end if;

  select p.* into v_participant
  from public.participants p
  where p.id = p_participant_id
    and p.room_id = v_room_id
    and p.user_id = auth.uid();

  if not found then
    raise exception 'Participante inválido ou não autenticado nesta sala.';
  end if;

  -- Lock every participant in stable order before the legacy body locks the lot.
  perform p.id
  from public.participants p
  where p.room_id = v_room_id
  order by p.id
  for update;

  -- Recheck the lot after acquiring the room lock. The existing implementation
  -- retains all proxy/automatic-response rules; this wrapper supplies the
  -- explicit participant identity and establishes the common lock order.
  if not exists (
    select 1 from public.auction_lots l
    where l.id = p_lot_id and l.room_id = v_room_id and l.status = 'open'
  ) then
    raise exception 'Este lote não está mais aberto.';
  end if;

  return public.save_lot_proxy(p_lot_id, p_max_bid, p_increment, p_mode);
end;
$function$;

revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) from public;
revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) from anon;
grant execute on function public.save_lot_proxy(uuid,numeric,numeric,text,uuid) to authenticated;

-- Retire direct access to the ambiguous legacy signature. The wrapper invokes
-- it as its SECURITY DEFINER owner after validating the exact participant.
revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text) from public;
revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text) from anon;
revoke all on function public.save_lot_proxy(uuid,numeric,numeric,text) from authenticated;

notify pgrst, 'reload schema';
commit;
