-- =====================================================================
-- Smile Food - order safety upgrade
-- Run this ONCE in Supabase -> SQL Editor. Safe to re-run.
-- =====================================================================
-- What it adds:
--   1. Trash (3-day recycle bin) for deleted orders + restore / delete forever /
--      empty trash. Orders moved to trash are purged automatically 3 days later.
--   2. Random 256-bit "track_token" per order. Customers track (and edit) an
--      order ONLY with this token: the order number + phone are not enough any
--      more. Old orders get a token too.
--   3. Rate limiting on tracking, editing and ordering (per IP, per token/phone).
--   4. Fake-order protection: hidden honeypot field, per-IP / per-phone order
--      limits, max 3 active orders per phone, block after repeated rejections,
--      and an idempotency key (client_ref) so retries never create duplicates.
--   5. Clients can edit their order (items, notes, address/zone) while it is
--      pending, approved or preparing. Edits are re-priced from the database.
--
-- The admin dashboard / customer site changes need this file. Order items are
-- still removed automatically with their order (on delete cascade).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. New columns + indexes
-- ---------------------------------------------------------------------
alter table public.orders add column if not exists track_token text;
alter table public.orders add column if not exists client_ref uuid;
alter table public.orders add column if not exists deleted_at timestamptz;
alter table public.orders add column if not exists edited_at timestamptz;
alter table public.orders add column if not exists edit_count int not null default 0;

alter table public.order_items add column if not exists variant int not null default 0;

-- 256-bit random token (2 x UUIDv4 = 32 random bytes = 64 hex chars).
create or replace function public.new_track_token()
returns text
language sql
volatile
set search_path = ''
as $$
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
$$;

update public.orders
   set track_token = public.new_track_token()
 where track_token is null or track_token = '';

alter table public.orders alter column track_token set default public.new_track_token();
alter table public.orders alter column track_token set not null;

create unique index if not exists orders_track_token_key on public.orders (track_token);
create unique index if not exists orders_client_ref_key on public.orders (client_ref)
  where client_ref is not null and deleted_at is null;
create index if not exists orders_deleted_at_idx on public.orders (deleted_at)
  where deleted_at is not null;
create index if not exists orders_phone_idx on public.orders (customer_phone, created_at desc);

-- ---------------------------------------------------------------------
-- 2. Rate limiting
-- ---------------------------------------------------------------------
create table if not exists public.api_rate_limits (
  bucket text primary key,
  window_start timestamptz not null default now(),
  count int not null default 0,
  expires_at timestamptz not null default now()
);
alter table public.api_rate_limits enable row level security;
revoke all on public.api_rate_limits from public, anon, authenticated;

-- Best-effort client IP from the proxy headers Supabase/PostgREST exposes.
create or replace function public.request_ip()
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_headers jsonb;
  v_xff text;
  v_ip text;
begin
  begin
    v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    v_headers := null;
  end;
  if v_headers is not null then
    v_xff := nullif(btrim(coalesce(v_headers->>'x-forwarded-for', '')), '');
    if v_xff is not null then
      -- reverse proxies append the real client IP at the end of the list
      v_ip := nullif(btrim(regexp_replace(v_xff, '^.*,', '')), '');
    end if;
    if v_ip is null then
      v_ip := nullif(btrim(coalesce(v_headers->>'cf-connecting-ip', v_headers->>'x-real-ip', '')), '');
    end if;
  end if;
  return coalesce(nullif(btrim(coalesce(v_ip, '')), ''), 'unknown');
end;
$$;

