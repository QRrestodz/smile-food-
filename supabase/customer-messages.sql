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
