-- Smile Food - permanent order-history deletion (admin only)
-- Run this ONCE in Supabase -> SQL Editor. Safe to re-run.
--
-- The admin dashboard calls public.delete_orders(...) over the REST API with the
-- signed-in admin session. The function checks public.is_admin() itself, so regular
-- visitors and non-admin accounts can never delete orders.
--
--   p_ids      : explicit list of order ids to delete (or null)
--   p_since    : delete orders created at/after this timestamp (or null)
--   p_all      : true = every order
--   p_preview  : true = only count what would be deleted (nothing is deleted)
--
-- Returns { "count": n, "active": n } when p_preview is true, otherwise { "deleted": n }.
-- Order items are removed automatically (order_items.order_id references orders(id)
-- on delete cascade).

create or replace function public.delete_orders(
  p_ids uuid[] default null,
  p_since timestamptz default null,
  p_all boolean default false,
  p_preview boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
  v_active integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;

  if p_ids is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where id = any(p_ids);
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders where id = any(p_ids);
  elsif p_all then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders;
  elsif p_since is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where created_at >= p_since;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders where created_at >= p_since;
  else
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

revoke all on function public.delete_orders(uuid[], timestamptz, boolean, boolean) from public;
grant execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) to authenticated;

notify pgrst, 'reload schema';
