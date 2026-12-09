-- Keep participant order identical in match RPCs and the client.
-- UUID is a stable tie-breaker when created_at values are equal.
do $$
declare
  v_name text;
  v_def text;
  v_new text;
begin
  foreach v_name in array array['start_room_match','advance_room_match'] loop
    select pg_get_functiondef(p.oid)
      into v_def
      from pg_proc p
      join pg_namespace n on n.oid=p.pronamespace
     where n.nspname='public' and p.proname=v_name;

    if v_def is null then
      raise exception 'Function public.% not found', v_name;
    end if;

    v_new := replace(v_def,
      'order by created_at desc limit 1',
      'order by created_at desc, id desc limit 1');
    v_new := replace(v_new,
      'order by created_at limit 1',
      'order by created_at asc, id asc limit 1');
    v_new := replace(v_new,
      'where room_id=v_room.id order by created_at' || chr(10) || '  loop',
      'where room_id=v_room.id order by created_at asc, id asc' || chr(10) || '  loop');

    if v_name='start_room_match' and
       (position('order by created_at asc, id asc limit 1' in v_new)=0
        or position('order by created_at desc, id desc limit 1' in v_new)=0
        or position('order by created_at asc, id asc' || chr(10) || '  loop' in v_new)=0) then
      raise exception 'Could not apply all deterministic ordering replacements to %', v_name;
    end if;
    if v_name='advance_room_match' and
       (position('order by created_at asc, id asc limit 1' in v_new)=0
        or position('order by created_at desc, id desc limit 1' in v_new)=0) then
      raise exception 'Could not apply deterministic ordering replacements to %', v_name;
    end if;

    execute v_new;
  end loop;
end $$;
