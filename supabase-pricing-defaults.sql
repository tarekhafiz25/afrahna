-- Afrahna pricing defaults (2026-12-25) — owner-editable DEFAULTS for the
-- new/undecided items only. Idempotent and non-destructive:
--   * Seeds use ON CONFLICT DO NOTHING / "where price is null", so re-running
--     this file NEVER overwrites a value the owner has since changed.
--   * Settled live prices are untouched: wedding 299, other occasions 199,
--     VIP +149, guest album +149, bundle 498 (was 795), bride version +149,
--     couple photo +99, extra edit +99, short link +149, reminder +99,
--     story video +149. They are not stored here and not modified here.
--   * New occasions keep active=false; only their default price is filled.
-- Apply AFTER supabase-roadmap-phase34.sql (needs af_occasion_catalog +
-- af_is_owner). Local file only until the owner approves applying it.
-- Full rationale + how to change each value: docs-pricing-defaults.md
create extension if not exists pgcrypto;

create or replace function public.af_is_owner() returns boolean
language sql stable as $$
  select lower(coalesce(auth.jwt() ->> 'email','')) = 'tarekhafiz25@gmail.com'
$$;
revoke all on function public.af_is_owner() from public;

-- ------------------------------------------------- owner-editable config
-- One row per default. value_numeric for amounts/percents/counts.
-- The owner edits a row (Supabase table editor or the UPDATE examples in
-- docs-pricing-defaults.md); future admin UI reads via af_get_pricing_config.
create table if not exists public.af_pricing_config (
  key text primary key check (key ~ '^[a-z][a-z0-9_.]{2,80}$'),
  value_numeric numeric(12,3) check (value_numeric is null or value_numeric >= 0),
  value_json jsonb,
  currency text not null default 'EGP'
    check (currency in ('EGP','SAR','AED','KWD','QAR','BHD','OMR','USD')),
  owner_editable boolean not null default true,
  note_ar text check (note_ar is null or char_length(note_ar) <= 300),
  updated_at timestamptz not null default now(),
  check (value_numeric is not null or value_json is not null)
);

insert into public.af_pricing_config(key, value_numeric, note_ar) values
  -- memories retention (after the free window)
  ('retention.paid_12m_egp',        149,  'الاحتفاظ بالذكريات ١٢ شهرًا بعد الفترة المجانية'),
  ('retention.paid_months',         12,  'مدة باقة الاحتفاظ المدفوعة بالشهور'),
  ('retention.lifetime_egp',        299, 'الاحتفاظ مدى حياة المنصة — دفعة واحدة'),
  -- referral: buyer discount + referrer cash, capped, threshold payout
  ('referral.buyer_discount_percent', 10, 'خصم المشتري بكود إحالة %'),
  ('referral.buyer_discount_cap_egp', 50, 'سقف خصم الإحالة للطلب الواحد'),
  ('referral.cash_percent_of_net',    10, 'كاش صاحب الإحالة % من الصافي المدفوع'),
  ('referral.cash_cap_egp',           50, 'سقف كاش الإحالة للطلب الواحد'),
  ('referral.payout_threshold_egp',   100,'الحد الأدنى لصرف كاش الإحالة (شهريًا بعد التسليم)'),
  -- partner commissions on net collected, capped, threshold payout
  ('commission.hall_percent',         15, 'عمولة القاعة % من الصافي المحصّل'),
  ('commission.photographer_percent', 10, 'عمولة المصور % من الصافي المحصّل'),
  ('commission.planner_percent',      15, 'عمولة منظم الحفلات % من الصافي المحصّل'),
  ('commission.other_percent',        10, 'عمولة شريك آخر % من الصافي المحصّل'),
  ('commission.cap_per_order_egp',    75, 'سقف العمولة للطلب الواحد'),
  ('commission.payout_threshold_egp', 200,'الحد الأدنى لصرف العمولات (شهريًا)'),
  -- reseller wholesale
  ('reseller.wholesale_discount_percent',      30, 'خصم الجملة للموزع % من سعر التجزئة (أساسي + إضافات)'),
  ('reseller.credit_limit_egp',                0,  'حد الائتمان الافتراضي — صفر يعني دفع مقدم'),
  ('reseller.max_advertised_discount_percent', 10, 'أقصى خصم معلن للموزع تحت سعر التجزئة %'),
  ('reseller.volume_rebate_percent',           5,  'مكافأة حجم إضافية % تُحتسب الشهر التالي'),
  ('reseller.volume_rebate_monthly_orders',    20, 'عدد الطلبات المدفوعة شهريًا لاستحقاق مكافأة الحجم')
