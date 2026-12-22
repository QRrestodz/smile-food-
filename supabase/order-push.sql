-- Smile Food — new-order feed for the admin Android app (v2.0.0, HTTP polling)
-- Run this ONCE in Supabase -> SQL Editor. Safe to re-run.
--
-- The admin APK calls public.watch_orders(p_since) over HTTPS every 5 seconds with the
-- public (publishable) key. It returns:
--   { "now_ms": <server time>, "orders": [ {order_number, total, type, currency, created_ms}, ... ] }
-- where "orders" contains only orders created after p_since (last 24 hours, max 30 rows).
-- When p_since is null the app just receives the server time (used to start its cursor).
-- No customer name, phone, address or location is exposed. No WebSocket / Realtime needed.
--
-- It also removes the old Realtime broadcast trigger (from the previous notification system),
-- so nothing is broadcast publicly anymore.

drop trigger if exists trg_orders_push on public.orders;
drop function if exists public.notify_new_order_push();

create or replace function public.watch_orders(p_since timestamptz default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'now_ms', (extract(epoch from now()) * 1000)::bigint,
    'orders', coalesce((
      select jsonb_agg(x.j order by x.created_ms)
      from (
        select
          jsonb_build_object(
            'order_number', t.order_number,
            'total', t.total,
            'type', t.type,
            'currency', t.currency,
            'created_ms', t.created_ms
          ) as j,
          t.created_ms
        from (
          select
            o.order_number,
            o.total,
            o.type,
            coalesce((select s.currency from public.restaurant_settings s limit 1), 'DA') as currency,
            (extract(epoch from o.created_at) * 1000)::bigint as created_ms
          from public.orders o
          where p_since is not null
            and o.created_at > p_since
            and o.created_at > now() - interval '24 hours'
          order by o.created_at desc
          limit 30
        ) t
      ) x
    ), '[]'::jsonb)
  );
$$;

revoke all on function public.watch_orders(timestamptz) from public;
grant execute on function public.watch_orders(timestamptz) to anon, authenticated;

notify pgrst, 'reload schema';
