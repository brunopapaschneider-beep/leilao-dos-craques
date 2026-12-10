create or replace function public.create_championship_v2(p_name text)
returns jsonb
language plpgsql
security definer
set search_path=public
as $$
declare
  v_id uuid;
  v_code text;
begin
  if auth.uid() is null then
    raise exception 'Faça login para criar o campeonato.';
  end if;
  if p_name is null or length(btrim(p_name)) not between 2 and 80 then
    raise exception 'O nome deve ter entre 2 e 80 caracteres.';
  end if;

  loop
    v_code := upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
    exit when not exists (
      select 1 from public.championships_v2 c where c.invite_code=v_code
    );
  end loop;

  insert into public.championships_v2(name,invite_code,created_by)
  values(btrim(p_name),v_code,auth.uid())
  returning id into v_id;

  insert into public.championship_members_v2(championship_id,user_id,role)
  values(v_id,auth.uid(),'organizer');

  return jsonb_build_object(
    'championship_id',v_id,
    'invite_code',v_code,
    'status','registration'
  );
end;
$$;

revoke all on function public.create_championship_v2(text) from public,anon;
grant execute on function public.create_championship_v2(text) to authenticated;
notify pgrst,'reload schema';