-- Counts one hit in the bucket for the current window and raises RATE_LIMITED
-- when the limit is exceeded. Internal only (not callable through the API).
create or replace function public.rate_limit_hit(p_bucket text, p_max int, p_window_secs int)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  insert into public.api_rate_limits as rl (bucket, window_start, count, expires_at)
  values (p_bucket, now(), 1, now() + make_interval(secs => p_window_secs))
  on conflict (bucket) do update set
    count = case
              when rl.window_start <= now() - make_interval(secs => p_window_secs) then 1
              else rl.count + 1
            end,
    window_start = case
              when rl.window_start <= now() - make_interval(secs => p_window_secs) then now()
              else rl.window_start
            end,
    expires_at = now() + make_interval(secs => p_window_secs)
  returning rl.count into v_count;
  if v_count > p_max then
    raise exception 'RATE_LIMITED' using errcode = 'P0001';
  end if;
  if random() < 0.02 then
    delete from public.api_rate_limits where expires_at < now() - interval '1 hour';
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Trash (3-day recycle bin)
-- ---------------------------------------------------------------------
create or replace function public.purge_trash()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  delete from public.orders
   where deleted_at is not null
     and deleted_at < now() - interval '3 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- Admin-only: delete_orders now MOVES orders to the trash (soft delete).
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
  perform public.purge_trash();

  if p_ids is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null and id = any(p_ids);
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null and id = any(p_ids);
  elsif p_all then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null;
  elsif p_since is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null and created_at >= p_since;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null and created_at >= p_since;
  else
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- Admin-only: items currently in the trash (also triggers the 3-day purge).
create or replace function public.trash_list()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  perform public.purge_trash();

  select coalesce(jsonb_agg(
           to_jsonb(o) || jsonb_build_object(
             'order_items', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position)
                 from public.order_items i
                where i.order_id = o.id
             ), '[]'::jsonb)
           ) order by o.deleted_at desc
         ), '[]'::jsonb)
    into v
    from public.orders o
   where o.deleted_at is not null;

  return jsonb_build_object('orders', v, 'retention_days', 3);
end;
$$;

-- Admin-only: restore orders from the trash.
create or replace function public.trash_restore(p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('restored', 0);
  end if;
  perform public.purge_trash();
  update public.orders
     set deleted_at = null,
         updated_at = now(),
         client_ref = null
   where deleted_at is not null and id = any(p_ids);
  get diagnostics v_count = row_count;
  return jsonb_build_object('restored', v_count);
end;
$$;

-- Admin-only: permanently delete the selected orders from the trash.
create or replace function public.trash_delete(p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('deleted', 0);
  end if;
  perform public.purge_trash();
  delete from public.orders
   where deleted_at is not null and id = any(p_ids);
  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- Admin-only: permanently empty the trash.
create or replace function public.trash_empty()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  perform public.purge_trash();
  delete from public.orders where deleted_at is not null;
  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Order item pricing (shared by place_order and edit_order)
--    Recomputes every price from the database; client prices are ignored.
-- ---------------------------------------------------------------------
create or replace function public.price_order_items(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_item record;
  v_sup record;
  v_line record;
  v_sups jsonb;
  v_sup_ids jsonb;
  v_sup_id text;
  v_sup_price numeric(10,2);
  v_sup_idx int;
  v_count int := 0;
  v_variant int;
  v_qty int;
  v_base numeric(10,2);
  v_unit numeric(10,2);
  v_line_total numeric(10,2);
  v_label text;
  v_out jsonb := '[]'::jsonb;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'EMPTY' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_items) > 60 then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  for v_line in
    select value, ordinality from jsonb_array_elements(p_items) with ordinality
  loop
    if jsonb_typeof(v_line.value) <> 'object' then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;
    begin
      v_variant := coalesce((v_line.value->>'variant')::int, 0);
      v_qty := coalesce((v_line.value->>'qty')::int, 0);
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_qty < 1 or v_qty > 99 then
      raise exception 'QTY' using errcode = 'P0001';
    end if;

    select i.id, i.category_id, i.name, i.prices,
           i.is_available, i.is_visible as item_visible,
           g.columns
      into v_item
      from public.menu_items i
      join public.menu_groups g on g.id = i.group_id
      join public.categories c on c.id = i.category_id
     where i.id::text = coalesce(v_line.value->>'item_id', '')
       and c.is_visible;
    if not found or not v_item.item_visible then
      raise exception 'ITEM_NOT_FOUND' using errcode = 'P0001';
    end if;
    if not v_item.is_available then
      raise exception 'ITEM_UNAVAILABLE' using errcode = 'P0001';
    end if;
    if v_variant < 0 or v_variant >= jsonb_array_length(v_item.prices) then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    begin
      v_base := (v_item.prices ->> v_variant)::numeric;
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_base is null or v_base < 0 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    v_unit := v_base;
    v_sups := '[]'::jsonb;
    v_sup_ids := coalesce(v_line.value->'supplements', '[]'::jsonb);
    if jsonb_typeof(v_sup_ids) <> 'array' or jsonb_array_length(v_sup_ids) > 20 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    for v_sup_id in select jsonb_array_elements_text(v_sup_ids) loop
      select s.id, s.name, s.prices
        into v_sup
        from public.supplements s
       where s.id::text = v_sup_id
         and s.category_id = v_item.category_id
         and s.is_available;
      if not found then
        raise exception 'SUPPLEMENT_NOT_FOUND' using errcode = 'P0001';
      end if;
      v_sup_idx := least(v_variant, jsonb_array_length(v_sup.prices) - 1);
      begin
        v_sup_price := (v_sup.prices ->> v_sup_idx)::numeric;
      exception when others then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end;
      if v_sup_price is null or v_sup_price < 0 then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end if;
      v_unit := v_unit + v_sup_price;
      v_sups := v_sups || jsonb_build_array(jsonb_build_object(
        'id', v_sup.id, 'name', v_sup.name, 'price', v_sup_price));
    end loop;

    if jsonb_array_length(v_item.prices) > 1 then
      v_label := nullif(coalesce(v_item.columns ->> v_variant, ''), '');
    else
      v_label := null;
    end if;

    v_line_total := v_unit * v_qty;

    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.id,
      'variant', v_variant,
      'position', v_count,
      'name', v_item.name,
      'size_label', v_label,
      'base_price', v_base,
      'supplements', v_sups,
      'unit_price', v_unit,
      'qty', v_qty,
      'line_total', v_line_total
    ));
    v_count := v_count + 1;
  end loop;

  return v_out;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. place_order: same API + token, idempotency, honeypot, rate limits
