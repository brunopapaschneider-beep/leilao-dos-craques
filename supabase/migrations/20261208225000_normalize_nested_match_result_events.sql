update public.rooms r
set match_state = jsonb_set(
  r.match_state,
  '{result,events}',
  coalesce((
    select jsonb_agg(e.event order by (e.event->>'minute')::integer, e.ord)
    from jsonb_array_elements(coalesce(r.match_state->'result'->'events','[]'::jsonb))
      with ordinality e(event,ord)
  ), '[]'::jsonb),
  true
)
where r.match_state->>'status'='finished'
  and jsonb_typeof(r.match_state->'result'->'events')='array'
  and exists (
    select 1
    from jsonb_array_elements(r.match_state->'result'->'events') with ordinality e(event,ord)
    where e.ord > 1
  );