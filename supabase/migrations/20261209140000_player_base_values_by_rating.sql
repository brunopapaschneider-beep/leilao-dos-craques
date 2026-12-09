-- Valor-base dos jogadores definido pela nota técnica (0-100).
-- A tabela de preços é aplicada no catálogo e congelada em cada lote aberto.

create or replace function public.player_base_value(p_rating integer)
returns numeric(10,2)
language sql
immutable
parallel safe
set search_path = public
as $$
  select case
    when coalesce(p_rating, 0) >= 90 then 25.00
    when p_rating >= 85 then 20.00
    when p_rating >= 80 then 16.00
    when p_rating >= 75 then 12.00
    when p_rating >= 70 then 9.00
    when p_rating >= 65 then 6.00
    when p_rating >= 60 then 4.00
    else 2.00
  end::numeric(10,2);
$$;

alter table public.player_catalog
  add column if not exists base_value numeric(10,2) not null default 2.00;

alter table public.auction_lots
  add column if not exists base_value numeric(10,2) not null default 2.00;

update public.player_catalog
set base_value = public.player_base_value(rating)
where base_value is distinct from public.player_base_value(rating);

update public.auction_lots
set base_value = public.player_base_value(rating)
where base_value is distinct from public.player_base_value(rating);

create or replace function public.sync_player_catalog_base_value()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.base_value := public.player_base_value(new.rating);
  return new;
end;
$$;

drop trigger if exists trg_sync_player_catalog_base_value on public.player_catalog;
create trigger trg_sync_player_catalog_base_value
before insert or update of rating
on public.player_catalog
for each row
execute function public.sync_player_catalog_base_value();

create or replace function public.apply_catalog_value_to_auction_lot()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_base_value numeric(10,2);
begin
  if new.player_id is not null then
    select c.base_value into v_base_value
    from public.player_catalog c
    where c.id = new.player_id;

    if found then
      new.base_value := v_base_value;
    else
      new.base_value := public.player_base_value(new.rating);
    end if;
    new.starting_bid := new.base_value;
    new.current_bid := new.base_value;
  elsif new.rating is not null then
    new.base_value := public.player_base_value(new.rating);
    new.starting_bid := new.base_value;
    new.current_bid := new.base_value;
  else
    -- Lotes manuais legados sem player_id/nota preservam o valor informado.
    new.base_value := coalesce(new.starting_bid, 2.00);
    new.current_bid := coalesce(new.current_bid, new.starting_bid, new.base_value);
  end if;
  return new;
end;
$$;
drop trigger if exists trg_apply_catalog_value_to_auction_lot on public.auction_lots;
create trigger trg_apply_catalog_value_to_auction_lot
before insert
on public.auction_lots
for each row
execute function public.apply_catalog_value_to_auction_lot();

comment on column public.player_catalog.base_value is
  'Valor-base em reais calculado pela nota técnica do atleta; utilizado como lance inicial.';
comment on column public.auction_lots.base_value is
  'Valor-base em reais congelado no lote no momento da abertura.';