-- ---------------------------------------------------------------------
create or replace function public.place_order(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_settings public.restaurant_settings;
  v_type text;
  v_name text;
  v_phone text;
  v_addr text;
  v_notes text;
  v_lang text;
  v_lat double precision;
  v_lng double precision;
  v_zone public.delivery_zones;
  v_fee numeric(10,2) := 0;
  v_subtotal numeric(10,2);
  v_total numeric(10,2);
  v_order_id uuid := gen_random_uuid();
  v_number text;
  v_now timestamptz := now();
  v_order_items jsonb;
  v_token text := public.new_track_token();
  v_ref uuid;
  v_ip text;
  v_existing public.orders;
  v_pending int;
  v_rejected int;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  -- honeypot: real customers never fill this hidden field
  if coalesce(p->>'hp', '') <> '' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  -- idempotency key: the same checkout retried (or double-tapped) returns the
  -- original order instead of creating a duplicate.
  begin
    v_ref := nullif(btrim(coalesce(p->>'client_ref', '')), '')::uuid;
  exception when others then
    v_ref := null;
  end;
  if v_ref is not null then
    select * into v_existing
      from public.orders
     where client_ref = v_ref and deleted_at is null
     limit 1;
    if found then
      return jsonb_build_object(
        'id', v_existing.id,
        'order_number', v_existing.order_number,
        'status', v_existing.status,
        'subtotal', v_existing.subtotal,
        'delivery_fee', v_existing.delivery_fee,
        'total', v_existing.total,
        'created_at', v_existing.created_at,
        'track_token', v_existing.track_token
      );
    end if;
  end if;

  perform public.purge_trash();

  v_ip := public.request_ip();
  -- anti-flood: at most 12 orders per IP every 10 minutes
  perform public.rate_limit_hit('order:ip:' || v_ip, 12, 600);

  select * into v_settings from public.restaurant_settings where id = 1;
  if not found or not v_settings.ordering_enabled then
    raise exception 'ORDERING_CLOSED' using errcode = 'P0001';
  end if;

  v_type := coalesce(p->>'type', 'delivery');
  if v_type not in ('delivery', 'pickup') then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  v_name := btrim(coalesce(p->>'name', ''));
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    raise exception 'NAME' using errcode = 'P0001';
  end if;

  v_phone := public.norm_phone(p->>'phone');
  if v_phone !~ '^0[567][0-9]{8}$' then
    raise exception 'PHONE' using errcode = 'P0001';
  end if;

  -- anti-spam per phone number: 1 order / 20 s, 5 / 10 min, max 3 active
  perform public.rate_limit_hit('order:phone-burst:' || v_phone, 1, 20);
  perform public.rate_limit_hit('order:phone:' || v_phone, 5, 600);

  select count(*) into v_pending
    from public.orders
   where customer_phone = v_phone
     and deleted_at is null
     and status in ('pending', 'approved', 'preparing', 'out_for_delivery');
  if v_pending >= 3 then
    raise exception 'TOO_MANY_ORDERS' using errcode = 'P0001';
  end if;

  select count(*) into v_rejected
    from public.orders
   where customer_phone = v_phone
     and deleted_at is null
     and status = 'rejected'
     and created_at > now() - interval '24 hours';
  if v_rejected >= 4 then
    raise exception 'ORDER_BLOCKED' using errcode = 'P0001';
  end if;

  v_notes := nullif(btrim(coalesce(p->>'notes', '')), '');
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'NOTES' using errcode = 'P0001';
  end if;

  v_lang := coalesce(p->>'language', 'en');
  if v_lang not in ('en', 'fr', 'ar') then
    v_lang := 'en';
  end if;

  if v_type = 'delivery' then
    v_addr := nullif(btrim(coalesce(p->>'address', '')), '');
    if char_length(v_addr) > 300 then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    begin
      v_lat := (p->'location'->>'lat')::double precision;
      v_lng := (p->'location'->>'lng')::double precision;
    exception when others then
      v_lat := null;
      v_lng := null;
    end;
    if v_lat is not null and (v_lat < -90 or v_lat > 90) then v_lat := null; end if;
    if v_lng is not null and (v_lng < -180 or v_lng > 180) then v_lng := null; end if;
    if v_lat is null or v_lng is null then
      v_lat := null;
      v_lng := null;
    end if;
    if v_addr is null and v_lat is null then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    select * into v_zone
      from public.delivery_zones z
     where z.id = p->>'zone_id' and z.is_active;
    if not found then
      raise exception 'ZONE' using errcode = 'P0001';
    end if;
    v_fee := v_zone.fee;
  end if;

  v_order_items := public.price_order_items(p->'items');
  select coalesce(sum((x->>'line_total')::numeric), 0)
    into v_subtotal
    from jsonb_array_elements(v_order_items) x;
  v_total := v_subtotal + v_fee;

  v_number := 'SF-'
    || to_char(v_now at time zone 'Africa/Algiers', 'YYMMDD')
    || '-' || lpad(nextval('public.order_number_seq')::text, 4, '0');

  begin
    insert into public.orders (
      id, order_number, status, type, customer_name, customer_phone,
      address, location_lat, location_lng, zone_id, zone_name,
      delivery_fee, subtotal, total, notes, language, created_at, updated_at,
      track_token, client_ref
    ) values (
      v_order_id, v_number, 'pending', v_type, v_name, v_phone,
      v_addr, v_lat, v_lng,
      case when v_type = 'delivery' then v_zone.id else null end,
      case when v_type = 'delivery' then v_zone.name else null end,
      v_fee, v_subtotal, v_total, v_notes, v_lang, v_now, v_now,
      v_token, v_ref
    );
  exception when unique_violation then
    if v_ref is not null then
      select * into v_existing
        from public.orders
       where client_ref = v_ref and deleted_at is null
       limit 1;
      if found then
        return jsonb_build_object(
          'id', v_existing.id,
          'order_number', v_existing.order_number,
          'status', v_existing.status,
          'subtotal', v_existing.subtotal,
          'delivery_fee', v_existing.delivery_fee,
          'total', v_existing.total,
          'created_at', v_existing.created_at,
          'track_token', v_existing.track_token
        );
      end if;
    end if;
    raise;
  end;

  insert into public.order_items (
    order_id, item_id, variant, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v_order_id, x.item_id, x.variant, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_order_items) as x(
      item_id uuid, variant int, position int, name jsonb, size_label text,
      base_price numeric, supplements jsonb, unit_price numeric,
      qty int, line_total numeric
    );

  return jsonb_build_object(
    'id', v_order_id,
    'order_number', v_number,
    'status', 'pending',
    'subtotal', v_subtotal,
    'delivery_fee', v_fee,
    'total', v_total,
    'created_at', v_now,
    'track_token', v_token
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 6. track_order: now takes ONLY the secret tracking token
-- ---------------------------------------------------------------------
drop function if exists public.track_order(text, text);

create or replace function public.track_order(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_items jsonb;
  v_token text := lower(btrim(coalesce(p_token, '')));
begin
  perform public.rate_limit_hit('track:ip:' || public.request_ip(), 40, 60);

  if v_token !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  perform public.rate_limit_hit('track:tok:' || v_token, 30, 60);

  if random() < 0.05 then
    perform public.purge_trash();
  end if;

  select * into v
    from public.orders o
   where o.track_token = v_token
     and o.deleted_at is null;
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', oi.item_id,
           'variant', oi.variant,
           'name', oi.name,
           'size_label', oi.size_label,
           'supplements', oi.supplements,
           'qty', oi.qty,
           'unit_price', oi.unit_price,
           'line_total', oi.line_total
         ) order by oi.position), '[]'::jsonb)
    into v_items
    from public.order_items oi
   where oi.order_id = v.id;

  return jsonb_build_object(
    'order_number', v.order_number,
    'status', v.status,
    'type', v.type,
    'customer_name', v.customer_name,
    'address', v.address,
    'zone_id', v.zone_id,
    'zone_name', v.zone_name,
    'delivery_fee', v.delivery_fee,
    'subtotal', v.subtotal,
    'total', v.total,
    'notes', v.notes,
    'status_note', v.status_note,
    'created_at', v.created_at,
    'updated_at', v.updated_at,
    'edited_at', v.edited_at,
    'edit_count', v.edit_count,
    'approved_at', v.approved_at,
    'preparing_at', v.preparing_at,
    'out_for_delivery_at', v.out_for_delivery_at,
    'delivered_at', v.delivered_at,
    'rejected_at', v.rejected_at,
    'can_edit', v.status in ('pending', 'approved', 'preparing'),
    'items', v_items
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 7. edit_order: customer edits their own order using the tracking token
--    Allowed while status is pending / approved / preparing.
-- ---------------------------------------------------------------------
create or replace function public.edit_order(p_token text, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_token text := lower(btrim(coalesce(p_token, '')));
  v_type text;
  v_addr text;
  v_notes text;
  v_lat double precision;
  v_lng double precision;
  v_zone public.delivery_zones;
  v_fee numeric(10,2) := 0;
  v_items jsonb;
  v_subtotal numeric(10,2);
  v_total numeric(10,2);
  v_now timestamptz := now();
begin
  perform public.rate_limit_hit('edit:ip:' || public.request_ip(), 20, 600);

  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;
  if v_token !~ '^[0-9a-f]{64}$' then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  perform public.rate_limit_hit('edit:tok:' || v_token, 15, 600);

  select * into v
    from public.orders
   where track_token = v_token
     and deleted_at is null
   for update;
  if not found then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  if v.status not in ('pending', 'approved', 'preparing') then
    raise exception 'NOT_EDITABLE' using errcode = 'P0001';
  end if;

  v_type := v.type;
  v_notes := nullif(btrim(coalesce(p->>'notes', '')), '');
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'NOTES' using errcode = 'P0001';
  end if;

  v_addr := null;
  v_lat := null;
  v_lng := null;
  if v_type = 'delivery' then
    v_addr := nullif(btrim(coalesce(p->>'address', '')), '');
    if v_addr is not null and char_length(v_addr) > 300 then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    begin
      v_lat := (p->'location'->>'lat')::double precision;
      v_lng := (p->'location'->>'lng')::double precision;
    exception when others then
      v_lat := null;
      v_lng := null;
    end;
    if v_lat is not null and (v_lat < -90 or v_lat > 90) then v_lat := null; end if;
    if v_lng is not null and (v_lng < -180 or v_lng > 180) then v_lng := null; end if;
    if v_lat is null or v_lng is null then
      v_lat := null;
      v_lng := null;
    end if;
    -- Missing pieces fall back to what the order already has.
    if v_addr is null then
      v_addr := v.address;
    end if;
    if v_lat is null then
      v_lat := v.location_lat;
      v_lng := v.location_lng;
    end if;
    if v_addr is null and v_lat is null then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    select * into v_zone
      from public.delivery_zones z
     where z.id = coalesce(nullif(p->>'zone_id', ''), v.zone_id)
       and z.is_active;
    if not found then
      raise exception 'ZONE' using errcode = 'P0001';
    end if;
    v_fee := v_zone.fee;
  end if;

  v_items := public.price_order_items(p->'items');
  select coalesce(sum((x->>'line_total')::numeric), 0)
    into v_subtotal
    from jsonb_array_elements(v_items) x;
  v_total := v_subtotal + v_fee;

  update public.orders set
    address = v_addr,
    location_lat = v_lat,
    location_lng = v_lng,
    zone_id = case when v_type = 'delivery' then v_zone.id else null end,
    zone_name = case when v_type = 'delivery' then v_zone.name else null end,
    delivery_fee = v_fee,
    subtotal = v_subtotal,
    total = v_total,
    notes = v_notes,
    edited_at = v_now,
    edit_count = coalesce(edit_count, 0) + 1,
    updated_at = v_now
  where id = v.id
  returning * into v;

  delete from public.order_items where order_id = v.id;
  insert into public.order_items (
    order_id, item_id, variant, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v.id, x.item_id, x.variant, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_items) as x(
      item_id uuid, variant int, position int, name jsonb, size_label text,
      base_price numeric, supplements jsonb, unit_price numeric,
      qty int, line_total numeric
    );

  return jsonb_build_object(
    'order_number', v.order_number,
    'status', v.status,
    'subtotal', v.subtotal,
    'delivery_fee', v.delivery_fee,
    'total', v.total,
    'notes', v.notes,
    'edited_at', v.edited_at,
    'edit_count', v.edit_count,
    'can_edit', true
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 8. New-order feed: ignore orders that are in the trash
-- ---------------------------------------------------------------------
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
            and o.deleted_at is null
          order by o.created_at desc
          limit 30
        ) t
      ) x
    ), '[]'::jsonb)
  );