on conflict (key) do nothing;

-- -------------------------------------- new occasion default prices only
-- Fills the price where it is still NULL; never changes active (the three
-- new occasions stay inactive until the owner activates them after their
-- templates are ready) and never touches the six settled occasions.
do $$
begin
  if to_regclass('public.af_occasion_catalog') is not null then
    update public.af_occasion_catalog set price_egp = 299
      where occasion = 'shop_opening' and price_egp is null;
    update public.af_occasion_catalog set price_egp = 249
      where occasion = 'iftar' and price_egp is null;
    update public.af_occasion_catalog set price_egp = 449
      where occasion = 'conference' and price_egp is null;
  end if;
end $$;

-- ------------------------------------------------------------- RLS/grants
-- Internal pricing policy (referral/commission/reseller margins) is owner
-- only: no anon access, no public RPC. Customer-facing occasion prices
-- remain served by af_list_occasions (active rows only) from phase34.
alter table public.af_pricing_config enable row level security;
revoke all on public.af_pricing_config from anon, authenticated;
grant select, insert, update, delete on public.af_pricing_config to authenticated;
drop policy if exists "owner manage af_pricing_config" on public.af_pricing_config;
create policy "owner manage af_pricing_config" on public.af_pricing_config
  for all to authenticated
  using (public.af_is_owner()) with check (public.af_is_owner());

create or replace function public.af_get_pricing_config()
returns setof public.af_pricing_config
language plpgsql security definer set search_path = public as $$
begin
  if not public.af_is_owner() then raise exception 'owner_only'; end if;
  return query select * from public.af_pricing_config order by key;
end $$;
revoke all on function public.af_get_pricing_config() from public;
grant execute on function public.af_get_pricing_config() to authenticated;

-- ------------------------------------------------- admin pricing tab RPCs
-- Owner-only. Settled occasion prices are NOT editable here (wedding 299,
-- others 199, VIP/album/bundle in storefront code); only the three new
-- occasions + af_pricing_config defaults can change from the admin tab.
create or replace function public.af_admin_pricing()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.afrahna_is_admin('owner') then raise exception 'forbidden'; end if;
  return jsonb_build_object(
    'config', coalesce((select jsonb_agg(to_jsonb(c) order by c.key)
                         from public.af_pricing_config c), '[]'::jsonb),
    'occasions', coalesce((select jsonb_agg(to_jsonb(o) order by o.sort)
                            from public.af_occasion_catalog o
                            where o.occasion in ('shop_opening','iftar','conference')),
                           '[]'::jsonb));
end $$;
revoke all on function public.af_admin_pricing() from public;
grant execute on function public.af_admin_pricing() to authenticated;

create or replace function public.af_update_pricing_config(p_key text, p_value numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_row public.af_pricing_config;
begin
  if not public.afrahna_is_admin('owner') then raise exception 'forbidden'; end if;
  if p_value is null or p_value < 0 or p_value > 1000000 then
    raise exception 'invalid_value'; end if;
  update public.af_pricing_config
     set value_numeric = p_value, updated_at = now()
   where key = p_key and owner_editable
   returning * into v_row;
  if not found then raise exception 'unknown_key'; end if;
  return to_jsonb(v_row);
end $$;
revoke all on function public.af_update_pricing_config(text,numeric) from public;
grant execute on function public.af_update_pricing_config(text,numeric) to authenticated;

create or replace function public.af_update_new_occasion(p_occasion text, p_price numeric, p_active boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_row public.af_occasion_catalog;
begin
  if not public.afrahna_is_admin('owner') then raise exception 'forbidden'; end if;
  if p_occasion not in ('shop_opening','iftar','conference') then
    raise exception 'settled_price_locked'; end if;
  if p_price is null or p_price < 0 or p_price > 1000000 then
    raise exception 'invalid_value'; end if;
  update public.af_occasion_catalog
     set price_egp = p_price, active = coalesce(p_active, active)
   where occasion = p_occasion
   returning * into v_row;
  if not found then raise exception 'unknown_occasion'; end if;
  return to_jsonb(v_row);
end $$;
revoke all on function public.af_update_new_occasion(text,numeric,boolean) from public;
grant execute on function public.af_update_new_occasion(text,numeric,boolean) to authenticated;
revoke all on function public.af_admin_pricing() from anon;
revoke all on function public.af_update_pricing_config(text,numeric) from anon;
revoke all on function public.af_update_new_occasion(text,numeric,boolean) from anon;
revoke all on function public.af_get_pricing_config() from anon;
