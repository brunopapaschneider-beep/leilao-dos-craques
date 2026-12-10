begin;
do $$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.start_championship_fixture_v2(uuid,jsonb,boolean)'::regprocedure) into v_def;
  v_old:=E'    else\n      if v_fixture.match_series is not null then';
  v_new:=E'    else\n      if coalesce(jsonb_array_length(v_fixture.match_history),0)>0 then\n        raise exception ''Não é permitido converter uma partida já iniciada em melhor de três.'';\n      end if;\n      if v_fixture.match_series is not null then';
  if position(v_old in v_def)=0 then
    raise exception 'Não foi possível localizar a validação do modo de série.';
  end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
end;
$$;
notify pgrst,'reload schema';
commit;