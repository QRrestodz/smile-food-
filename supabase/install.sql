-- =====================================================================
-- Smile Food - ONE-PASTE INSTALL (schema + seed)
-- Paste this WHOLE file in Supabase -> SQL Editor -> Run.
-- It creates the tables, security rules and functions, then loads the
-- current menu. Safe to re-run. (Same as running schema.sql then seed.sql.)
-- =====================================================================

-- =====================================================================
-- Smile Food — Supabase schema (menu, orders, admin dashboard)
-- Run this ONCE in Supabase → SQL Editor, then run seed.sql.
-- Safe to re-run: tables/policies/functions are created idempotently and
-- existing data (orders, edited menu) is never dropped.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------

-- Users allowed to open the admin dashboard (rows are added manually, see
-- SETUP-GUIDE.md — creating an Auth user does NOT grant admin by itself).
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Ingredient / detail labels shown under dish names. `key` is referenced by
-- menu_items.ingredients (e.g. "chk" -> chicken / poulet / دجاج).
create table if not exists public.labels (
  key text primary key,
  name jsonb not null,                -- {en, fr, ar}
  position int not null default 0
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  position int not null default 0,
  emoji text not null default '🍽',
  name jsonb not null,                -- {en, fr, ar}
  note jsonb,                         -- {en, fr, ar} or null
  is_visible boolean not null default true,
  sides_label boolean not null default false, -- true = "Sides" instead of "Supplements"
  created_at timestamptz not null default now()
);

-- A group is a block of dishes inside a category that share the same size
-- columns (e.g. one table for "Soup", one for "Bourak"; or M/L/XL sizes).
create table if not exists public.menu_groups (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  position int not null default 0,
  title jsonb,                        -- {en, fr, ar} or null
  columns jsonb not null default '[""]'::jsonb check (jsonb_typeof(columns) = 'array'),
  created_at timestamptz not null default now()
);
create index if not exists menu_groups_category_idx on public.menu_groups (category_id, position);

create table if not exists public.menu_items (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  group_id uuid not null references public.menu_groups(id) on delete cascade,
  position int not null default 0,
  name jsonb not null,                -- {en, fr, ar}
  ingredients jsonb not null default '[]'::jsonb check (jsonb_typeof(ingredients) = 'array'),
  prices jsonb not null check (jsonb_typeof(prices) = 'array'), -- [300] or [500, 900, 1500]
  is_available boolean not null default true,
  is_visible boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists menu_items_group_idx on public.menu_items (group_id, position);
create index if not exists menu_items_category_idx on public.menu_items (category_id);

-- Category-level extras (supplements / sides). `prices` is usually one number
-- ([200]) but can vary by dish size, e.g. [100, 150, 200].
create table if not exists public.supplements (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  position int not null default 0,
  name jsonb not null,
  prices jsonb not null default '[0]'::jsonb check (jsonb_typeof(prices) = 'array'),
  is_available boolean not null default true
);
create index if not exists supplements_category_idx on public.supplements (category_id, position);

create table if not exists public.delivery_zones (
  id text primary key,
  position int not null default 0,
  name jsonb not null,
  fee numeric(10,2) not null default 0 check (fee >= 0),
  is_active boolean not null default true
);

create table if not exists public.restaurant_settings (
  id int primary key default 1 check (id = 1),
  shop jsonb not null default '{"lat":null,"lng":null,"url":"","addr":{"en":"","fr":"","ar":""}}'::jsonb,
  whatsapp text not null default '',
  currency text not null default 'DA',
  ordering_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

create sequence if not exists public.order_number_seq;

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','preparing','out_for_delivery','delivered')),
  type text not null check (type in ('delivery','pickup')),
  customer_name text not null,
  customer_phone text not null,
  address text,
  location_lat double precision,
  location_lng double precision,
  zone_id text,
  zone_name jsonb,
  delivery_fee numeric(10,2) not null default 0 check (delivery_fee >= 0),
  subtotal numeric(10,2) not null check (subtotal >= 0),
  total numeric(10,2) not null check (total >= 0),
  notes text,
  language text not null default 'en' check (language in ('en','fr','ar')),
  status_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  approved_at timestamptz,
  preparing_at timestamptz,
  out_for_delivery_at timestamptz,
  delivered_at timestamptz,
  rejected_at timestamptz
);
create index if not exists orders_created_at_idx on public.orders (created_at desc);
create index if not exists orders_status_idx on public.orders (status);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  item_id uuid references public.menu_items(id) on delete set null,
  position int not null default 0,
  name jsonb not null,                -- snapshot of the dish name
  size_label text,                    -- "M" / "L" / "XL" / null (single size)
  base_price numeric(10,2) not null check (base_price >= 0),
  supplements jsonb not null default '[]'::jsonb, -- [{id, name:{en,fr,ar}, price}]
  unit_price numeric(10,2) not null check (unit_price >= 0),
  qty int not null check (qty > 0 and qty <= 99),
  line_total numeric(10,2) not null check (line_total >= 0)
);
create index if not exists order_items_order_idx on public.order_items (order_id, position);

-- ---------------------------------------------------------------------
-- Helper functions
-- ---------------------------------------------------------------------

-- Normalise an Algerian phone number to 0XXXXXXXXX
-- ("+213 781 673 388" -> "0781673388").
create or replace function public.norm_phone(raw text)
returns text
language sql
immutable
as $$
  select regexp_replace(
           regexp_replace(coalesce(raw, ''), '[^0-9+]', '', 'g'),
           '^(\+|00)?213', '0');
$$;

-- True when the caller is a signed-in user listed in public.admins.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------

alter table public.admins enable row level security;
alter table public.labels enable row level security;
alter table public.categories enable row level security;
alter table public.menu_groups enable row level security;
alter table public.menu_items enable row level security;
alter table public.supplements enable row level security;
alter table public.delivery_zones enable row level security;
alter table public.restaurant_settings enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- labels: everyone reads, admins write
drop policy if exists labels_read on public.labels;
create policy labels_read on public.labels
  for select to anon, authenticated using (true);
drop policy if exists labels_write on public.labels;
create policy labels_write on public.labels
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- categories: the public sees visible ones, admins see and edit everything
drop policy if exists categories_read on public.categories;
create policy categories_read on public.categories
  for select to anon, authenticated
  using (is_visible or public.is_admin());
drop policy if exists categories_write on public.categories;
create policy categories_write on public.categories
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- groups
drop policy if exists menu_groups_read on public.menu_groups;
create policy menu_groups_read on public.menu_groups
  for select to anon, authenticated
  using (
    public.is_admin()
    or exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
  );
drop policy if exists menu_groups_write on public.menu_groups;
create policy menu_groups_write on public.menu_groups
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- items (is_available = "sold out" is still shown to customers, is_visible = hidden)
drop policy if exists menu_items_read on public.menu_items;
create policy menu_items_read on public.menu_items
  for select to anon, authenticated
  using (
    public.is_admin()
    or (
      is_visible
      and exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
    )
  );
drop policy if exists menu_items_write on public.menu_items;
create policy menu_items_write on public.menu_items
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- supplements
drop policy if exists supplements_read on public.supplements;
create policy supplements_read on public.supplements
  for select to anon, authenticated
  using (
    public.is_admin()
    or exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
  );
drop policy if exists supplements_write on public.supplements;
create policy supplements_write on public.supplements
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- delivery zones
drop policy if exists delivery_zones_read on public.delivery_zones;
create policy delivery_zones_read on public.delivery_zones
  for select to anon, authenticated
  using (is_active or public.is_admin());
drop policy if exists delivery_zones_write on public.delivery_zones;
create policy delivery_zones_write on public.delivery_zones
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- restaurant settings
drop policy if exists restaurant_settings_read on public.restaurant_settings;
create policy restaurant_settings_read on public.restaurant_settings
  for select to anon, authenticated using (true);
drop policy if exists restaurant_settings_write on public.restaurant_settings;
create policy restaurant_settings_write on public.restaurant_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- orders: only admins can read them; customers create them through place_order()
drop policy if exists orders_read on public.orders;
create policy orders_read on public.orders
  for select to authenticated using (public.is_admin());
