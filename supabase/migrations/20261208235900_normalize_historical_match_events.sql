-- Reordena os eventos das partidas já encerradas sem alterar gols,
-- placares, vencedores, ordem das partidas ou timestamps.
-- A ordenação por minuto preserva a ordem original dos eventos no mesmo minuto.

update public.rooms r
set
  match_history = (
    select coalesce(
      jsonb_agg(
        case
          when jsonb_typeof(h.item->'events') = 'array' then
            jsonb_set(
              h.item,
              '{events}',
              (
                select coalesce(
                  jsonb_agg(e.event order by (e.event->>'minute')::integer, e.ord),
                  '[]'::jsonb
                )
                from jsonb_array_elements(h.item->'events')
                  with ordinality as e(event, ord)
              ),
              true
            )
          else h.item
        end
        order by h.ord
      ),
      '[]'::jsonb
    )
    from jsonb_array_elements(coalesce(r.match_history, '[]'::jsonb))
      with ordinality as h(item, ord)
  ),
  match_result = case
    when jsonb_typeof(r.match_result->'events') = 'array' then
      jsonb_set(
        r.match_result,
        '{events}',
        (
          select coalesce(
            jsonb_agg(e.event order by (e.event->>'minute')::integer, e.ord),
            '[]'::jsonb
          )
          from jsonb_array_elements(r.match_result->'events')
            with ordinality as e(event, ord)
        ),
        true
      )
    else r.match_result
  end,
  match_state = case
    when jsonb_typeof(r.match_state->'events') = 'array' then
      jsonb_set(
        r.match_state,
        '{events}',
        (
          select coalesce(
            jsonb_agg(e.event order by (e.event->>'minute')::integer, e.ord),
            '[]'::jsonb
          )
          from jsonb_array_elements(r.match_state->'events')
            with ordinality as e(event, ord)
        ),
        true
      )
    else r.match_state
  end
where coalesce(r.match_state->>'status', '') = 'finished'
  and jsonb_array_length(coalesce(r.match_history, '[]'::jsonb)) > 0;
