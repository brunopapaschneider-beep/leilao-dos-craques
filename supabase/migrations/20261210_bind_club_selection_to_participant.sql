-- Bind club selection to the exact participant returned by create/join.
begin;

create or replace function public.set_my_club_for_participant(
  p_participant_id uuid,
  p_club_name text,
  p_club_wiki_title text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if auth.uid() is null then
    raise exception 'Faça login primeiro.';
  end if;

  if p_participant_id is null then
    raise exception 'Participante não informado.';
  end if;

  if nullif(trim(p_club_name), '') is null
     or nullif(trim(p_club_wiki_title), '') is null then
    raise exception 'Escolha um clube ou a Seleção Brasileira.';
  end if;

  update public.participants
  set club_name = trim(p_club_name),
      club_wiki_title = trim(p_club_wiki_title)
  where id = p_participant_id
    and user_id = auth.uid();

  if not found then
    raise exception 'Participante inválido ou não autenticado nesta sala.';
  end if;

  return jsonb_build_object(
    'participant_id', p_participant_id,
    'club_name', trim(p_club_name),
    'club_wiki_title', trim(p_club_wiki_title)
  );
end;
$function$;

-- Retire a RPC antiga, que escolhia a participação implicitamente.
revoke all on function public.set_my_club(text,text) from public;
revoke all on function public.set_my_club(text,text) from anon;
revoke all on function public.set_my_club(text,text) from authenticated;

revoke all on function public.set_my_club_for_participant(uuid,text,text) from public;
revoke all on function public.set_my_club_for_participant(uuid,text,text) from anon;
grant execute on function public.set_my_club_for_participant(uuid,text,text) to authenticated;

notify pgrst, 'reload schema';
commit;
