-- Smile Food — instant new-order notifications for the admin Android app
-- Run this once in Supabase → SQL Editor. Safe to re-run.
--
-- Every new order is broadcast on the public Realtime topic "smilefood-orders-admin"
-- (order number, total, type and currency only — no customer name/phone/address).
-- The admin APK listens to that topic in the background, so the phone rings even when
-- the app is closed or not running.

create or replace function public.notify_new_order_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_currency text := 'DA';
begin
  if new.status <> 'pending' then
    return new;
  end if;
  begin
    select coalesce((select currency from public.restaurant_settings limit 1), 'DA') into v_currency;
    perform realtime.send(
      payload => jsonb_build_object(
        'order_number', new.order_number,
        'total', new.total,
        'type', new.type,
        'currency', v_currency
      ),
      event => 'new_order',
      topic => 'smilefood-orders-admin',
      private => false
    );
  exception when others then
    -- never block or fail an order because of a notification problem
    raise warning 'notify_new_order_push failed: %', sqlerrm;
  end;
  return new;
end $$;

drop trigger if exists trg_orders_push on public.orders;
create trigger trg_orders_push
after insert on public.orders
for each row execute function public.notify_new_order_push();

-- To disable the push later:
--   drop trigger if exists trg_orders_push on public.orders;
--   drop function if exists public.notify_new_order_push();
