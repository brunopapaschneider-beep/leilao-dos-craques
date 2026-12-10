begin;
alter table public.championships_v2
  alter column tie_breakers set default '["points","wins","goal_difference","goals_for","seed"]'::jsonb;
comment on column public.championships_v2.tie_breakers is
  'Critérios efetivamente aplicados pela classificação v2: pontos, vitórias, saldo de gols, gols pró e seed.';
notify pgrst,'reload schema';
commit;