$$;

-- ---------------------------------------------------------------------
-- 9. Privileges
-- ---------------------------------------------------------------------
revoke all on function public.new_track_token() from public, anon, authenticated;
revoke all on function public.request_ip() from public, anon, authenticated;
revoke all on function public.rate_limit_hit(text, int, int) from public, anon, authenticated;
revoke all on function public.purge_trash() from public, anon, authenticated;
revoke all on function public.price_order_items(jsonb) from public, anon, authenticated;

revoke all on function public.place_order(jsonb) from public, anon, authenticated;
revoke all on function public.track_order(text) from public, anon, authenticated;
revoke all on function public.edit_order(text, jsonb) from public, anon, authenticated;
revoke all on function public.delete_orders(uuid[], timestamptz, boolean, boolean) from public, anon, authenticated;
revoke all on function public.trash_list() from public, anon, authenticated;
revoke all on function public.trash_restore(uuid[]) from public, anon, authenticated;
revoke all on function public.trash_delete(uuid[]) from public, anon, authenticated;
revoke all on function public.trash_empty() from public, anon, authenticated;

grant execute on function public.place_order(jsonb) to anon, authenticated;
grant execute on function public.track_order(text) to anon, authenticated;
grant execute on function public.edit_order(text, jsonb) to anon, authenticated;
grant execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) to authenticated;
grant execute on function public.trash_list() to authenticated;
grant execute on function public.trash_restore(uuid[]) to authenticated;
grant execute on function public.trash_delete(uuid[]) to authenticated;
grant execute on function public.trash_empty() to authenticated;

notify pgrst, 'reload schema';