drop policy if exists order_items_read on public.order_items;
create policy order_items_read on public.order_items
  for select to authenticated using (public.is_admin());

-- ---------------------------------------------------------------------
-- place_order: customer checkout (callable by anyone, validates everything
-- and recomputes every price from the database — client prices are ignored)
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
  v_subtotal numeric(10,2) := 0;
  v_total numeric(10,2);
  v_item record;
  v_sup record;
  v_line record;
  v_items jsonb;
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
  v_order_id uuid := gen_random_uuid();
  v_number text;
  v_now timestamptz := now();
  v_order_items jsonb := '[]'::jsonb;
begin
  select * into v_settings from public.restaurant_settings where id = 1;
  if not found or not v_settings.ordering_enabled then
    raise exception 'ORDERING_CLOSED' using errcode = 'P0001';
  end if;

  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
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

  v_items := p->'items';
  if v_items is null or jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) = 0 then
    raise exception 'EMPTY' using errcode = 'P0001';
  end if;
  if jsonb_array_length(v_items) > 60 then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  for v_line in
    select value, ordinality from jsonb_array_elements(v_items) with ordinality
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
    v_subtotal := v_subtotal + v_line_total;

    v_order_items := v_order_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.id,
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

  v_total := v_subtotal + v_fee;
  v_number := 'SF-'
    || to_char(v_now at time zone 'Africa/Algiers', 'YYMMDD')
    || '-' || lpad(nextval('public.order_number_seq')::text, 4, '0');

  insert into public.orders (
    id, order_number, status, type, customer_name, customer_phone,
    address, location_lat, location_lng, zone_id, zone_name,
    delivery_fee, subtotal, total, notes, language, created_at, updated_at
  ) values (
    v_order_id, v_number, 'pending', v_type, v_name, v_phone,
    v_addr, v_lat, v_lng,
    case when v_type = 'delivery' then v_zone.id else null end,
    case when v_type = 'delivery' then v_zone.name else null end,
    v_fee, v_subtotal, v_total, v_notes, v_lang, v_now, v_now
  );

  insert into public.order_items (
    order_id, item_id, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v_order_id, x.item_id, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_order_items) as x(
      item_id uuid, position int, name jsonb, size_label text,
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
    'created_at', v_now
  );
end;
$$;

-- ---------------------------------------------------------------------
-- track_order: customer order tracking (needs order number + phone)
-- ---------------------------------------------------------------------
create or replace function public.track_order(p_number text, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_items jsonb;
begin
  select * into v
    from public.orders o
   where upper(o.order_number) = upper(btrim(coalesce(p_number, '')))
     and o.customer_phone = public.norm_phone(p_phone);
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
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
    'zone_name', v.zone_name,
    'delivery_fee', v.delivery_fee,
    'subtotal', v.subtotal,
    'total', v.total,
    'notes', v.notes,
    'status_note', v.status_note,
    'created_at', v.created_at,
    'approved_at', v.approved_at,
    'preparing_at', v.preparing_at,
    'out_for_delivery_at', v.out_for_delivery_at,
    'delivered_at', v.delivered_at,
    'rejected_at', v.rejected_at,
    'items', v_items
  );
end;
$$;

-- ---------------------------------------------------------------------
-- update_order_status: admin action with enforced workflow
--   pending -> approved | rejected
--   approved -> preparing | rejected
--   preparing -> out_for_delivery (delivery only) | delivered (pickup only) | rejected
--   out_for_delivery -> delivered
-- ---------------------------------------------------------------------
create or replace function public.update_order_status(
  p_order_id uuid,
  p_status text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_now timestamptz := now();
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;

  select * into v from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;

  if not (
       (v.status = 'pending'          and p_status in ('approved', 'rejected'))
    or (v.status = 'approved'         and p_status in ('preparing', 'rejected'))
    or (v.status = 'preparing'        and (
          p_status = 'rejected'
          or (p_status = 'out_for_delivery' and v.type = 'delivery')
          or (p_status = 'delivered' and v.type = 'pickup')
       ))
    or (v.status = 'out_for_delivery' and p_status = 'delivered')
  ) then
    raise exception 'BAD_TRANSITION' using errcode = 'P0001';
  end if;

  update public.orders set
    status = p_status,
    updated_at = v_now,
    approved_at        = case when p_status = 'approved'         then v_now else approved_at end,
    preparing_at       = case when p_status = 'preparing'        then v_now else preparing_at end,
    out_for_delivery_at = case when p_status = 'out_for_delivery' then v_now else out_for_delivery_at end,
    delivered_at       = case when p_status = 'delivered'        then v_now else delivered_at end,
    rejected_at        = case when p_status = 'rejected'         then v_now else rejected_at end,
    status_note        = case when p_status = 'rejected'
                              then nullif(left(btrim(coalesce(p_note, '')), 300), '')
                              else null end
  where id = p_order_id
  returning * into v;

  return jsonb_build_object('id', v.id, 'status', v.status, 'updated_at', v.updated_at);
end;
$$;

-- ---------------------------------------------------------------------
-- delete_orders: admin-only order history cleanup (same as supabase/order-delete.sql)
--   p_ids = explicit ids, or p_since = delete created_at >= timestamp, or p_all = true.
--   p_preview = true only counts what would be deleted (returns count + active).
-- ---------------------------------------------------------------------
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

-- ---------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------
grant usage on schema public to anon, authenticated;

grant select on public.labels, public.categories, public.menu_groups,
  public.menu_items, public.supplements, public.delivery_zones,
  public.restaurant_settings to anon, authenticated;

grant insert, update, delete on public.labels, public.categories,
  public.menu_groups, public.menu_items, public.supplements,
  public.delivery_zones to authenticated;
grant update on public.restaurant_settings to authenticated;

-- Orders are written only through place_order() / update_order_status();
-- admins can read them through the API.
revoke all on public.admins, public.orders, public.order_items from anon, authenticated;
grant select on public.orders, public.order_items to authenticated;

revoke execute on function public.is_admin() from public;
revoke execute on function public.place_order(jsonb) from public;
revoke execute on function public.track_order(text, text) from public;
revoke execute on function public.update_order_status(uuid, text, text) from public;
revoke execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) from public;
grant execute on function public.norm_phone(text) to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.place_order(jsonb) to anon, authenticated;
grant execute on function public.track_order(text, text) to anon, authenticated;
grant execute on function public.update_order_status(uuid, text, text) to authenticated;
grant execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) to authenticated;

notify pgrst, 'reload schema';

-- =====================================================================
-- Smile Food — initial data
-- Generated by dev/build-seed.mjs from the menu originally hard-coded in
-- index.html. Run this ONCE after schema.sql (Supabase SQL Editor).
-- Uses fixed ids + "on conflict do nothing", so re-running it never
-- overwrites changes made later from the admin dashboard.
-- =====================================================================
begin;

