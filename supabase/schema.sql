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
-- delete_orders: admin-only history cleanup (same as supabase/order-delete.sql)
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

-- New-order push notifications for the Android admin app: also run supabase/order-push.sql.
