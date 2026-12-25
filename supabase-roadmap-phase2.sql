-- ============================================================================
-- Afrahna (أفراحنا) Phase 2 backend — orders before WhatsApp, admin roles,
-- custom-domain registry, audit. 2026-12-25.
--
-- Project: sftpjwvxuoptxffsnaez (shared with Hamzat Wasl `link_*` tables,
-- hence the `afrahna_` prefix on every object here — full product separation).
-- Owner bootstrap gate: tarekhafiz25@gmail.com (same email gate as
-- supabase-admin-auth.sql). The owner is also seeded into afrahna_admins.
--
-- Idempotent: safe to re-run. Creates no secrets; the anon key stays public
-- and is limited by RLS + RPC-only access below. service_role is never used
-- by the browser.
--
-- Security model
--   anon          : NO direct table access. Only 4 security-definer RPCs:
--                   submit order, read own status (code + one-time token),
--                   mark WhatsApp opened, submit payment reference.
--   authenticated : access only if afrahna_is_admin() (owner email OR an
--                   active row in afrahna_admins). Orders are read-only
--                   directly; every mutation goes through an admin RPC so
--                   status transitions, events and audit cannot be bypassed.
--   owner         : only role that can manage afrahna_admins.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
-- Helpers: identity / roles
-- ---------------------------------------------------------------------------

create or replace function public.afrahna_actor_email()
returns text
language sql stable
as $$
  select lower(coalesce(auth.jwt() ->> 'email', ''))
$$;

create or replace function public.afrahna_role_rank(p_role text)
returns int
language sql immutable
as $$
  select case p_role when 'owner' then 3 when 'admin' then 2
                     when 'viewer' then 1 else 0 end
$$;