insert into public.labels (key, name, "position") values
  ('tom', '{"en":"Tomato sauce","fr":"Sauce tomate","ar":"صلصة الطماطم"}'::jsonb, 0),
  ('ched', '{"en":"cheddar","fr":"cheddar","ar":"شيدر"}'::jsonb, 1),
  ('ol', '{"en":"olive","fr":"olives","ar":"زيتون"}'::jsonb, 2),
  ('anch', '{"en":"anchovies","fr":"anchois","ar":"أنشوجة"}'::jsonb, 3),
  ('veg', '{"en":"vegetables","fr":"légumes","ar":"خضار"}'::jsonb, 4),
  ('mush', '{"en":"mushroom","fr":"champignons","ar":"فطر"}'::jsonb, 5),
  ('chk', '{"en":"chicken","fr":"poulet","ar":"دجاج"}'::jsonb, 6),
  ('smk', '{"en":"smoked chicken","fr":"poulet fumé","ar":"دجاج مدخّن"}'::jsonb, 7),
  ('mrg', '{"en":"merguez","fr":"merguez","ar":"نقانق المرقاز"}'::jsonb, 8),
  ('tuna', '{"en":"tuna","fr":"thon","ar":"تونة"}'::jsonb, 9),
  ('mince', '{"en":"minced meat","fr":"viande hachée","ar":"لحم مفروم"}'::jsonb, 10),
  ('egg', '{"en":"eggs","fr":"œufs","ar":"بيض"}'::jsonb, 11),
  ('m3', '{"en":"3 meats","fr":"3 viandes","ar":"ثلاثة أنواع من اللحوم"}'::jsonb, 12),
  ('c3', '{"en":"3 cheeses","fr":"3 fromages","ar":"ثلاثة أنواع من الجبن"}'::jsonb, 13),
  ('rice', '{"en":"rice","fr":"riz","ar":"أرز"}'::jsonb, 14),
  ('corn', '{"en":"corn","fr":"maïs","ar":"ذرة"}'::jsonb, 15),
  ('tmt', '{"en":"tomato","fr":"tomate","ar":"طماطم"}'::jsonb, 16),
  ('peas', '{"en":"peas","fr":"petits pois","ar":"بازلاء"}'::jsonb, 17),
  ('mayo', '{"en":"mayonnaise","fr":"mayonnaise","ar":"مايونيز"}'::jsonb, 18),
  ('fus', '{"en":"fusilli pasta","fr":"pâtes fusilli","ar":"معكرونة فوزيلي"}'::jsonb, 19),
  ('cher', '{"en":"cherry tomato","fr":"tomates cerises","ar":"طماطم كرزية"}'::jsonb, 20),
  ('gher', '{"en":"gherkins","fr":"cornichons","ar":"مخلل الخيار"}'::jsonb, 21),
  ('bol', '{"en":"black olives","fr":"olives noires","ar":"زيتون أسود"}'::jsonb, 22),
  ('ch', '{"en":"cheese","fr":"fromage","ar":"جبن"}'::jsonb, 23),
  ('rom', '{"en":"romaine lettuce","fr":"laitue romaine","ar":"خس روماني"}'::jsonb, 24),
  ('bread', '{"en":"bread","fr":"pain","ar":"خبز"}'::jsonb, 25),
  ('single', '{"en":"(single size)","fr":"(taille unique)","ar":"(مقاس واحد)"}'::jsonb, 26),
  ('meat', '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, 27),
  ('ws', '{"en":"White sauce","fr":"Sauce blanche","ar":"صلصة بيضاء"}'::jsonb, 28),
  ('cheeses', '{"en":"Cheeses","fr":"Fromages","ar":"جبن"}'::jsonb, 29),
  ('cs', '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, 30),
  ('cso', '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, 31),
  ('egs', '{"en":"Egg","fr":"Œuf","ar":"بيضة"}'::jsonb, 32),
  ('gr', '{"en":"Gratinée","fr":"Gratinée","ar":"تغطية بالجبن المذوّب"}'::jsonb, 33),
  ('red', '{"en":"Red cheese","fr":"Fromage rouge","ar":"جبن أحمر"}'::jsonb, 34),
  ('gru', '{"en":"Gruyère cheese","fr":"Gruyère","ar":"جبن غرويير"}'::jsonb, 35),
  ('cam', '{"en":"Camembert cheese","fr":"Camembert","ar":"جبن كامومبير"}'::jsonb, 36),
  ('sal', '{"en":"Salad","fr":"Salade","ar":"سلطة"}'::jsonb, 37),
  ('fr', '{"en":"Fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, 38),
  ('ri', '{"en":"Rice","fr":"Riz","ar":"أرز"}'::jsonb, 39),
  ('mi', '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, 40)
on conflict (key) do nothing;

insert into public.categories (id, "position", emoji, name, note, is_visible, sides_label) values
  ('5dc8d559-28ad-4793-8dcc-5349cc361ed0', 0, '🍕', '{"en":"Pizza","fr":"Pizza","ar":"بيتزا"}'::jsonb, '{"en":"Sizes: M / L / XL. Margherita, Napolitaine and Végétarienne come in a single size.","fr":"Tailles : M / L / XL. La Margherita, la Napolitaine et la Végétarienne existent en une seule taille.","ar":"المقاسات: M / L / XL. تتوفر مارغريتا ونابوليتانا والنباتية بمقاس واحد."}'::jsonb, true, false),
  ('b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 1, '🍔', '{"en":"Burgers","fr":"Burgers","ar":"برغر"}'::jsonb, null, true, false),
  ('684e78d7-592d-4ad4-8c21-acdf217e9ae2', 2, '🥪', '{"en":"Sandwiches","fr":"Sandwichs","ar":"ساندويتشات"}'::jsonb, null, true, false),
  ('947a8782-830b-4dff-811e-f288a24f5985', 3, '🌯', '{"en":"Tacos","fr":"Tacos","ar":"تاكوس"}'::jsonb, null, true, false),
  ('f47c65b5-e6f9-4cd5-86fe-1045719aebdd', 4, '🥟', '{"en":"Soufflet","fr":"Soufflet","ar":"سوفليه"}'::jsonb, null, true, false),
  ('98b64295-22e7-4687-8670-fd56741b134b', 5, '🍗', '{"en":"Chicken dishes","fr":"Plats à base de poulet","ar":"أطباق الدجاج"}'::jsonb, null, true, false),
  ('f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', 6, '🥩', '{"en":"Meat dishes","fr":"Plats à base de viande","ar":"أطباق اللحوم"}'::jsonb, null, true, false),
  ('4c0e83d7-e450-49a1-849e-b490755f9af8', 7, '🍝', '{"en":"Pastas","fr":"Pâtes","ar":"المعكرونة"}'::jsonb, null, true, false),
  ('066cca27-9a47-45f0-83c4-cded95a2b90f', 8, '🧀', '{"en":"Gratin","fr":"Gratins","ar":"غراتان"}'::jsonb, null, true, true),
  ('701ee45d-70d1-4379-805e-b2f1f3723e3a', 9, '🍲', '{"en":"Hot starters","fr":"Entrées chaudes","ar":"مقبلات ساخنة"}'::jsonb, null, true, false),
  ('2a6d7ace-673d-461d-8533-4838e90a637a', 10, '🥗', '{"en":"Cold starters","fr":"Entrées froides","ar":"مقبلات باردة"}'::jsonb, null, true, false),
  ('6dc914ed-6246-4c21-8a38-964d42c436e2', 11, '🍰', '{"en":"Desserts","fr":"Desserts","ar":"الحلويات"}'::jsonb, null, true, false),
  ('1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 12, '🧃', '{"en":"Juices","fr":"Jus","ar":"العصائر"}'::jsonb, null, true, false),
  ('2c762602-9639-4c81-8e97-ee788d037a52', 13, '🥤', '{"en":"Drinks","fr":"Boissons","ar":"المشروبات"}'::jsonb, null, true, false)
on conflict (id) do nothing;

insert into public.menu_groups (id, category_id, "position", title, columns) values
  ('0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', 0, null, '["M","L","XL"]'::jsonb),
  ('f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 0, null, '[""]'::jsonb),
  ('03a8ec1d-12f2-44b2-8f14-a51cea197408', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', 0, null, '[""]'::jsonb),
  ('484a63f4-6fc3-4537-8723-05e002eaf73b', '947a8782-830b-4dff-811e-f288a24f5985', 0, null, '["M","L","XL"]'::jsonb),
  ('2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', 0, null, '[""]'::jsonb),
  ('29625bc2-73a5-49ab-8ec0-1402a599ca64', '98b64295-22e7-4687-8670-fd56741b134b', 0, null, '[""]'::jsonb),
  ('874fbd4c-0bfe-442c-86f7-28713fa52de8', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', 0, null, '[""]'::jsonb),
  ('2a8214f2-4012-4c4a-8733-7c986ba7380a', '4c0e83d7-e450-49a1-849e-b490755f9af8', 0, null, '[""]'::jsonb),
  ('65af7ec1-5089-4e71-8500-33128c8375c3', '066cca27-9a47-45f0-83c4-cded95a2b90f', 0, null, '[""]'::jsonb),
  ('c0caa0e7-33a1-4107-8eae-300f099d3686', '701ee45d-70d1-4379-805e-b2f1f3723e3a', 0, '{"en":"Soup","fr":"Soupes","ar":"الشوربات"}'::jsonb, '[""]'::jsonb),
  ('3bdef47c-9aa8-4ce7-8296-da0f6be76393', '701ee45d-70d1-4379-805e-b2f1f3723e3a', 1, '{"en":"Bourak (2 pieces)","fr":"Bourak (2 pièces)","ar":"بوراك (قطعتان)"}'::jsonb, '[""]'::jsonb),
  ('eb5b51b3-aa2e-44ec-8c0f-05a9624c1747', '2a6d7ace-673d-461d-8533-4838e90a637a', 0, null, '[""]'::jsonb),
  ('f482e993-4e90-4df6-8953-891c06202566', '6dc914ed-6246-4c21-8a38-964d42c436e2', 0, null, '[""]'::jsonb),
  ('9448413d-91bd-4ece-8250-54bc6d4564a1', '6dc914ed-6246-4c21-8a38-964d42c436e2', 1, '{"en":"Crêpes","fr":"Crêpes","ar":"الكريب"}'::jsonb, '["Mordjane","Nutella"]'::jsonb),
  ('e4764395-1519-457e-8213-50bc17f3a7d5', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 0, null, '[""]'::jsonb),
  ('f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', '2c762602-9639-4c81-8e97-ee788d037a52', 0, null, '[""]'::jsonb)
on conflict (id) do nothing;

insert into public.menu_items (id, category_id, group_id, "position", name, ingredients, prices, is_available, is_visible) values
  ('8eec593c-2460-483c-8924-a3f7d565d402', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 0, '{"en":"Margherita","fr":"Margherita","ar":"Margherita"}'::jsonb, '["tom","ched","ol"]'::jsonb, '[300]'::jsonb, true, true),
  ('5d3f2ec9-c0fe-462f-8184-3e0871a247df', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 1, '{"en":"Napolitaine","fr":"Napolitaine","ar":"Napolitaine"}'::jsonb, '["tom","ched","ol","anch"]'::jsonb, '[350]'::jsonb, true, true),
  ('ec5979e6-1a88-4285-8e9f-e30ebd7c1b3f', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 2, '{"en":"Végétarienne","fr":"Végétarienne","ar":"Végétarienne"}'::jsonb, '["tom","ched","ol","veg","mush"]'::jsonb, '[400]'::jsonb, true, true),
  ('608bd2e0-ddab-4f70-817a-aa1fb1276e9e', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 3, '{"en":"Poulet","fr":"Poulet","ar":"Poulet"}'::jsonb, '["tom","ched","ol","chk"]'::jsonb, '[500,900,1500]'::jsonb, true, true),
  ('22fe1885-be83-485a-8e46-d67de093ccde', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 4, '{"en":"Poulet Fumé","fr":"Poulet Fumé","ar":"Poulet Fumé"}'::jsonb, '["tom","ched","ol","smk"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('047293b5-c038-4047-8cd5-13ee7a00e2b3', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 5, '{"en":"Poulet Marine","fr":"Poulet Marine","ar":"Poulet Marine"}'::jsonb, '["tom","ched","ol","chk"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('bcd2df71-3978-480b-8161-1da26dce3acc', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 6, '{"en":"Constantina","fr":"Constantina","ar":"Constantina"}'::jsonb, '["tom","ched","ol","mrg"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('c980fe8c-cb82-431e-82aa-d3669c316ede', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 7, '{"en":"Thon","fr":"Thon","ar":"Thon"}'::jsonb, '["tom","ched","ol","tuna"]'::jsonb, '[600,1100,1800]'::jsonb, true, true),
  ('300f1e96-a815-46ff-8094-a323eb5062f6', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 8, '{"en":"Calzon","fr":"Calzon","ar":"Calzon"}'::jsonb, '["tom","ched","ol","mince","egg"]'::jsonb, '[650,1200,1950]'::jsonb, true, true),
  ('80579bb3-e701-4b41-8bb7-897ee495abf8', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 9, '{"en":"3 Saisons","fr":"3 Saisons","ar":"3 Saisons"}'::jsonb, '["tom","ched","ol","m3"]'::jsonb, '[700,1300,2100]'::jsonb, true, true),
  ('0ec0fce8-e8e8-4d2f-829b-bd5018ced957', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 10, '{"en":"3 Fromages","fr":"3 Fromages","ar":"3 Fromages"}'::jsonb, '["tom","ol","c3"]'::jsonb, '[750,1400,1250]'::jsonb, true, true),
  ('d38c7733-fd7e-49d7-84f5-c0137cd4be54', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', '0410fc1c-57e8-4dfa-8df1-f8d4e4590c11', 11, '{"en":"4 Saisons","fr":"4 Saisons","ar":"4 Saisons"}'::jsonb, '["tom","ched","ol","chk","mince","tuna","mrg"]'::jsonb, '[800,1500,2400]'::jsonb, true, true),
  ('c0e16b6c-b692-4f9b-8151-d0db82c4ca9c', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 'f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 0, '{"en":"Burger Poulet Haché","fr":"Burger Poulet Haché","ar":"Burger Poulet Haché"}'::jsonb, '[]'::jsonb, '[200]'::jsonb, true, true),
  ('6e7c7d20-184b-41fe-88c0-c40b4deb59ed', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 'f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 1, '{"en":"Burger Poulet Pané","fr":"Burger Poulet Pané","ar":"Burger Poulet Pané"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('16da8696-1157-4c28-85d4-0b5e5859638c', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 'f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 2, '{"en":"Burger Viande Hachée","fr":"Burger Viande Hachée","ar":"Burger Viande Hachée"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('fdd3ab2f-6db4-44e1-8815-a9716f15a5fb', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 'f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 3, '{"en":"Big Mac","fr":"Big Mac","ar":"Big Mac"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('d8a8e156-e1a7-4e74-81c5-e836af5d2e31', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 'f5d34b6b-4cbf-4d3a-80c1-bca32c95ed4a', 4, '{"en":"Burger Smile","fr":"Burger Smile","ar":"Burger Smile"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('3a5e03bd-4792-4fa6-8c5d-ec8b6eefae2d', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 0, '{"en":"Chawarma","fr":"Chawarma","ar":"Chawarma"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('af1a9ff7-fb06-4292-8502-acf252cce712', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 1, '{"en":"Poulet Mariné","fr":"Poulet Mariné","ar":"Poulet Mariné"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('be67f8f8-6587-4bb2-852b-5f15ce1e0a1a', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 2, '{"en":"Poulet Haché","fr":"Poulet Haché","ar":"Poulet Haché"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('bf49bccf-34ad-4f6b-8711-79c1d6d931e9', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 3, '{"en":"Kebab Poulet","fr":"Kebab Poulet","ar":"Kebab Poulet"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('ecae7f30-4f76-4d7c-8b2d-5571242b8076', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 4, '{"en":"Merguez","fr":"Merguez","ar":"Merguez"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('50ae42bb-a539-4e1b-8a0b-7f0dc2600913', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 5, '{"en":"Sandwich Abats","fr":"Sandwich Abats","ar":"Sandwich Abats"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('a4285cf2-9308-490d-81c6-c128fdde0866', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', '03a8ec1d-12f2-44b2-8f14-a51cea197408', 6, '{"en":"Kebab Viande","fr":"Kebab Viande","ar":"Kebab Viande"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('ef03b694-7257-4771-87fc-3dcafee1b546', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 0, '{"en":"Tacos Chawarma","fr":"Tacos Chawarma","ar":"Tacos Chawarma"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('861be309-9930-43e0-8961-96d0fe9e2fe8', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 1, '{"en":"Tacos Poulet Haché","fr":"Tacos Poulet Haché","ar":"Tacos Poulet Haché"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('e223f4a7-9225-420d-8073-300a37dbea40', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 2, '{"en":"Tacos aux Abats","fr":"Tacos aux Abats","ar":"Tacos aux Abats"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('77673838-f570-4557-82b4-7dd3198e3b52', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 3, '{"en":"Tacos Viande Hachée","fr":"Tacos Viande Hachée","ar":"Tacos Viande Hachée"}'::jsonb, '[]'::jsonb, '[450,650,950]'::jsonb, true, true),
  ('aeac8f1e-f328-474a-8201-e49a59f56e3a', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 4, '{"en":"Tacos Mixte","fr":"Tacos Mixte","ar":"Tacos Mixte"}'::jsonb, '[]'::jsonb, '[450,650,950]'::jsonb, true, true),
  ('e9d36a1f-4324-4b03-88ee-ea6701a93069', '947a8782-830b-4dff-811e-f288a24f5985', '484a63f4-6fc3-4537-8723-05e002eaf73b', 5, '{"en":"Tacos Smile","fr":"Tacos Smile","ar":"Tacos Smile"}'::jsonb, '["single"]'::jsonb, '[600]'::jsonb, true, true),
  ('ea50700f-2dbe-4828-89d6-1af7600813e1', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 0, '{"en":"Soufflet Poulet","fr":"Soufflet Poulet","ar":"Soufflet Poulet"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('2e065140-5423-44cd-88ba-1664ddc8e88e', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 1, '{"en":"Soufflet Thon","fr":"Soufflet Thon","ar":"Soufflet Thon"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('acf0f01a-382a-4b01-87e1-b51ecf9769e2', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 2, '{"en":"Soufflet Viande Hachée","fr":"Soufflet Viande Hachée","ar":"Soufflet Viande Hachée"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('fa9ac4c9-889e-4636-872b-0e4727933b09', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 3, '{"en":"Soufflet Merguez","fr":"Soufflet Merguez","ar":"Soufflet Merguez"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('49d5407d-c74a-4839-8439-4db462519750', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 4, '{"en":"Soufflet Mixte","fr":"Soufflet Mixte","ar":"Soufflet Mixte"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('6942ddc5-6ceb-4ace-8635-1f710e5be1f7', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', '2c84c2a3-a453-4e24-87f8-65b159c0e2b1', 5, '{"en":"Soufflet 3 Fromages","fr":"Soufflet 3 Fromages","ar":"Soufflet 3 Fromages"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('4da145ff-311a-4077-8f7d-2054ee986275', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 0, '{"en":"Plat Chawarma","fr":"Plat Chawarma","ar":"Plat Chawarma"}'::jsonb, '[]'::jsonb, '[650]'::jsonb, true, true),
  ('b3109ee2-382e-443a-82cc-6327cb6a24e9', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 1, '{"en":"Plat Escalope Grillé","fr":"Plat Escalope Grillé","ar":"Plat Escalope Grillé"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('2b443ca2-c675-4d2d-872e-42002f1dd483', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 2, '{"en":"Plat Kebab Poulet","fr":"Plat Kebab Poulet","ar":"Plat Kebab Poulet"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('4030dfae-38d2-4ad0-87b2-9fabdd7770b1', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 3, '{"en":"Plat Cuisses Poulet Mariné","fr":"Plat Cuisses Poulet Mariné","ar":"Plat Cuisses Poulet Mariné"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('f434eaf5-d380-4a8d-8b4e-14f1fd850f8b', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 4, '{"en":"Plat Poulet à la Malinaise","fr":"Plat Poulet à la Malinaise","ar":"Plat Poulet à la Malinaise"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('9108554d-95ea-4473-814d-56a348e8e9ee', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 5, '{"en":"Plat Poulet Mariné","fr":"Plat Poulet Mariné","ar":"Plat Poulet Mariné"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('7030620a-9002-40b7-80b0-0750f54a5dc4', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 6, '{"en":"Plat Abats","fr":"Plat Abats","ar":"Plat Abats"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('a131c79d-d4d8-46bc-8db1-021b9f1eb23f', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 7, '{"en":"Plat Poulet à la Crème","fr":"Plat Poulet à la Crème","ar":"Plat Poulet à la Crème"}'::jsonb, '[]'::jsonb, '[850]'::jsonb, true, true),
  ('f483c2a2-f3bc-4853-8e8b-8460397d7cab', '98b64295-22e7-4687-8670-fd56741b134b', '29625bc2-73a5-49ab-8ec0-1402a599ca64', 8, '{"en":"Plat Cordon Bleu","fr":"Plat Cordon Bleu","ar":"Plat Cordon Bleu"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('6da8504a-c1bd-471e-88ec-6b6b8ea23228', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 0, '{"en":"Plat Kebab Viande","fr":"Plat Kebab Viande","ar":"Plat Kebab Viande"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('2894e926-66e4-438d-806c-b279f9648ac7', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 1, '{"en":"Plat Steak à Cheval","fr":"Plat Steak à Cheval","ar":"Plat Steak à Cheval"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('cc548f0a-1494-4433-8a56-510b1711d328', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 2, '{"en":"Plat Entrecôte de Bœuf","fr":"Plat Entrecôte de Bœuf","ar":"Plat Entrecôte de Bœuf"}'::jsonb, '[]'::jsonb, '[1300]'::jsonb, true, true),
  ('8dd09be9-74eb-481f-8f48-d4ddc1d07fe6', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 3, '{"en":"Machawi Smile Food (2 people)","fr":"Machawi Smile Food (2 personnes)","ar":"مشاوي سمايل فود (لشخصين)"}'::jsonb, '[]'::jsonb, '[2500]'::jsonb, true, true),
  ('285929e0-7761-4e41-8d84-d58d56e684ff', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 4, '{"en":"Machawi Smile Food (3 people)","fr":"Machawi Smile Food (3 personnes)","ar":"مشاوي سمايل فود (لثلاثة أشخاص)"}'::jsonb, '[]'::jsonb, '[3500]'::jsonb, true, true),
  ('7600ffc5-63c5-4190-8075-b68e402f5a02', 'f0b14cb2-bb36-4847-8e4e-1c22fe61cb9b', '874fbd4c-0bfe-442c-86f7-28713fa52de8', 5, '{"en":"Machawi Smile Food (family)","fr":"Machawi Smile Food (familiale)","ar":"مشاوي سمايل فود (للعائلة)"}'::jsonb, '[]'::jsonb, '[5000]'::jsonb, true, true),
  ('da1ba6c0-4278-4a3c-859b-71da7eea7dda', '4c0e83d7-e450-49a1-849e-b490755f9af8', '2a8214f2-4012-4c4a-8733-7c986ba7380a', 0, '{"en":"Macaronie Thon Rouge","fr":"Macaronie Thon Rouge","ar":"Macaronie Thon Rouge"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('86c276a5-0ded-4940-8c36-34808cb2d5c3', '4c0e83d7-e450-49a1-849e-b490755f9af8', '2a8214f2-4012-4c4a-8733-7c986ba7380a', 1, '{"en":"Farfalle Poulet","fr":"Farfalle Poulet","ar":"Farfalle Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('18ef4755-0b0e-4849-832d-004de2f88d39', '4c0e83d7-e450-49a1-849e-b490755f9af8', '2a8214f2-4012-4c4a-8733-7c986ba7380a', 2, '{"en":"Tagliatelles au Poulet","fr":"Tagliatelles au Poulet","ar":"Tagliatelles au Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('1f198963-4933-4903-8146-392aaec40fd4', '066cca27-9a47-45f0-83c4-cded95a2b90f', '65af7ec1-5089-4e71-8500-33128c8375c3', 0, '{"en":"Gratin Poulet","fr":"Gratin Poulet","ar":"Gratin Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('680a6f58-6053-4cbe-8c4a-26c11a1c5240', '066cca27-9a47-45f0-83c4-cded95a2b90f', '65af7ec1-5089-4e71-8500-33128c8375c3', 1, '{"en":"Gratin Viande Hachée","fr":"Gratin Viande Hachée","ar":"Gratin Viande Hachée"}'::jsonb, '[]'::jsonb, '[650]'::jsonb, true, true),
  ('3ec2a876-1f23-49d9-8693-b8c6e8891c61', '066cca27-9a47-45f0-83c4-cded95a2b90f', '65af7ec1-5089-4e71-8500-33128c8375c3', 2, '{"en":"Gratin Mixte","fr":"Gratin Mixte","ar":"Gratin Mixte"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('a8c22540-eba2-4e42-8e11-691ef7d2e1ab', '066cca27-9a47-45f0-83c4-cded95a2b90f', '65af7ec1-5089-4e71-8500-33128c8375c3', 3, '{"en":"Gratin Crevettes","fr":"Gratin Crevettes","ar":"Gratin Crevettes"}'::jsonb, '[]'::jsonb, '[1000]'::jsonb, true, true),
  ('d053cda8-1ae0-4036-8c05-fb857e5573e2', '701ee45d-70d1-4379-805e-b2f1f3723e3a', 'c0caa0e7-33a1-4107-8eae-300f099d3686', 0, '{"en":"Crème Légumes","fr":"Crème Légumes","ar":"Crème Légumes"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('bb1f3122-117b-4d7c-8b74-aabb4c5eb52a', '701ee45d-70d1-4379-805e-b2f1f3723e3a', 'c0caa0e7-33a1-4107-8eae-300f099d3686', 1, '{"en":"Soupe de Poulet au Fromage","fr":"Soupe de Poulet au Fromage","ar":"Soupe de Poulet au Fromage"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('a9c60381-674e-4217-82a9-f89b9eb1ce39', '701ee45d-70d1-4379-805e-b2f1f3723e3a', 'c0caa0e7-33a1-4107-8eae-300f099d3686', 2, '{"en":"Soupe de Poisson","fr":"Soupe de Poisson","ar":"Soupe de Poisson"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('9aa48a1f-c15c-4ff6-8bf2-2f4861a93239', '701ee45d-70d1-4379-805e-b2f1f3723e3a', '3bdef47c-9aa8-4ce7-8296-da0f6be76393', 0, '{"en":"Chicken + Cheese","fr":"Poulet + Fromage","ar":"دجاج + جبن"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('340bb64a-5a95-4b7b-82b0-54e43e7bc1be', '701ee45d-70d1-4379-805e-b2f1f3723e3a', '3bdef47c-9aa8-4ce7-8296-da0f6be76393', 1, '{"en":"Minced Meat + Cheese","fr":"Viande Hachée + Fromage","ar":"لحم مفروم + جبن"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('158d0b92-701d-4277-8d45-1f095599c68a', '701ee45d-70d1-4379-805e-b2f1f3723e3a', '3bdef47c-9aa8-4ce7-8296-da0f6be76393', 2, '{"en":"Shrimp","fr":"Crevettes","ar":"جمبري"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('b41431d7-8dfa-42a8-888a-ccfe297ac4cf', '2a6d7ace-673d-461d-8533-4838e90a637a', 'eb5b51b3-aa2e-44ec-8c0f-05a9624c1747', 0, '{"en":"Salade de Riz","fr":"Salade de Riz","ar":"Salade de Riz"}'::jsonb, '["rice","corn","tuna","egg","tmt","peas","mayo"]'::jsonb, '[350]'::jsonb, true, true),
  ('da1e09f5-b968-44a1-849a-052370ee8acf', '2a6d7ace-673d-461d-8533-4838e90a637a', 'eb5b51b3-aa2e-44ec-8c0f-05a9624c1747', 1, '{"en":"Salade Variée","fr":"Salade Variée","ar":"Salade Variée"}'::jsonb, '["fus","cher","tuna","gher","bol","egg","corn","ch"]'::jsonb, '[450]'::jsonb, true, true),
  ('f822dac8-df47-4a4c-88b3-98712cef1116', '2a6d7ace-673d-461d-8533-4838e90a637a', 'eb5b51b3-aa2e-44ec-8c0f-05a9624c1747', 2, '{"en":"Salade César","fr":"Salade César","ar":"Salade César"}'::jsonb, '["rom","chk","bread","ch","cher","mayo"]'::jsonb, '[600]'::jsonb, true, true),
  ('2ccdfc4c-2e15-4275-89b7-70a5ba20659d', '6dc914ed-6246-4c21-8a38-964d42c436e2', 'f482e993-4e90-4df6-8953-891c06202566', 0, '{"en":"Cheese Cake","fr":"Cheese Cake","ar":"Cheese Cake"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('af00e669-0ccc-4a94-826b-27f9d3f4f0a2', '6dc914ed-6246-4c21-8a38-964d42c436e2', 'f482e993-4e90-4df6-8953-891c06202566', 1, '{"en":"Crème Brûlée","fr":"Crème Brûlée","ar":"Crème Brûlée"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('194c7ba7-2265-4d67-8d6a-8ccdf017a69c', '6dc914ed-6246-4c21-8a38-964d42c436e2', 'f482e993-4e90-4df6-8953-891c06202566', 2, '{"en":"Tiramisu","fr":"Tiramisu","ar":"Tiramisu"}'::jsonb, '[]'::jsonb, '[200]'::jsonb, true, true),
  ('2dcfa99e-920d-4213-87dd-904fb0293bd9', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 0, '{"en":"Simple","fr":"Simple","ar":"Simple"}'::jsonb, '[]'::jsonb, '[250,300]'::jsonb, true, true),
  ('07406d76-924a-42ee-8b15-bfb277b77ad9', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 1, '{"en":"Banane","fr":"Banane","ar":"Banane"}'::jsonb, '[]'::jsonb, '[350,450]'::jsonb, true, true),
  ('ddd0dd8b-38c5-48a7-8e3f-05fc399f7c2c', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 2, '{"en":"Ananas","fr":"Ananas","ar":"Ananas"}'::jsonb, '[]'::jsonb, '[350,450]'::jsonb, true, true),
  ('4be2216e-17d0-4e77-8f70-c3b71942424c', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 3, '{"en":"Fraise","fr":"Fraise","ar":"Fraise"}'::jsonb, '[]'::jsonb, '[400,450]'::jsonb, true, true),
  ('a07aa5ec-4dc3-4ba2-801f-f7de51f35cb9', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 4, '{"en":"Noisette","fr":"Noisette","ar":"Noisette"}'::jsonb, '[]'::jsonb, '[450,500]'::jsonb, true, true),
  ('781256ef-1cd6-401a-83a8-0f4e531fd7e9', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 5, '{"en":"2 Fruits","fr":"2 Fruits","ar":"2 Fruits"}'::jsonb, '[]'::jsonb, '[400,500]'::jsonb, true, true),
  ('fd0cb200-1632-4cb3-821e-3e742184733c', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 6, '{"en":"3 Fruits","fr":"3 Fruits","ar":"3 Fruits"}'::jsonb, '[]'::jsonb, '[450,550]'::jsonb, true, true),
  ('ef38c4f7-42b8-45fe-897a-abe586af5346', '6dc914ed-6246-4c21-8a38-964d42c436e2', '9448413d-91bd-4ece-8250-54bc6d4564a1', 7, '{"en":"Spécial","fr":"Spécial","ar":"Spécial"}'::jsonb, '[]'::jsonb, '[550,650]'::jsonb, true, true),
  ('c0704973-3c69-4fa4-8fbb-01e8f07ed713', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 0, '{"en":"Jus Fraise","fr":"Jus Fraise","ar":"Jus Fraise"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('d3be88bb-c0dd-402e-8916-b3acc42e4e77', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 1, '{"en":"Jus Banane","fr":"Jus Banane","ar":"Jus Banane"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('7ca1ea6f-9626-408b-8f89-1aed1ff98e88', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 2, '{"en":"Jus Orange","fr":"Jus Orange","ar":"Jus Orange"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('40baf98c-8743-47a1-8a6f-b86e07b997e9', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 3, '{"en":"Jus Citron","fr":"Jus Citron","ar":"Jus Citron"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('e3a86c75-3c67-4690-843a-4207e6f99a9e', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 4, '{"en":"Jus Mojito","fr":"Jus Mojito","ar":"Jus Mojito"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('1585bad6-f86e-469d-89a4-d233f1a04690', '1d30b5c1-9efb-40b0-82da-9de9378bf2e4', 'e4764395-1519-457e-8213-50bc17f3a7d5', 5, '{"en":"Jus Cocktail","fr":"Jus Cocktail","ar":"Jus Cocktail"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('3f5262b8-d3f2-4657-866e-5b60ec067430', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 0, '{"en":"Boisson Gazeuse","fr":"Boisson Gazeuse","ar":"Boisson Gazeuse"}'::jsonb, '["1 L"]'::jsonb, '[150]'::jsonb, true, true),
  ('3b66b1f0-5abf-4f1b-84e1-e87e6c65c190', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 1, '{"en":"Jus","fr":"Jus","ar":"Jus"}'::jsonb, '["1 L"]'::jsonb, '[150]'::jsonb, true, true),
  ('a5c5fe91-d7d9-4820-8995-c36574556856', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 2, '{"en":"Canette Coca","fr":"Canette Coca","ar":"Canette Coca"}'::jsonb, '["25 cl"]'::jsonb, '[100]'::jsonb, true, true),
  ('052125e8-2c0c-441e-8c64-6b54c5a394eb', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 3, '{"en":"Boisson Coca","fr":"Boisson Coca","ar":"Boisson Coca"}'::jsonb, '["50 cl"]'::jsonb, '[90]'::jsonb, true, true),
  ('79c256f1-bbcd-4e8e-80b5-2082d69b6afc', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 4, '{"en":"Boisson Coca","fr":"Boisson Coca","ar":"Boisson Coca"}'::jsonb, '["33 cl"]'::jsonb, '[70]'::jsonb, true, true),
  ('afdde187-c2d5-4956-8a42-bea720485c40', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 5, '{"en":"Boisson Gazeuse","fr":"Boisson Gazeuse","ar":"Boisson Gazeuse"}'::jsonb, '["33 cl"]'::jsonb, '[60]'::jsonb, true, true),
  ('eb4f1766-ceee-496b-82d3-3ce79c7d120d', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 6, '{"en":"Jus","fr":"Jus","ar":"Jus"}'::jsonb, '["33 cl"]'::jsonb, '[70]'::jsonb, true, true),
  ('d7a6e5a7-a8fa-4134-8b8a-326d9029346d', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 7, '{"en":"Eau Minérale","fr":"Eau Minérale","ar":"Eau Minérale"}'::jsonb, '["1.5 L"]'::jsonb, '[50]'::jsonb, true, true),
  ('c9b1e2cb-c45a-4158-845b-64308f7acf15', '2c762602-9639-4c81-8e97-ee788d037a52', 'f0339321-3952-4cb9-8c0c-9f3b9e5e2f2e', 8, '{"en":"Eau Minérale","fr":"Eau Minérale","ar":"Eau Minérale"}'::jsonb, '["0.5 L"]'::jsonb, '[30]'::jsonb, true, true)
on conflict (id) do nothing;

insert into public.supplements (id, category_id, "position", name, prices, is_available) values
  ('bb2584a0-c990-4f97-8f61-e22b76de47d5', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[200]'::jsonb, true),
  ('50262310-11c4-49fa-8427-8c383783a750', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', 1, '{"en":"White sauce","fr":"Sauce blanche","ar":"صلصة بيضاء"}'::jsonb, '[100]'::jsonb, true),
  ('45186e12-ef82-4b90-8ad0-5f2066709641', '5dc8d559-28ad-4793-8dcc-5349cc361ed0', 2, '{"en":"Cheeses","fr":"Fromages","ar":"جبن"}'::jsonb, '[200]'::jsonb, true),
  ('9adb303f-bce7-4e26-8ea4-b46948b8f387', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 0, '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, '[200]'::jsonb, true),
  ('d50b2dda-9067-4222-835b-24d8339e13cf', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[200]'::jsonb, true),
  ('3af6e815-b952-4d97-818d-4b20f7fbef8f', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[100]'::jsonb, true),
  ('29439ed2-4c73-4af2-8404-80fe50c0d6fa', 'b6a2ad3c-5fa9-4fc5-806c-59d45958fb72', 3, '{"en":"Egg","fr":"Œuf","ar":"بيضة"}'::jsonb, '[50]'::jsonb, true),
  ('a985555e-e8b3-4fc8-847b-0eab72140d8a', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[200]'::jsonb, true),
  ('a30478c0-9c6a-4145-8eb8-0b33d0339662', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[150]'::jsonb, true),
  ('9f42f46b-4475-4daf-8988-11cf054785a8', '684e78d7-592d-4ad4-8c21-acdf217e9ae2', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[100]'::jsonb, true),
  ('1ddce8b4-20ba-4926-8d58-dc41454dc69c', '947a8782-830b-4dff-811e-f288a24f5985', 0, '{"en":"Gratinée","fr":"Gratinée","ar":"تغطية بالجبن المذوّب"}'::jsonb, '[100,150,200]'::jsonb, true),
  ('04ad04d7-5539-4b0b-8b40-dbd31168282f', '947a8782-830b-4dff-811e-f288a24f5985', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[100,150,200]'::jsonb, true),
  ('bb0d2630-2499-4aec-8004-e42fa4deb6b3', '947a8782-830b-4dff-811e-f288a24f5985', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[50]'::jsonb, true),
  ('9627818a-e49d-4e8f-86f6-be9dbd61d3a9', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[150]'::jsonb, true),
  ('fad0103a-0737-4cae-89f5-ccc76ada9581', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[150]'::jsonb, true),
  ('916d2b8b-86e4-46e6-8ca3-51012cd5047b', 'f47c65b5-e6f9-4cd5-86fe-1045719aebdd', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[50]'::jsonb, true),
  ('53b6a484-92cc-428b-8213-3e8bf3abf844', '4c0e83d7-e450-49a1-849e-b490755f9af8', 0, '{"en":"Red cheese","fr":"Fromage rouge","ar":"جبن أحمر"}'::jsonb, '[200]'::jsonb, true),
  ('9acd1472-b762-4cd8-87d2-f7a3cf71440c', '4c0e83d7-e450-49a1-849e-b490755f9af8', 1, '{"en":"Gruyère cheese","fr":"Gruyère","ar":"جبن غرويير"}'::jsonb, '[200]'::jsonb, true),
  ('fcfd237c-3a3a-40e8-825b-128bb714c951', '4c0e83d7-e450-49a1-849e-b490755f9af8', 2, '{"en":"Camembert cheese","fr":"Camembert","ar":"جبن كامومبير"}'::jsonb, '[150]'::jsonb, true),
  ('cbee04ca-7df8-465e-8092-d6dfd2822201', '066cca27-9a47-45f0-83c4-cded95a2b90f', 0, '{"en":"Salad","fr":"Salade","ar":"سلطة"}'::jsonb, '[100]'::jsonb, true),
  ('fc7406e8-8b11-4240-8e89-82343d399b56', '066cca27-9a47-45f0-83c4-cded95a2b90f', 1, '{"en":"Fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, '[100]'::jsonb, true),
  ('eabddc9d-0aea-4e87-882a-2d6dcc036e6e', '066cca27-9a47-45f0-83c4-cded95a2b90f', 2, '{"en":"Rice","fr":"Riz","ar":"أرز"}'::jsonb, '[150]'::jsonb, true)
on conflict (id) do nothing;

insert into public.delivery_zones (id, "position", name, fee, is_active) values
  ('jijel', 0, '{"en":"Jijel (town)","fr":"Jijel (ville)","ar":"جيجل (المدينة)"}'::jsonb, 300, true),
  ('mez', 1, '{"en":"Mezghitane / Haraten","fr":"Mezghitane / Haraten","ar":"مزغيطان / حراتن"}'::jsonb, 450, true),
  ('far', 2, '{"en":"El Aouana / Taher / Kaous","fr":"El Aouana / Taher / Kaous","ar":"العوانة / الطاهير / قاوس"}'::jsonb, 600, true)
on conflict (id) do nothing;

insert into public.restaurant_settings (id, shop, whatsapp, currency, ordering_enabled) values
  (1, '{"lat":36.8063112,"lng":5.7488661,"url":"https://maps.app.goo.gl/yCwh8jLaycnybaS99","addr":{"en":"","fr":"","ar":""}}'::jsonb, '213781673388', 'DA', true)
on conflict (id) do nothing;

notify pgrst, 'reload schema';
commit;

-- =====================================================================
-- New-order feed for the admin Android app (same as supabase/order-push.sql)
-- =====================================================================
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

-- =====================================================================
-- ORDER SAFETY UPGRADE (same as supabase/order-safety.sql)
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

-- >>> CUSTOMER MESSAGES (synced from supabase/customer-messages.sql)
-- =====================================================================
-- CUSTOMER ANNOUNCEMENTS & AREA MESSAGES (same as supabase/customer-messages.sql)
-- =====================================================================
-- =====================================================================
-- Smile Food - customer announcements & area messages
-- Run this ONCE in Supabase -> SQL Editor. Safe to re-run.
-- =====================================================================
-- What it adds:
--   1. Announcements: a message shared from the dashboard (tab
--      "Announcements") is delivered as a notification to every customer app
--      that has notifications enabled.
--   2. Area messages: a message with a circular area (center lat/lng + area
--      in km2, 1 km2 by default -> radius ~564 m). The customer app checks
--      the phone's location and shows the custom notification when the
--      customer enters the circle.
--   3. Admin RPCs (admin only): admin_messages_list, admin_message_create,
--      admin_message_set_active, admin_message_delete.
--   4. Public read-only feed for the customer APK: customer_messages_feed()
--      returns only active messages (max 50, created in the last 30 days).
--      No customer data (phone, name, location) is ever sent to the server.
--
-- Requires the base schema (public.is_admin()). Safe to run more than once.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Table
-- ---------------------------------------------------------------------
create table if not exists public.customer_messages (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('announcement', 'geo')),
  title text check (title is null or char_length(title) <= 80),
  body text not null check (char_length(btrim(body)) between 1 and 500),
  active boolean not null default true,
  center_lat double precision,
  center_lng double precision,
  area_km2 double precision,
  radius_m double precision,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  constraint customer_messages_shape check (
    (kind = 'announcement'
      and center_lat is null and center_lng is null
      and area_km2 is null and radius_m is null)
    or
    (kind = 'geo'
      and center_lat is not null and center_lng is not null
      and area_km2 is not null and radius_m is not null
      and center_lat between -90 and 90
      and center_lng between -180 and 180
      and area_km2 >= 0.01 and area_km2 <= 100
      and radius_m >= 10 and radius_m <= 6000)
  )
);

create index if not exists customer_messages_active_idx
  on public.customer_messages (active, created_at desc);

-- Locked down: only the SECURITY DEFINER functions below can read/write it.
alter table public.customer_messages enable row level security;
revoke all on table public.customer_messages from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. Customer feed (public read-only)
--    Called by the customer Android app (polling over HTTPS).
--    Returns: { now_ms, messages: [ {id, kind, title, body, center_lat,
--      center_lng, area_km2, radius_m, created_ms}, ... ] }
--    Only active messages created in the last 30 days (newest first, max 50).
-- ---------------------------------------------------------------------
create or replace function public.customer_messages_feed()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'now_ms', (extract(epoch from now()) * 1000)::bigint,
    'messages', coalesce((
      select jsonb_agg(x.j order by x.created_ms desc)
      from (
        select
          jsonb_build_object(
            'id', m.id,
            'kind', m.kind,
            'title', m.title,
            'body', m.body,
            'center_lat', m.center_lat,
            'center_lng', m.center_lng,
            'area_km2', m.area_km2,
            'radius_m', m.radius_m,
            'created_ms', (extract(epoch from m.created_at) * 1000)::bigint
          ) as j,
          (extract(epoch from m.created_at) * 1000)::bigint as created_ms
        from public.customer_messages m
        where m.active
          and m.created_at > now() - interval '30 days'
        order by m.created_at desc
        limit 50
      ) x
    ), '[]'::jsonb)
  );
$$;

-- ---------------------------------------------------------------------
-- 3. Admin RPCs (signed-in admin only)
-- ---------------------------------------------------------------------
create or replace function public.admin_messages_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  select coalesce(jsonb_agg(x.j order by x.created_ms desc), '[]'::jsonb)
    into v
    from (
      select
        jsonb_build_object(
          'id', m.id,
          'kind', m.kind,
          'title', m.title,
          'body', m.body,
          'active', m.active,
          'center_lat', m.center_lat,
          'center_lng', m.center_lng,
          'area_km2', m.area_km2,
          'radius_m', m.radius_m,
          'created_ms', (extract(epoch from m.created_at) * 1000)::bigint,
          'expires_ms', (extract(epoch from (m.created_at + interval '30 days')) * 1000)::bigint
        ) as j,
        (extract(epoch from m.created_at) * 1000)::bigint as created_ms
      from (
        select * from public.customer_messages
        order by created_at desc
        limit 100
      ) m
    ) x;
  return jsonb_build_object(
    'now_ms', (extract(epoch from now()) * 1000)::bigint,
    'messages', v
  );
end;
$$;

create or replace function public.admin_message_create(
  p_kind text,
  p_body text,
  p_title text default null,
  p_lat double precision default null,
  p_lng double precision default null,
  p_area_km2 double precision default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_kind text := lower(btrim(coalesce(p_kind, '')));
  v_body text := btrim(coalesce(p_body, ''));
  v_title text := nullif(btrim(coalesce(p_title, '')), '');
  v_area double precision;
  v_radius double precision;
  v_row public.customer_messages%rowtype;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  if v_kind not in ('announcement', 'geo') then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;
  if char_length(v_body) < 1 or char_length(v_body) > 500 then
    raise exception 'BAD_BODY' using errcode = 'P0001';
  end if;
  if v_title is not null and char_length(v_title) > 80 then
    raise exception 'BAD_TITLE' using errcode = 'P0001';
  end if;

  if v_kind = 'geo' then
    if p_lat is null or p_lng is null
       or p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then
      raise exception 'BAD_LOCATION' using errcode = 'P0001';
    end if;
    v_area := coalesce(p_area_km2, 1);
    if v_area < 0.01 or v_area > 100 then
      raise exception 'BAD_AREA' using errcode = 'P0001';
    end if;
    -- Circle of area A km2: radius = sqrt(A / pi) km -> meters.
    v_radius := round((sqrt(v_area / pi()) * 1000)::numeric, 1)::double precision;
  else
    p_lat := null;
    p_lng := null;
    v_area := null;
    v_radius := null;
  end if;

  insert into public.customer_messages
    (kind, title, body, center_lat, center_lng, area_km2, radius_m)
  values
    (v_kind, v_title, v_body, p_lat, p_lng, v_area, v_radius)
  returning * into v_row;

  return jsonb_build_object(
    'id', v_row.id,
    'kind', v_row.kind,
    'title', v_row.title,
    'body', v_row.body,
    'active', v_row.active,
    'center_lat', v_row.center_lat,
    'center_lng', v_row.center_lng,
    'area_km2', v_row.area_km2,
    'radius_m', v_row.radius_m,
    'created_ms', (extract(epoch from v_row.created_at) * 1000)::bigint,
    'expires_ms', (extract(epoch from (v_row.created_at + interval '30 days')) * 1000)::bigint
  );
end;
$$;

create or replace function public.admin_message_set_active(p_id uuid, p_active boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.customer_messages%rowtype;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  update public.customer_messages m
     set active = coalesce(p_active, false)
   where m.id = p_id
  returning m.* into v_row;
  if not found then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.admin_message_delete(p_id uuid)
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
  delete from public.customer_messages where id = p_id;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Privileges
-- ---------------------------------------------------------------------
revoke all on function public.customer_messages_feed() from public, anon, authenticated;
revoke all on function public.admin_messages_list() from public, anon, authenticated;
revoke all on function public.admin_message_create(text, text, text, double precision, double precision, double precision) from public, anon, authenticated;
revoke all on function public.admin_message_set_active(uuid, boolean) from public, anon, authenticated;
revoke all on function public.admin_message_delete(uuid) from public, anon, authenticated;

grant execute on function public.customer_messages_feed() to anon, authenticated;
grant execute on function public.admin_messages_list() to authenticated;
grant execute on function public.admin_message_create(text, text, text, double precision, double precision, double precision) to authenticated;
grant execute on function public.admin_message_set_active(uuid, boolean) to authenticated;
grant execute on function public.admin_message_delete(uuid) to authenticated;

notify pgrst, 'reload schema';

-- <<< CUSTOMER MESSAGES
