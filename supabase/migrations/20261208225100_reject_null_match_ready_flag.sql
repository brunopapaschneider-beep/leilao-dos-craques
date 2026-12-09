CREATE OR REPLACE FUNCTION public.set_room_match_ready(p_room_id uuid, p_ready boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_part public.participants;
  v_room public.rooms;
  v_state jsonb;
begin
  if auth.uid() is null then raise exception 'Faça login para confirmar presença.'; end if;
  if p_ready is null then raise exception 'A confirmação deve ser explicitamente PRONTO ou cancelar PRONTO.'; end if;

  select * into v_part from public.participants where user_id=auth.uid() and room_id=p_room_id limit 1;
  if not found then raise exception 'Participante não encontrado.'; end if;

  select * into v_room from public.rooms where id=v_part.room_id for update;
  v_state := v_room.match_state;
  if v_state is null or coalesce(v_state->>'status','') <> 'live'
     or coalesce((v_state->>'paused')::boolean,false) is not true then
    raise exception 'A confirmação só pode ser feita durante uma pausa.';
  end if;

  v_state := jsonb_set(v_state,array['ready',v_part.id::text],to_jsonb(p_ready),true);
  update public.rooms set match_state=v_state where id=v_room.id;
  return v_state;
end;
$function$;