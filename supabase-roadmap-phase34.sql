-- Afrahna Roadmap Phase 3+4 (2026-12-25) — NEW models only, idempotent.
-- Integration into index/admin/template is intentionally NOT done here.
-- Safety model (same as supabase-rsvp.sql):
--   * RLS enabled on every table; no anon/authenticated table access.
--   * Public access only via SECURITY DEFINER RPCs below, gated by a
--     per-guest / per-event secret whose SHA-256 hash alone is stored.
--   * Owner (authenticated, exact owner email) manages everything else.
--   * NO gateway keys/secrets are stored anywhere in this schema — only
--     boolean "key present" flags. Real keys belong in Edge Function
--     secrets / a vault, never in a table readable via PostgREST.
create extension if not exists pgcrypto;

-- ---------------------------------------------------------------- helpers
create or replace function public.af_is_owner() returns boolean
language sql stable as $$
  select lower(coalesce(auth.jwt() ->> 'email','')) = 'tarekhafiz25@gmail.com'
$$;
revoke all on function public.af_is_owner() from public;

-- ============================================================ 1+2+3+5
-- Per-invitation-version config: door check-in secret, optional noqoot
-- (نقوط) InstaPay link, thank-you card, memories retention fee fields.
create table if not exists public.af_event_access (
  slug text primary key check (slug ~ '^[a-z0-9][a-z0-9-]{1,90}$'),
  door_secret_hash text check (door_secret_hash is null or door_secret_hash ~ '^[0-9a-f]{64}$'),
  checkin_enabled boolean not null default false,
  checkin_opens_at timestamptz,
  checkin_closes_at timestamptz,
  -- noqoot: shown ONLY when enabled; handle/url are the couple's own,
  -- never defaulted to the owner's payment details.
  noqoot_enabled boolean not null default false,
  noqoot_label text check (noqoot_label is null or char_length(noqoot_label) <= 80),
  noqoot_instapay_handle text check (noqoot_instapay_handle is null
    or noqoot_instapay_handle ~ '^[A-Za-z0-9._-]{2,60}@instapay$'),
  noqoot_instapay_url text check (noqoot_instapay_url is null
    or noqoot_instapay_url ~ '^https://ipn\.eg/[A-Za-z0-9/._~%+-]+$'),
  check (not noqoot_enabled or noqoot_instapay_handle is not null or noqoot_instapay_url is not null),
  -- thank-you + memories retention (fee fields only; price set by owner)
  thank_you_enabled boolean not null default false,
  thank_you_message text check (thank_you_message is null or char_length(thank_you_message) <= 1000),
  thank_you_sent_at timestamptz,
  memories_plan text not null default 'free_window'
    check (memories_plan in ('free_window','retention_paid','lifetime')),
  memories_retention_until timestamptz,
  retention_fee_amount numeric(12,3) check (retention_fee_amount is null or retention_fee_amount >= 0),
  retention_fee_currency text not null default 'EGP'
    check (retention_fee_currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  retention_fee_status text not null default 'not_due'
    check (retention_fee_status in ('not_due','due','paid','waived','expired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Named guest link + seats + one-time door check-in.
create table if not exists public.af_guest_invites (
  id uuid primary key default gen_random_uuid(),
  slug text not null references public.af_event_access(slug) on delete cascade,
  guest_name text not null check (char_length(trim(guest_name)) between 2 and 80),
  token_hash text not null check (token_hash ~ '^[0-9a-f]{64}$'),
  seats_allowed int not null default 1 check (seats_allowed between 1 and 20),
  table_no text check (table_no is null or char_length(table_no) <= 20),
  side text check (side is null or side in ('groom','bride','both','host')),
  rsvp_status text not null default 'pending'
    check (rsvp_status in ('pending','attending','declined')),
  companions int not null default 0 check (companions between 0 and 19),
  checked_in_at timestamptz,
  checked_in_by text check (checked_in_by is null or char_length(checked_in_by) <= 60),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (slug, token_hash),
  check (companions < seats_allowed or rsvp_status <> 'attending')
);
create index if not exists af_guest_invites_slug_idx
  on public.af_guest_invites(slug, rsvp_status);

-- Public: resolve a named link. Returns only that guest's own data.
create or replace function public.af_get_guest_invite(p_slug text, p_token text)
returns table(guest_name text, seats_allowed int, table_no text, side text,
              rsvp_status text, companions int, checked_in boolean)
language plpgsql security definer set search_path = public as $$
begin
  if char_length(coalesce(p_token,'')) < 16 then raise exception 'bad_token'; end if;
  return query select g.guest_name, g.seats_allowed, g.table_no, g.side,
      g.rsvp_status, g.companions, g.checked_in_at is not null
    from public.af_guest_invites g
    where g.slug = p_slug
      and g.token_hash = encode(extensions.digest(p_token,'sha256'),'hex')
      and (g.expires_at is null or g.expires_at > now());
  if not found then raise exception 'bad_token'; end if;
end $$;

-- Public: named RSVP, companions capped by seats_allowed - 1.
create or replace function public.af_submit_named_rsvp(
  p_slug text, p_token text, p_attending boolean, p_companions int default 0)
returns table(rsvp_status text, companions int, seats_allowed int)
language plpgsql security definer set search_path = public as $$
declare g public.af_guest_invites;
begin
  if char_length(coalesce(p_token,'')) < 16 then raise exception 'bad_token'; end if;
  select * into g from public.af_guest_invites
    where slug = p_slug
      and token_hash = encode(extensions.digest(p_token,'sha256'),'hex')
      and (expires_at is null or expires_at > now()) for update;
  if not found then raise exception 'bad_token'; end if;
  if p_attending and coalesce(p_companions,0) > g.seats_allowed - 1 then
    raise exception 'seats_exceeded';
  end if;
  update public.af_guest_invites set
      rsvp_status = case when p_attending then 'attending' else 'declined' end,
      companions = case when p_attending then greatest(coalesce(p_companions,0),0) else 0 end,
      updated_at = now()
    where id = g.id
    returning af_guest_invites.rsvp_status, af_guest_invites.companions,
              af_guest_invites.seats_allowed into rsvp_status, companions, seats_allowed;
  return next;
end $$;

-- Door staff: scan guest QR (slug+token) with the event door secret.
-- Atomic once-only: a second scan returns already_checked_in, never re-opens.
create or replace function public.af_door_checkin(
  p_slug text, p_token text, p_door_secret text, p_by text default null)
returns table(result text, guest_name text, seats_allowed int,
              companions int, table_no text, checked_in_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare e public.af_event_access; g public.af_guest_invites;
begin
  select * into e from public.af_event_access where slug = p_slug;
  if not found or not e.checkin_enabled or e.door_secret_hash is null
     or e.door_secret_hash <> encode(extensions.digest(coalesce(p_door_secret,''),'sha256'),'hex')
     or (e.checkin_opens_at is not null and e.checkin_opens_at > now())
     or (e.checkin_closes_at is not null and e.checkin_closes_at <= now()) then
    raise exception 'checkin_closed';
  end if;
  if char_length(coalesce(p_token,'')) < 16 then raise exception 'bad_token'; end if;
  update public.af_guest_invites gi set checked_in_at = now(),
      checked_in_by = left(nullif(trim(coalesce(p_by,'')),''),60), updated_at = now()
    where gi.slug = p_slug
      and gi.token_hash = encode(extensions.digest(p_token,'sha256'),'hex')
      and gi.checked_in_at is null
      and (gi.expires_at is null or gi.expires_at > now())
    returning gi.* into g;
  if found then
    return query select 'checked_in', g.guest_name, g.seats_allowed,
                        g.companions, g.table_no, g.checked_in_at;
    return;
  end if;
  select * into g from public.af_guest_invites
    where slug = p_slug
      and token_hash = encode(extensions.digest(p_token,'sha256'),'hex');
  if not found then raise exception 'bad_token'; end if;
  return query select 'already_checked_in', g.guest_name, g.seats_allowed,
                      g.companions, g.table_no, g.checked_in_at;
end $$;

-- Public: noqoot + thank-you, only what the couple opted to publish.
create or replace function public.af_get_public_event_extras(p_slug text)
returns table(noqoot_enabled boolean, noqoot_label text,
              noqoot_instapay_handle text, noqoot_instapay_url text,
              thank_you_enabled boolean, thank_you_message text)
language sql security definer set search_path = public as $$
  select noqoot_enabled,
         case when noqoot_enabled then noqoot_label end,
         case when noqoot_enabled then noqoot_instapay_handle end,
         case when noqoot_enabled then noqoot_instapay_url end,
         thank_you_enabled,
         case when thank_you_enabled then thank_you_message end
  from public.af_event_access where slug = p_slug
$$;

-- ============================================================ 4
-- Save the Date card data (published flag gates public read).
create table if not exists public.af_save_the_dates (
  slug text primary key check (slug ~ '^[a-z0-9][a-z0-9-]{1,90}$'),
  title text not null check (char_length(trim(title)) between 2 and 120),
  names text check (names is null or char_length(names) <= 160),
  event_date date not null,
  event_time time,
  timezone text not null default 'Africa/Cairo' check (char_length(timezone) <= 60),
  venue text check (venue is null or char_length(venue) <= 200),
  city text check (city is null or char_length(city) <= 80),
  photo_url text check (photo_url is null or photo_url ~ '^https://[^[:space:]]+$'),
  message text check (message is null or char_length(message) <= 1000),
  locale text not null default 'ar-EG' check (locale ~ '^[a-z]{2}-[A-Z]{2}$'),
  invitation_slug text check (invitation_slug is null
    or invitation_slug ~ '^[a-z0-9][a-z0-9-]{1,90}$'),
  published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create or replace function public.af_get_save_the_date(p_slug text)
returns setof public.af_save_the_dates
language sql security definer set search_path = public as $$
  select * from public.af_save_the_dates where slug = p_slug and published
$$;

-- ============================================================ 6
-- Referral: buyer discount and/or cash reward to the referrer.
create table if not exists public.af_referral_codes (
  code text primary key check (code ~ '^[A-Z0-9][A-Z0-9-]{2,31}$'),
  owner_label text not null check (char_length(trim(owner_label)) between 2 and 80),
  discount_percent numeric(5,2) not null default 0 check (discount_percent between 0 and 90),
  discount_amount numeric(12,3) not null default 0 check (discount_amount >= 0),
  cash_reward_amount numeric(12,3) not null default 0 check (cash_reward_amount >= 0),
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  max_uses int check (max_uses is null or max_uses > 0),
  used_count int not null default 0 check (used_count >= 0),
  active boolean not null default true,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  check (discount_percent > 0 or discount_amount > 0 or cash_reward_amount > 0)
);
create table if not exists public.af_referral_redemptions (
  id uuid primary key default gen_random_uuid(),
  code text not null references public.af_referral_codes(code),
  order_ref text not null unique check (char_length(order_ref) between 3 and 80),
  subtotal numeric(12,3) not null check (subtotal >= 0),
  discount_applied numeric(12,3) not null default 0 check (discount_applied >= 0),
  cash_reward_due numeric(12,3) not null default 0 check (cash_reward_due >= 0),
  reward_status text not null default 'pending'
    check (reward_status in ('pending','approved','paid','void')),
  created_at timestamptz not null default now()
);
-- Public validate (no redemption: anon must not burn codes / mint rewards).
create or replace function public.af_validate_referral(
  p_code text, p_subtotal numeric, p_currency text default 'EGP')
returns table(valid boolean, discount numeric, total_after numeric, currency text)
language plpgsql security definer set search_path = public as $$
declare r public.af_referral_codes; d numeric;
begin
  select * into r from public.af_referral_codes where code = upper(trim(coalesce(p_code,'')));
  if not found or not r.active or r.currency <> p_currency
     or (r.expires_at is not null and r.expires_at <= now())
     or (r.max_uses is not null and r.used_count >= r.max_uses)
     or coalesce(p_subtotal,0) <= 0 then
    return query select false, 0::numeric, coalesce(p_subtotal,0), p_currency; return;
  end if;
  d := least(p_subtotal, round(p_subtotal * r.discount_percent / 100, 3) + r.discount_amount);
  return query select true, d, p_subtotal - d, r.currency;
end $$;
-- Owner-only redeem, idempotent per order_ref.
create or replace function public.af_redeem_referral(
  p_code text, p_order_ref text, p_subtotal numeric, p_currency text default 'EGP')
returns table(discount_applied numeric, cash_reward_due numeric, already boolean)
language plpgsql security definer set search_path = public as $$
declare r public.af_referral_codes; v record; ex public.af_referral_redemptions;
begin
  if not public.af_is_owner() then raise exception 'owner_only'; end if;
  select * into ex from public.af_referral_redemptions where order_ref = p_order_ref;
  if found then
    return query select ex.discount_applied, ex.cash_reward_due, true; return;
  end if;
  select * into v from public.af_validate_referral(p_code, p_subtotal, p_currency);
  if not v.valid then raise exception 'bad_referral'; end if;
  select * into r from public.af_referral_codes where code = upper(trim(p_code)) for update;
  insert into public.af_referral_redemptions(code, order_ref, subtotal, discount_applied, cash_reward_due)
    values (r.code, p_order_ref, p_subtotal, v.discount, r.cash_reward_amount);
  update public.af_referral_codes set used_count = used_count + 1 where code = r.code;
  return query select v.discount, r.cash_reward_amount, false;
end $$;

-- ============================================================ 7+8
-- Hall / photographer (etc.) partners + commission ledger. Owner-only.
create table if not exists public.af_partners (
  id uuid primary key default gen_random_uuid(),
  partner_type text not null check (partner_type in ('hall','photographer','planner','other')),
  name text not null check (char_length(trim(name)) between 2 and 120),
  phone text check (phone is null or phone ~ '^\+[1-9][0-9]{7,14}$'),
  city text check (city is null or char_length(city) <= 80),
  commission_percent numeric(5,2) not null default 0 check (commission_percent between 0 and 90),
  commission_fixed numeric(12,3) not null default 0 check (commission_fixed >= 0),
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  payout_method text check (payout_method is null
    or payout_method in ('vodafone_cash','instapay','bank_transfer','cash')),
  payout_label text check (payout_label is null or char_length(payout_label) <= 120),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.af_commission_ledger (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.af_partners(id),
  order_ref text not null check (char_length(order_ref) between 3 and 80),
  base_amount numeric(12,3) not null check (base_amount >= 0),
  commission_amount numeric(12,3) not null check (commission_amount >= 0),
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  status text not null default 'pending'
    check (status in ('pending','approved','paid','void')),
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  unique (partner_id, order_ref)
);
create or replace function public.af_record_commission(
  p_partner uuid, p_order_ref text, p_base numeric)
returns table(commission_amount numeric, already boolean)
language plpgsql security definer set search_path = public as $$
declare p public.af_partners; amt numeric; ex public.af_commission_ledger;
begin
  if not public.af_is_owner() then raise exception 'owner_only'; end if;
  select * into ex from public.af_commission_ledger
    where partner_id = p_partner and order_ref = p_order_ref;
  if found then return query select ex.commission_amount, true; return; end if;
  select * into p from public.af_partners where id = p_partner and active;
  if not found then raise exception 'bad_partner'; end if;
  amt := round(coalesce(p_base,0) * p.commission_percent / 100, 3) + p.commission_fixed;
  insert into public.af_commission_ledger(partner_id, order_ref, base_amount, commission_amount, currency)
    values (p.id, p_order_ref, p_base, amt, p.currency);
  return query select amt, false;
end $$;

-- Resellers / wholesale. Owner-only; prices unset until owner decides.
create table if not exists public.af_resellers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 2 and 120),
  phone text check (phone is null or phone ~ '^\+[1-9][0-9]{7,14}$'),
  wholesale_percent numeric(5,2) not null default 0 check (wholesale_percent between 0 and 90),
  wholesale_prices jsonb not null default '{}'::jsonb,  -- {"wedding":null,...} owner-set
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  credit_limit numeric(12,3) not null default 0 check (credit_limit >= 0),
  balance_due numeric(12,3) not null default 0 check (balance_due >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.af_reseller_orders (
  id uuid primary key default gen_random_uuid(),
  reseller_id uuid not null references public.af_resellers(id),
  order_ref text not null unique check (char_length(order_ref) between 3 and 80),
  occasion text not null check (char_length(occasion) <= 40),
  retail_amount numeric(12,3) not null check (retail_amount >= 0),
  wholesale_amount numeric(12,3) not null check (wholesale_amount >= 0),
  status text not null default 'pending'
    check (status in ('pending','confirmed','delivered','paid','cancelled')),
  created_at timestamptz not null default now()
);

-- ============================================================ 9+10
-- Occasion catalog incl. NEW shop opening / iftar / conference.
-- New occasions seeded inactive with NULL price: template + price are
-- owner decisions, not invented here. Existing prices mirror live site.
create table if not exists public.af_occasion_catalog (
  occasion text primary key check (occasion ~ '^[a-z][a-z0-9_]{1,39}$'),
  label_ar text not null,
  couple boolean not null default false,
  price_egp numeric(12,3) check (price_egp is null or price_egp >= 0),
  fields jsonb not null default '[]'::jsonb,
  active boolean not null default false,
  sort int not null default 100
);
insert into public.af_occasion_catalog(occasion,label_ar,couple,price_egp,fields,active,sort) values
 ('wedding','زفاف',true,299,'["groom","bride","date","venue"]',true,10),
 ('engagement','خطوبة / كتب كتاب',true,149,'["groom","bride","date","venue"]',true,20),
 ('graduation','تخرج',false,149,'["name","degree","date","venue"]',true,30),
 ('ijazah','إجازة قرآن',false,149,'["name","sheikh","date","venue"]',true,40),
 ('sebo3','سبوع',false,149,'["baby","parents","date","venue"]',true,50),
 ('birthday','عيد ميلاد',false,149,'["name","age","date","venue"]',true,60),
 ('shop_opening','افتتاح محل',false,null,'["shop_name","owner","date","address","map_url","offer"]',false,70),
 ('iftar','إفطار رمضاني',false,null,'["host","date","venue","guests_note"]',false,80),
 ('conference','مؤتمر / فعالية',false,null,'["title","organizer","date","venue","agenda","speakers"]',false,90)
on conflict (occasion) do nothing;

-- Gulf / Egypt market config: currency, minor units, dialect, and which
-- payment methods may be SHOWN. Gateway methods stay disabled until a
-- real gateway account + keys exist (see af_feature_flags).
create table if not exists public.af_market_configs (
  country text primary key check (country ~ '^[A-Z]{2}$'),
  currency text not null check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  minor_units int not null check (minor_units between 0 and 3),
  locale text not null check (locale ~ '^[a-z]{2}-[A-Z]{2}$'),
  dialect text not null check (char_length(dialect) <= 40),
  timezone text not null check (char_length(timezone) <= 60),
  payment_methods jsonb not null default '[]'::jsonb,
  greetings jsonb not null default '{}'::jsonb,
  active boolean not null default false
);
insert into public.af_market_configs(country,currency,minor_units,locale,dialect,timezone,payment_methods,greetings,active) values
 ('EG','EGP',2,'ar-EG','مصري','Africa/Cairo',
  '[{"id":"vodafone_cash","label":"فودافون كاش","kind":"manual","enabled":true},{"id":"instapay","label":"إنستاباي","kind":"manual","enabled":true}]',
  '{"welcome":"أهلًا بيكم","congrats":"ألف مبروك"}',true),
 ('SA','SAR',2,'ar-SA','سعودي','Asia/Riyadh',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"mada","label":"مدى","kind":"gateway","enabled":false},{"id":"stc_pay","label":"STC Pay","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false),
 ('AE','AED',2,'ar-AE','إماراتي','Asia/Dubai',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"card","label":"بطاقة","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false),
 ('KW','KWD',3,'ar-KW','كويتي','Asia/Kuwait',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"knet","label":"KNET","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false),
 ('QA','QAR',2,'ar-QA','قطري','Asia/Qatar',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"card","label":"بطاقة","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false),
 ('BH','BHD',3,'ar-BH','بحريني','Asia/Bahrain',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"benefit","label":"BenefitPay","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false),
 ('OM','OMR',3,'ar-OM','عُماني','Asia/Muscat',
  '[{"id":"bank_transfer","label":"تحويل بنكي","kind":"manual","enabled":false},{"id":"card","label":"بطاقة","kind":"gateway","enabled":false}]',
  '{"welcome":"حياكم الله","congrats":"ألف مبروك"}',false)
on conflict (country) do nothing;

create or replace function public.af_get_market_config(p_country text)
returns setof public.af_market_configs
language sql security definer set search_path = public as $$
  select * from public.af_market_configs where country = upper(p_country) and active
$$;
create or replace function public.af_list_occasions()
returns setof public.af_occasion_catalog
language sql security definer set search_path = public as $$
  select * from public.af_occasion_catalog where active order by sort
$$;

-- ============================================================ 11
-- Auto payment / delivery state machine. Flags default OFF; enabling
-- requires gateway keys present (booleans only — keys never stored here).
create table if not exists public.af_feature_flags (
  id int primary key check (id = 1),
  auto_payment_enabled boolean not null default false,
  auto_delivery_enabled boolean not null default false,
  gateway_provider text check (gateway_provider is null
    or gateway_provider in ('paymob','fawry','stripe','moyasar','tap','hyperpay','other')),
  gateway_publishable_key_present boolean not null default false,
  gateway_secret_key_present boolean not null default false,
  gateway_webhook_secret_present boolean not null default false,
  updated_at timestamptz not null default now(),
  check (not auto_payment_enabled or (gateway_provider is not null
    and gateway_secret_key_present and gateway_webhook_secret_present))
);
insert into public.af_feature_flags(id) values (1) on conflict (id) do nothing;

create table if not exists public.af_payment_orders (
  id uuid primary key default gen_random_uuid(),
  order_ref text not null unique check (char_length(order_ref) between 3 and 80),
  access_token_hash text not null check (access_token_hash ~ '^[0-9a-f]{64}$'),
  amount numeric(12,3) not null check (amount >= 0),
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  provider text check (provider is null or char_length(provider) <= 40),
  status text not null default 'draft' check (status in
    ('draft','pending_payment','paid','generating','delivered',
     'payment_failed','cancelled','refunded')),
  gateway_txn_id text check (gateway_txn_id is null or char_length(gateway_txn_id) <= 120),
  idempotency_key text unique check (idempotency_key is null or char_length(idempotency_key) between 8 and 120),
  delivery_url text check (delivery_url is null or delivery_url ~ '^https://[^[:space:]]+$'),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.af_order_events (
  id bigint generated always as identity primary key,
  order_ref text not null references public.af_payment_orders(order_ref) on delete cascade,
  from_status text, to_status text not null,
  actor text not null default 'system' check (actor in ('system','owner','gateway_webhook','customer')),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now()
);

-- Owner/webhook-side transition guard (webhook runs as service role in an
-- Edge Function later; anon can never call this — see grants below).
create or replace function public.af_transition_order(
  p_order_ref text, p_to text, p_actor text default 'owner',
  p_gateway_txn_id text default null, p_delivery_url text default null)
returns table(order_ref text, status text)
language plpgsql security definer set search_path = public as $$
declare o public.af_payment_orders; ok boolean;
begin
  if not public.af_is_owner() then raise exception 'owner_only'; end if;
  select * into o from public.af_payment_orders where af_payment_orders.order_ref = p_order_ref for update;
  if not found then raise exception 'bad_order'; end if;
  ok := (o.status, p_to) in (
    ('draft','pending_payment'),('draft','cancelled'),
    ('pending_payment','paid'),('pending_payment','payment_failed'),('pending_payment','cancelled'),
    ('payment_failed','pending_payment'),('payment_failed','cancelled'),
    ('paid','generating'),('paid','refunded'),
    ('generating','delivered'),('generating','paid'),
    ('delivered','refunded'));
  if not ok then raise exception 'bad_transition:%->%', o.status, p_to; end if;
  update public.af_payment_orders set status = p_to, updated_at = now(),
      gateway_txn_id = coalesce(p_gateway_txn_id, gateway_txn_id),
      delivery_url = coalesce(p_delivery_url, delivery_url)
    where af_payment_orders.order_ref = p_order_ref;
  insert into public.af_order_events(order_ref, from_status, to_status, actor)
    values (p_order_ref, o.status, p_to, coalesce(p_actor,'owner'));
  return query select p_order_ref, p_to;
end $$;

-- Customer status poll with their access token; delivery URL only once delivered.
create or replace function public.af_get_order_status(p_order_ref text, p_token text)
returns table(order_ref text, status text, amount numeric, currency text, delivery_url text)
language plpgsql security definer set search_path = public as $$
begin
  if char_length(coalesce(p_token,'')) < 16 then raise exception 'bad_token'; end if;
  return query select o.order_ref, o.status, o.amount, o.currency,
      case when o.status = 'delivered' then o.delivery_url end
    from public.af_payment_orders o
    where o.order_ref = p_order_ref
      and o.access_token_hash = encode(extensions.digest(p_token,'sha256'),'hex');
  if not found then raise exception 'bad_token'; end if;
end $$;

-- ============================================================ RLS/grants
do $$
declare t text;
begin
  foreach t in array array[
    'af_event_access','af_guest_invites','af_save_the_dates','af_referral_codes',
    'af_referral_redemptions','af_partners','af_commission_ledger','af_resellers',
    'af_reseller_orders','af_occasion_catalog','af_market_configs',
    'af_feature_flags','af_payment_orders','af_order_events']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('drop policy if exists "owner manage %s" on public.%I', t, t);
    execute format('create policy "owner manage %s" on public.%I for all to authenticated
      using (public.af_is_owner()) with check (public.af_is_owner())', t, t);
  end loop;
end $$;

-- Public RPCs: anon execute only. Owner RPCs: authenticated (jwt checked inside).
revoke all on function public.af_get_guest_invite(text,text) from public;
revoke all on function public.af_submit_named_rsvp(text,text,boolean,int) from public;
revoke all on function public.af_door_checkin(text,text,text,text) from public;
revoke all on function public.af_get_public_event_extras(text) from public;
revoke all on function public.af_get_save_the_date(text) from public;
revoke all on function public.af_validate_referral(text,numeric,text) from public;
revoke all on function public.af_get_market_config(text) from public;
revoke all on function public.af_list_occasions() from public;
revoke all on function public.af_get_order_status(text,text) from public;
revoke all on function public.af_redeem_referral(text,text,numeric,text) from public;
revoke all on function public.af_record_commission(uuid,text,numeric) from public;
revoke all on function public.af_transition_order(text,text,text,text,text) from public;
grant execute on function public.af_get_guest_invite(text,text) to anon;
grant execute on function public.af_submit_named_rsvp(text,text,boolean,int) to anon;
grant execute on function public.af_door_checkin(text,text,text,text) to anon;
grant execute on function public.af_get_public_event_extras(text) to anon;
grant execute on function public.af_get_save_the_date(text) to anon;
grant execute on function public.af_validate_referral(text,numeric,text) to anon;
grant execute on function public.af_get_market_config(text) to anon;
grant execute on function public.af_list_occasions() to anon;
grant execute on function public.af_get_order_status(text,text) to anon;
grant execute on function public.af_redeem_referral(text,text,numeric,text) to authenticated;
grant execute on function public.af_record_commission(uuid,text,numeric) to authenticated;
grant execute on function public.af_transition_order(text,text,text,text,text) to authenticated;