-- Tables first (functions below reference afrahna_admins at call time).
create table if not exists public.afrahna_admins (
  email       text primary key
              check (email = lower(email) and email like '%_@_%._%'),
  role        text not null default 'viewer'
              check (role in ('owner', 'admin', 'viewer')),
  display_name text,
  is_active   boolean not null default true,
  created_by  text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
comment on table public.afrahna_admins is
  'Afrahna back-office roles. Owner email gate also works without a row (bootstrap / lockout recovery).';

insert into public.afrahna_admins (email, role, display_name, created_by)
values ('tarekhafiz25@gmail.com', 'owner', 'Owner', 'phase2-seed')
on conflict (email) do update set role = 'owner', is_active = true;

create or replace function public.afrahna_current_role()
returns text
language sql stable security definer
set search_path = public
as $$
  select case
    when public.afrahna_actor_email() = 'tarekhafiz25@gmail.com' then 'owner'
    else (select a.role from public.afrahna_admins a
          where a.email = public.afrahna_actor_email() and a.is_active)
  end
$$;

create or replace function public.afrahna_is_admin(p_min_role text default 'viewer')
returns boolean
language sql stable security definer
set search_path = public
as $$
  select public.afrahna_role_rank(public.afrahna_current_role())
       >= public.afrahna_role_rank(p_min_role)
       and public.afrahna_current_role() is not null
$$;

-- ---------------------------------------------------------------------------
-- Price book (server-side expectation; mismatch is flagged, never blocks —
-- owner-activated discounts are legitimate, admin verifies before delivery)
-- ---------------------------------------------------------------------------

create table if not exists public.afrahna_price_book (
  code       text primary key,
  label_ar   text not null,
  price_egp  int  not null check (price_egp >= 0),
  kind       text not null check (kind in ('base', 'addon', 'bundle')),
  is_active  boolean not null default true,
  updated_at timestamptz not null default now()
);
comment on table public.afrahna_price_book is
  'Expected prices for mismatch flagging only. Storefront remains the display source until Phase 3 reads prices from here.';

insert into public.afrahna_price_book (code, label_ar, price_egp, kind) values
  ('base_wedding', 'دعوة زفاف',        299, 'base'),
  ('base_other',   'دعوة مناسبة أخرى', 149, 'base'),
  ('vip',          'باقة VIP',           99, 'addon'),
  ('guest_album',  'ألبوم صور الضيوف',   99, 'addon'),
  ('story_video',  'فيديو القصة',        99, 'addon'),
  ('bundle_all',   'الباقة الكاملة',    498, 'bundle')
on conflict (code) do nothing;  -- never overwrite an owner-edited price on re-run

-- ---------------------------------------------------------------------------
-- Orders
-- ---------------------------------------------------------------------------

create table if not exists public.afrahna_orders (
  id                uuid primary key default gen_random_uuid(),
  order_code        text not null unique,            -- AFR-YYYYMMDD-XXXXXX, shown to customer
  client_request_id uuid unique,                     -- idempotency key from the browser
  access_token_hash text not null,                   -- sha256 hex of one-time customer token
  status            text not null default 'new' check (status in (
                      'new', 'awaiting_payment', 'payment_submitted',
                      'payment_verified', 'payment_rejected', 'in_production',
                      'delivered', 'completed', 'cancelled')),
  payment_status    text not null default 'unpaid' check (payment_status in (
                      'unpaid', 'submitted', 'verified', 'rejected', 'refunded')),
  occasion          text not null check (occasion in (
                      'wedding', 'engagement', 'birthday', 'graduation',
                      'ijazah', 'sebo3', 'other')),
  customer_name     text not null check (char_length(customer_name) between 2 and 120),
  customer_phone    text not null check (customer_phone ~ '^01[0125][0-9]{8}$'),
  customer_email    text check (customer_email is null or customer_email like '%_@_%._%'),
  -- Full invitation form snapshot exactly as submitted (names, date, venue,
  -- hosts, congratulation routing, ...). Schema evolves in the storefront;
  -- the columns above are the ones the back office filters on.
  payload           jsonb not null default '{}'::jsonb,
  addons            jsonb not null default '[]'::jsonb,  -- [{code,label,price}]
  quoted_total_egp  int not null check (quoted_total_egp >= 0),
  expected_total_egp int,
  price_mismatch    boolean not null default false,
  discount_code     text,
  payment_method    text check (payment_method is null or payment_method in
                      ('vodafone_cash', 'instapay', 'other')),
  payment_ref       text,                            -- sender number / txn ref, customer-supplied
  payment_submitted_at timestamptz,
  payment_verified_by  text,
  payment_verified_at  timestamptz,
  whatsapp_opened_at   timestamptz,                  -- saved-but-never-sent detection
  invitation_slug   text,                            -- filled when delivered
  invitation_url    text,
  assigned_to       text,                            -- admin email
  admin_note        text,
  last_contacted_at timestamptz,                     -- incomplete-order follow-up
  contact_count     int not null default 0,
  followup_due_at   timestamptz,
  source            text not null default 'storefront',
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
comment on table public.afrahna_orders is
  'One row per storefront order, saved BEFORE the customer is sent to WhatsApp. Anon has no direct access; see RPCs.';

create index if not exists afrahna_orders_status_created_idx
  on public.afrahna_orders (status, created_at desc);
create index if not exists afrahna_orders_phone_idx
  on public.afrahna_orders (customer_phone, created_at desc);
create index if not exists afrahna_orders_followup_idx
  on public.afrahna_orders (followup_due_at)
  where status in ('new', 'awaiting_payment', 'payment_submitted');

-- Append-only timeline shown in admin (and the source for "what happened").
create table if not exists public.afrahna_order_events (
  id         bigint generated always as identity primary key,
  order_id   uuid not null references public.afrahna_orders(id) on delete cascade,
  event_type text not null check (event_type in (
               'created', 'whatsapp_opened', 'status_changed',
               'payment_submitted', 'payment_verified', 'payment_rejected',
               'contacted', 'note', 'assigned', 'delivered', 'cancelled')),
  actor      text not null,        -- 'customer', admin email, or 'system'
  detail     jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists afrahna_order_events_order_idx
  on public.afrahna_order_events (order_id, created_at);

-- ---------------------------------------------------------------------------
-- Custom domains registry (platform domain + optional per-client domains).
-- This table only records intent/state; DNS + TLS happen at the host
-- (GitHub Pages / Cloudflare Pages) — see docs-roadmap.md.
-- ---------------------------------------------------------------------------

create table if not exists public.afrahna_domains (
  id           uuid primary key default gen_random_uuid(),
  hostname     text not null unique
               check (hostname = lower(hostname)
                      and hostname ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$'),
  kind         text not null default 'client'
               check (kind in ('platform', 'client', 'subdomain')),
  status       text not null default 'pending_dns' check (status in (
                 'pending_dns', 'verifying', 'active', 'failed', 'disabled')),
  ssl_status   text not null default 'pending' check (ssl_status in (
                 'pending', 'provisioning', 'active', 'failed')),
  target_slug  text,               -- invitation slug this hostname serves
  order_id     uuid references public.afrahna_orders(id) on delete set null,
  dns_records  jsonb not null default '[]'::jsonb,  -- [{type,host,value}] to create
  verification_token text,         -- TXT value the owner/client must publish
  verified_at  timestamptz,
  last_checked_at timestamptz,
  notes        text,
  created_by   text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
comment on table public.afrahna_domains is
  'Custom-domain intent/state registry. Serving + TLS are host-side; a row here never makes a domain live by itself.';

-- ---------------------------------------------------------------------------
-- Audit log (who changed what; token hashes redacted by the trigger)
-- ---------------------------------------------------------------------------

create table if not exists public.afrahna_audit_log (
  id         bigint generated always as identity primary key,
  entity     text not null,        -- afrahna_orders / afrahna_admins / afrahna_domains / afrahna_price_book
  entity_id  text not null,
  action     text not null check (action in ('insert', 'update', 'delete')),
  actor      text not null,        -- admin email, 'customer', or 'system'
  old_data   jsonb,
  new_data   jsonb,
  created_at timestamptz not null default now()
);
create index if not exists afrahna_audit_entity_idx
  on public.afrahna_audit_log (entity, entity_id, created_at desc);
create index if not exists afrahna_audit_created_idx
  on public.afrahna_audit_log (created_at desc);

-- ---------------------------------------------------------------------------
-- Triggers: updated_at, order events on status change, audit
-- ---------------------------------------------------------------------------

create or replace function public.afrahna_touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

drop trigger if exists afrahna_orders_touch on public.afrahna_orders;
create trigger afrahna_orders_touch before update on public.afrahna_orders
  for each row execute function public.afrahna_touch_updated_at();
drop trigger if exists afrahna_admins_touch on public.afrahna_admins;
create trigger afrahna_admins_touch before update on public.afrahna_admins
  for each row execute function public.afrahna_touch_updated_at();
drop trigger if exists afrahna_domains_touch on public.afrahna_domains;
create trigger afrahna_domains_touch before update on public.afrahna_domains
  for each row execute function public.afrahna_touch_updated_at();
drop trigger if exists afrahna_price_book_touch on public.afrahna_price_book;
create trigger afrahna_price_book_touch before update on public.afrahna_price_book
  for each row execute function public.afrahna_touch_updated_at();

create or replace function public.afrahna_audit_trigger()
returns trigger
language plpgsql security definer
set search_path = public
as $$
declare
  v_actor text := coalesce(nullif(public.afrahna_actor_email(), ''), 'system');
  v_old jsonb; v_new jsonb; v_id text;
begin
  if tg_op in ('UPDATE', 'DELETE') then
    v_old := to_jsonb(old) - 'access_token_hash' - 'verification_token';
  end if;
  if tg_op in ('INSERT', 'UPDATE') then
    v_new := to_jsonb(new) - 'access_token_hash' - 'verification_token';
  end if;
  v_id := coalesce(v_new ->> 'id', v_old ->> 'id',
                   v_new ->> 'email', v_old ->> 'email',
                   v_new ->> 'code', v_old ->> 'code', '');
  -- Skip pure updated_at touches.
  if tg_op = 'UPDATE'
     and (v_old - 'updated_at') = (v_new - 'updated_at') then
    return new;
  end if;
  insert into public.afrahna_audit_log (entity, entity_id, action, actor, old_data, new_data)
  values (tg_table_name, v_id, lower(tg_op), v_actor, v_old, v_new);
  return coalesce(new, old);
end $$;

drop trigger if exists afrahna_orders_audit on public.afrahna_orders;
create trigger afrahna_orders_audit after insert or update or delete
  on public.afrahna_orders for each row execute function public.afrahna_audit_trigger();
drop trigger if exists afrahna_admins_audit on public.afrahna_admins;
create trigger afrahna_admins_audit after insert or update or delete
  on public.afrahna_admins for each row execute function public.afrahna_audit_trigger();
drop trigger if exists afrahna_domains_audit on public.afrahna_domains;
create trigger afrahna_domains_audit after insert or update or delete
  on public.afrahna_domains for each row execute function public.afrahna_audit_trigger();
drop trigger if exists afrahna_price_book_audit on public.afrahna_price_book;
create trigger afrahna_price_book_audit after insert or update or delete
  on public.afrahna_price_book for each row execute function public.afrahna_audit_trigger();

-- ---------------------------------------------------------------------------
-- Customer RPCs (anon). The order is saved here FIRST; the storefront then
-- opens WhatsApp with the returned order_code in the message, so every
-- WhatsApp conversation maps to a saved row even if the customer never sends.
-- ---------------------------------------------------------------------------

create or replace function public.afrahna_normalize_phone(p_phone text)
returns text language sql immutable as $$
  select case
    when d ~ '^01[0125][0-9]{8}$' then d
    when d ~ '^201[0125][0-9]{8}$' then '0' || substr(d, 3)
    when d ~ '^00201[0125][0-9]{8}$' then '0' || substr(d, 5)
    else null end
  from (select regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g') as d) s
$$;

create or replace function public.afrahna_expected_total(p_occasion text, p_addons jsonb)
returns int
language plpgsql stable security definer
set search_path = public
as $$
declare
  v_codes text[];
  v_total int;
begin
  select coalesce(array_agg(distinct a ->> 'code'), '{}')
    into v_codes
    from jsonb_array_elements(coalesce(p_addons, '[]'::jsonb)) a
   where a ->> 'code' is not null;

  if 'bundle_all' = any (v_codes) then
    -- Bundle replaces base + vip + guest_album + story_video.
    select price_egp into v_total from public.afrahna_price_book
     where code = 'bundle_all' and is_active;
    v_codes := array_remove(array_remove(array_remove(
                 array_remove(v_codes, 'bundle_all'), 'vip'),
                 'guest_album'), 'story_video');
  else
    select price_egp into v_total from public.afrahna_price_book
     where code = case when p_occasion = 'wedding'
                       then 'base_wedding' else 'base_other' end
       and is_active;
  end if;
  if v_total is null then return null; end if;

  select v_total + coalesce(sum(price_egp), 0) into v_total
    from public.afrahna_price_book
   where code = any (v_codes) and kind = 'addon' and is_active;
  return v_total;
end $$;

-- Payload contract (storefront -> here), see docs-roadmap.md:
-- { client_request_id, occasion, customer_name, customer_phone,
--   customer_email?, addons:[{code,label,price}], quoted_total_egp,
--   discount_code?, source?, data:{ ...full invitation form... } }
create or replace function public.afrahna_submit_order(p jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare
  v_phone   text := public.afrahna_normalize_phone(p ->> 'customer_phone');
  v_occasion text := p ->> 'occasion';
  v_name    text := btrim(coalesce(p ->> 'customer_name', ''));
  v_quoted  int  := nullif(p ->> 'quoted_total_egp', '')::int;
  v_req_id  uuid := nullif(p ->> 'client_request_id', '')::uuid;
  v_addons  jsonb := coalesce(p -> 'addons', '[]'::jsonb);
  v_expected int;
  v_token   text;
  v_code    text;
  v_order   public.afrahna_orders;
  v_recent  int;
begin
  if v_phone is null then
    raise exception 'invalid_phone' using errcode = '22023';
  end if;
  if v_occasion not in ('wedding','engagement','birthday','graduation',
                        'ijazah','sebo3','other') then
    raise exception 'invalid_occasion' using errcode = '22023';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = '22023';
  end if;
  if v_quoted is null or v_quoted < 0 or v_quoted > 100000 then
    raise exception 'invalid_total' using errcode = '22023';
  end if;
  if jsonb_typeof(v_addons) <> 'array' or jsonb_array_length(v_addons) > 20
     or pg_column_size(p) > 65536 then
    raise exception 'invalid_payload' using errcode = '22023';
  end if;

  -- Idempotent retry (double tap / flaky network): same request id returns
  -- the original order. Token is NOT re-issued; the browser kept the first.
  if v_req_id is not null then
    select * into v_order from public.afrahna_orders
     where client_request_id = v_req_id;
    if found then
      return jsonb_build_object('order_code', v_order.order_code,
        'status', v_order.status, 'already_exists', true);
    end if;
  end if;

  -- Light abuse brake: max 5 new orders per phone per hour. (Real bot
  -- defence = Turnstile/hCaptcha in front of this RPC; see docs.)
  select count(*) into v_recent from public.afrahna_orders
   where customer_phone = v_phone and created_at > now() - interval '1 hour';
  if v_recent >= 5 then
    raise exception 'rate_limited' using errcode = '54000';
  end if;

  v_expected := public.afrahna_expected_total(v_occasion, v_addons);
  v_token := encode(extensions.gen_random_bytes(24), 'hex');

  loop
    v_code := 'AFR-' || to_char(now() at time zone 'Africa/Cairo', 'YYYYMMDD')
              || '-' || upper(substr(translate(
                   encode(extensions.gen_random_bytes(6), 'base64'),
                   '+/=01OIl', 'ABCDEFGH'), 1, 6));
    begin
      insert into public.afrahna_orders (
        order_code, client_request_id, access_token_hash, occasion,
        customer_name, customer_phone, customer_email, payload, addons,
        quoted_total_egp, expected_total_egp, price_mismatch,
        discount_code, source)
      values (
        v_code, v_req_id,
        encode(extensions.digest(v_token, 'sha256'), 'hex'),
        v_occasion, v_name, v_phone,
        nullif(btrim(coalesce(p ->> 'customer_email', '')), ''),
        coalesce(p -> 'data', '{}'::jsonb), v_addons,
        v_quoted, v_expected,
        v_expected is not null and v_quoted <> v_expected,
        nullif(btrim(coalesce(p ->> 'discount_code', '')), ''),
        coalesce(nullif(p ->> 'source', ''), 'storefront'))
      returning * into v_order;
      exit;
    exception when unique_violation then
      -- order_code collision: retry with a fresh code. client_request_id
      -- collision was handled above; if it races here, surface as exists.
      if v_req_id is not null and exists (
           select 1 from public.afrahna_orders
            where client_request_id = v_req_id) then
        select * into v_order from public.afrahna_orders
         where client_request_id = v_req_id;
        return jsonb_build_object('order_code', v_order.order_code,
          'status', v_order.status, 'already_exists', true);
      end if;
    end;
  end loop;

  insert into public.afrahna_order_events (order_id, event_type, actor, detail)
  values (v_order.id, 'created', 'customer',
          jsonb_build_object('occasion', v_occasion,
                             'quoted_total_egp', v_quoted,
                             'price_mismatch', v_order.price_mismatch));

  return jsonb_build_object(
    'order_code', v_order.order_code,
    'access_token', v_token,          -- shown once; storefront keeps it locally
    'status', v_order.status,
    'quoted_total_egp', v_quoted,
    'already_exists', false);
end $$;

-- Shared customer-auth check: order_code + token, constant-shape failure.
create or replace function public.afrahna_customer_order(p_code text, p_token text)
returns public.afrahna_orders
language plpgsql stable security definer
set search_path = public, extensions
as $$
declare v_order public.afrahna_orders;
begin
  select * into v_order from public.afrahna_orders
   where order_code = upper(btrim(coalesce(p_code, '')))
     and access_token_hash =
         encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then
    raise exception 'order_not_found' using errcode = 'P0002';
  end if;
  return v_order;
end $$;

create or replace function public.afrahna_order_status(p_code text, p_token text)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions
as $$
declare v_order public.afrahna_orders;
begin
  v_order := public.afrahna_customer_order(p_code, p_token);
  return jsonb_build_object(
    'order_code', v_order.order_code,
    'status', v_order.status,
    'payment_status', v_order.payment_status,
    'occasion', v_order.occasion,
    'quoted_total_egp', v_order.quoted_total_egp,
    'invitation_url', v_order.invitation_url,
    'created_at', v_order.created_at,
    'updated_at', v_order.updated_at);
end $$;

-- Called right before opening wa.me, so "saved but never sent" is visible
-- in the follow-up queue instead of looking like a real conversation.
create or replace function public.afrahna_order_mark_whatsapp(p_code text, p_token text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare v_order public.afrahna_orders;
begin
  v_order := public.afrahna_customer_order(p_code, p_token);
  if v_order.whatsapp_opened_at is null then
    update public.afrahna_orders
       set whatsapp_opened_at = now(),
           status = case when status = 'new' then 'awaiting_payment'
                         else status end
     where id = v_order.id
     returning * into v_order;
    insert into public.afrahna_order_events (order_id, event_type, actor)
    values (v_order.id, 'whatsapp_opened', 'customer');
  end if;
  return jsonb_build_object('order_code', v_order.order_code,
                            'status', v_order.status);
end $$;

-- Customer reports "I paid" with method + reference. Verification stays
-- manual (owner checks Vodafone Cash / InstaPay), exactly as today.
create or replace function public.afrahna_order_submit_payment(
  p_code text, p_token text, p_method text, p_ref text)
returns jsonb
language plpgsql security definer
set search_path = public, extensions
as $$
declare v_order public.afrahna_orders;
begin
  if p_method not in ('vodafone_cash', 'instapay', 'other')
     or char_length(btrim(coalesce(p_ref, ''))) not between 3 and 120 then
    raise exception 'invalid_payment' using errcode = '22023';
  end if;
  v_order := public.afrahna_customer_order(p_code, p_token);
  if v_order.status not in ('new', 'awaiting_payment',
                            'payment_submitted', 'payment_rejected') then
    raise exception 'payment_not_accepted_for_status:%', v_order.status
      using errcode = '55000';
  end if;
  update public.afrahna_orders
     set status = 'payment_submitted', payment_status = 'submitted',
         payment_method = p_method, payment_ref = btrim(p_ref),
         payment_submitted_at = now(),
         payment_verified_by = null, payment_verified_at = null
   where id = v_order.id
   returning * into v_order;
  insert into public.afrahna_order_events (order_id, event_type, actor, detail)
  values (v_order.id, 'payment_submitted', 'customer',
          jsonb_build_object('method', p_method));
  return jsonb_build_object('order_code', v_order.order_code,
                            'status', v_order.status);
end $$;

-- ---------------------------------------------------------------------------
-- Admin RPCs (authenticated + role check inside every function; RLS alone
-- is never the only gate for mutations)
-- ---------------------------------------------------------------------------

create or replace function public.afrahna_require_admin(p_min_role text default 'admin')
returns text
language plpgsql stable security definer
set search_path = public
as $$
begin
  if not public.afrahna_is_admin(p_min_role) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return public.afrahna_actor_email();
end $$;

create or replace function public.afrahna_admin_list_orders(
  p_status text default null, p_search text default null,
  p_limit int default 50, p_offset int default 0)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare v_result jsonb;
begin
  perform public.afrahna_require_admin('viewer');
  select coalesce(jsonb_agg(to_jsonb(o) - 'access_token_hash'
                            order by o.created_at desc), '[]'::jsonb)
    into v_result
    from (select * from public.afrahna_orders
           where (p_status is null or status = p_status)
             and (p_search is null or p_search = ''
                  or order_code ilike '%' || p_search || '%'
                  or customer_phone like '%' ||
                     regexp_replace(p_search, '[^0-9]', '', 'g') || '%'
                  or customer_name ilike '%' || p_search || '%')
           order by created_at desc
           limit least(greatest(coalesce(p_limit, 50), 1), 200)
           offset greatest(coalesce(p_offset, 0), 0)) o;
  return v_result;
end $$;

create or replace function public.afrahna_admin_order_detail(p_order_id uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare v_order public.afrahna_orders; v_events jsonb;
begin
  perform public.afrahna_require_admin('viewer');
  select * into v_order from public.afrahna_orders where id = p_order_id;
  if not found then raise exception 'order_not_found' using errcode = 'P0002'; end if;
  select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at), '[]'::jsonb)
    into v_events
    from public.afrahna_order_events e where e.order_id = p_order_id;
  return jsonb_build_object(
    'order', to_jsonb(v_order) - 'access_token_hash',
    'events', v_events);
end $$;

-- Status lifecycle. Payment statuses are normally driven by
-- afrahna_admin_verify_payment / customer payment submission, but an admin
-- may also set them here (e.g. payment confirmed over WhatsApp chat).
create or replace function public.afrahna_admin_set_status(
  p_order_id uuid, p_status text, p_note text default null,
  p_invitation_slug text default null, p_invitation_url text default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  v_actor text := public.afrahna_require_admin('admin');
  v_order public.afrahna_orders;
  v_allowed text[];
begin
  select * into v_order from public.afrahna_orders
   where id = p_order_id for update;
  if not found then raise exception 'order_not_found' using errcode = 'P0002'; end if;

  v_allowed := case v_order.status
    when 'new'               then array['awaiting_payment','payment_submitted','cancelled']
    when 'awaiting_payment'  then array['payment_submitted','cancelled']
    when 'payment_submitted' then array['payment_verified','payment_rejected','cancelled']
    when 'payment_rejected'  then array['payment_submitted','awaiting_payment','cancelled']
    when 'payment_verified'  then array['in_production','cancelled']
    when 'in_production'     then array['delivered','cancelled']
    when 'delivered'         then array['completed','in_production']
    when 'completed'         then array[]::text[]
    when 'cancelled'         then array['new']
  end;
  if not (p_status = any (v_allowed)) then
    raise exception 'invalid_transition:%->%', v_order.status, p_status
      using errcode = '55000';
  end if;

  update public.afrahna_orders set
    status = p_status,
    payment_status = case p_status
      when 'payment_submitted' then 'submitted'
      when 'payment_verified'  then 'verified'
      when 'payment_rejected'  then 'rejected'
      else payment_status end,
    payment_verified_by = case when p_status = 'payment_verified'
                               then v_actor else payment_verified_by end,
    payment_verified_at = case when p_status = 'payment_verified'
                               then now() else payment_verified_at end,
    invitation_slug = coalesce(p_invitation_slug, invitation_slug),
    invitation_url  = coalesce(p_invitation_url, invitation_url),
    admin_note = coalesce(p_note, admin_note)
   where id = p_order_id
   returning * into v_order;

  insert into public.afrahna_order_events (order_id, event_type, actor, detail)
  values (p_order_id,
          case p_status when 'delivered' then 'delivered'
                        when 'cancelled' then 'cancelled'
                        when 'payment_verified' then 'payment_verified'
                        when 'payment_rejected' then 'payment_rejected'
                        else 'status_changed' end,
          v_actor,
          jsonb_build_object('to', p_status, 'note', p_note));
  return jsonb_build_object('order_code', v_order.order_code,
                            'status', v_order.status);
end $$;

create or replace function public.afrahna_admin_verify_payment(
  p_order_id uuid, p_approved boolean, p_note text default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
begin
  return public.afrahna_admin_set_status(
    p_order_id,
    case when p_approved then 'payment_verified' else 'payment_rejected' end,
    p_note);
end $$;

-- Incomplete-order follow-up queue: saved but unpaid / unverified, oldest
-- first, skipping anyone contacted in the last p_cooldown_hours.
create or replace function public.afrahna_admin_followups(
  p_min_age_hours int default 2, p_cooldown_hours int default 24,
  p_limit int default 50)
returns table (
  order_id uuid, order_code text, status text, occasion text,
  customer_name text, customer_phone text, quoted_total_egp int,
  whatsapp_opened boolean, contact_count int,
  last_contacted_at timestamptz, followup_due_at timestamptz,
  created_at timestamptz, age_hours numeric)
language plpgsql stable security definer
set search_path = public
as $$
begin
  perform public.afrahna_require_admin('viewer');
  return query
    select o.id, o.order_code, o.status, o.occasion, o.customer_name,
           o.customer_phone, o.quoted_total_egp,
           o.whatsapp_opened_at is not null, o.contact_count,
           o.last_contacted_at, o.followup_due_at, o.created_at,
           round(extract(epoch from now() - o.created_at) / 3600, 1)
      from public.afrahna_orders o
     where o.status in ('new', 'awaiting_payment', 'payment_submitted')
       and o.created_at < now() - make_interval(hours =>
             greatest(coalesce(p_min_age_hours, 2), 0))
       and (o.last_contacted_at is null
            or o.last_contacted_at < now() - make_interval(hours =>
                 greatest(coalesce(p_cooldown_hours, 24), 0)))
       and (o.followup_due_at is null or o.followup_due_at <= now())
     order by o.created_at asc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

create or replace function public.afrahna_admin_mark_contacted(
  p_order_id uuid, p_note text default null,
  p_followup_due_at timestamptz default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  v_actor text := public.afrahna_require_admin('admin');
  v_order public.afrahna_orders;
begin
  update public.afrahna_orders
     set last_contacted_at = now(), contact_count = contact_count + 1,
         followup_due_at = coalesce(p_followup_due_at, followup_due_at),
         admin_note = coalesce(p_note, admin_note)
   where id = p_order_id
   returning * into v_order;
  if not found then raise exception 'order_not_found' using errcode = 'P0002'; end if;
  insert into public.afrahna_order_events (order_id, event_type, actor, detail)
  values (p_order_id, 'contacted', v_actor,
          jsonb_build_object('note', p_note,
                             'followup_due_at', p_followup_due_at));
  return jsonb_build_object('order_code', v_order.order_code,
                            'contact_count', v_order.contact_count,
                            'last_contacted_at', v_order.last_contacted_at);
end $$;

create or replace function public.afrahna_admin_assign(
  p_order_id uuid, p_assignee_email text, p_note text default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  v_actor text := public.afrahna_require_admin('admin');
  v_order public.afrahna_orders;
begin
  if p_assignee_email is not null and not exists (
       select 1 from public.afrahna_admins
        where email = lower(p_assignee_email) and is_active) then
    raise exception 'assignee_not_admin' using errcode = '22023';
  end if;
  update public.afrahna_orders
     set assigned_to = lower(p_assignee_email),
         admin_note = coalesce(p_note, admin_note)
   where id = p_order_id
   returning * into v_order;
  if not found then raise exception 'order_not_found' using errcode = 'P0002'; end if;
  insert into public.afrahna_order_events (order_id, event_type, actor, detail)
  values (p_order_id, 'assigned', v_actor,
          jsonb_build_object('assigned_to', v_order.assigned_to));
  return jsonb_build_object('order_code', v_order.order_code,
                            'assigned_to', v_order.assigned_to);
end $$;

create or replace function public.afrahna_admin_stats()
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare v_result jsonb;
begin
  perform public.afrahna_require_admin('viewer');
  select jsonb_build_object(
    'by_status', coalesce((select jsonb_object_agg(status, n) from (
        select status, count(*) n from public.afrahna_orders group by status) s),
        '{}'::jsonb),
    'orders_today', (select count(*) from public.afrahna_orders
        where created_at >= date_trunc('day', now() at time zone 'Africa/Cairo')
                            at time zone 'Africa/Cairo'),
    'followups_due', (select count(*) from public.afrahna_admin_followups()),
    'price_mismatches_open', (select count(*) from public.afrahna_orders
        where price_mismatch and status not in ('completed', 'cancelled')),
    'revenue_verified_egp', (select coalesce(sum(quoted_total_egp), 0)
        from public.afrahna_orders where payment_status = 'verified'))
  into v_result;
  return v_result;
end $$;

-- ---------------------------------------------------------------------------
-- Row level security + grants
-- ---------------------------------------------------------------------------

alter table public.afrahna_admins       enable row level security;
alter table public.afrahna_price_book   enable row level security;
alter table public.afrahna_orders       enable row level security;
alter table public.afrahna_order_events enable row level security;
alter table public.afrahna_domains      enable row level security;
alter table public.afrahna_audit_log    enable row level security;

revoke all on public.afrahna_admins, public.afrahna_price_book,
              public.afrahna_orders, public.afrahna_order_events,
              public.afrahna_domains, public.afrahna_audit_log
  from public, anon, authenticated;
revoke all on sequence public.afrahna_order_events_id_seq,
                       public.afrahna_audit_log_id_seq
  from public, anon, authenticated;

-- Admins: any admin can see the roster; only owner manages it.
grant select, insert, update, delete on public.afrahna_admins to authenticated;
drop policy if exists afrahna_admins_select on public.afrahna_admins;
create policy afrahna_admins_select on public.afrahna_admins
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists afrahna_admins_write on public.afrahna_admins;
create policy afrahna_admins_write on public.afrahna_admins
  for all to authenticated
  using (public.afrahna_is_admin('owner'))
  with check (public.afrahna_is_admin('owner'));

-- Price book: admins read; owner/admin edit. (Storefront does not read it yet.)
grant select, insert, update, delete on public.afrahna_price_book to authenticated;
drop policy if exists afrahna_price_book_select on public.afrahna_price_book;
create policy afrahna_price_book_select on public.afrahna_price_book
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists afrahna_price_book_write on public.afrahna_price_book;
create policy afrahna_price_book_write on public.afrahna_price_book
  for all to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));

-- Orders/events/audit: admin read-only directly; mutations via RPCs only.
grant select on public.afrahna_orders, public.afrahna_order_events,
                public.afrahna_audit_log to authenticated;
drop policy if exists afrahna_orders_select on public.afrahna_orders;
create policy afrahna_orders_select on public.afrahna_orders
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists afrahna_order_events_select on public.afrahna_order_events;
create policy afrahna_order_events_select on public.afrahna_order_events
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists afrahna_audit_select on public.afrahna_audit_log;
create policy afrahna_audit_select on public.afrahna_audit_log
  for select to authenticated using (public.afrahna_is_admin('admin'));

-- Domains: admin-managed registry (audit trigger records every change).
grant select, insert, update, delete on public.afrahna_domains to authenticated;
drop policy if exists afrahna_domains_select on public.afrahna_domains;
create policy afrahna_domains_select on public.afrahna_domains
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists afrahna_domains_write on public.afrahna_domains;
create policy afrahna_domains_write on public.afrahna_domains
  for all to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));

-- Function execution: lock everything down, then open exactly the RPCs.
-- (Supabase default privileges grant execute to anon/authenticated on new
-- public functions, so every revoke below names all three roles explicitly.)
revoke execute on function
  public.afrahna_actor_email(), public.afrahna_role_rank(text),
  public.afrahna_current_role(), public.afrahna_is_admin(text),
  public.afrahna_normalize_phone(text),
  public.afrahna_expected_total(text, jsonb),
  public.afrahna_customer_order(text, text),
  public.afrahna_require_admin(text),
  public.afrahna_touch_updated_at(), public.afrahna_audit_trigger()
  from public, anon, authenticated;
grant execute on function
  public.afrahna_is_admin(text), public.afrahna_current_role()
  to authenticated;  -- needed by RLS policies / admin UI role display

revoke execute on function
  public.afrahna_submit_order(jsonb),
  public.afrahna_order_status(text, text),
  public.afrahna_order_mark_whatsapp(text, text),
  public.afrahna_order_submit_payment(text, text, text, text)
  from public, anon, authenticated;
grant execute on function
  public.afrahna_submit_order(jsonb),
  public.afrahna_order_status(text, text),
  public.afrahna_order_mark_whatsapp(text, text),
  public.afrahna_order_submit_payment(text, text, text, text)
  to anon, authenticated;

revoke execute on function
  public.afrahna_admin_list_orders(text, text, int, int),
  public.afrahna_admin_order_detail(uuid),
  public.afrahna_admin_set_status(uuid, text, text, text, text),
  public.afrahna_admin_verify_payment(uuid, boolean, text),
  public.afrahna_admin_followups(int, int, int),
  public.afrahna_admin_mark_contacted(uuid, text, timestamptz),
  public.afrahna_admin_assign(uuid, text, text),
  public.afrahna_admin_stats()
  from public, anon;
grant execute on function
  public.afrahna_admin_list_orders(text, text, int, int),
  public.afrahna_admin_order_detail(uuid),
  public.afrahna_admin_set_status(uuid, text, text, text, text),
  public.afrahna_admin_verify_payment(uuid, boolean, text),
  public.afrahna_admin_followups(int, int, int),
  public.afrahna_admin_mark_contacted(uuid, text, timestamptz),
  public.afrahna_admin_assign(uuid, text, text),
  public.afrahna_admin_stats()
  to authenticated;

commit;
