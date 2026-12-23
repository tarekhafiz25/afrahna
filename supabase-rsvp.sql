-- Afrahna free RSVP guest count (2026-12-22; photo-reminder consent 2026-12-23)
-- Optional WhatsApp number is stored ONLY with explicit photo-reminder consent,
-- and is returned ONLY by the secret-code dashboard RPC. No anon table access.
-- One private dashboard per invitation VERSION (groom slug / bride slug separate).
-- Only SHA-256 hash of recipient secret stored. No direct anon table access.
create extension if not exists pgcrypto;
create table if not exists public.rsvp_dashboards (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,90}$'),
  secret_hash text not null check (secret_hash ~ '^[0-9a-f]{64}$'),
  submit_close_after timestamptz not null,
  view_close_after timestamptz not null,
  max_guests int not null default 2000 check (max_guests between 10 and 10000),
  created_at timestamptz not null default now()
);
create table if not exists public.rsvp_guests (
  id uuid primary key default gen_random_uuid(),
  dashboard_id uuid not null references public.rsvp_dashboards(id) on delete cascade,
  guest_token_hash text not null check (guest_token_hash ~ '^[0-9a-f]{64}$'),
  guest_name text not null check (char_length(trim(guest_name)) between 2 and 80),
  attending boolean not null,
  companions int not null default 0 check (companions between 0 and 20),
  whatsapp_phone text check (whatsapp_phone is null or whatsapp_phone ~ '^\+[1-9][0-9]{7,14}$'),
  photo_reminder_consent boolean not null default false,
  reminder_sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(dashboard_id, guest_token_hash)
);
-- Existing deployments: add the photo-reminder columns idempotently.
alter table public.rsvp_guests add column if not exists whatsapp_phone text;
alter table public.rsvp_guests add column if not exists photo_reminder_consent boolean not null default false;
alter table public.rsvp_guests add column if not exists reminder_sent_at timestamptz;
do $$ begin
  alter table public.rsvp_guests add constraint rsvp_guests_phone_format
    check (whatsapp_phone is null or whatsapp_phone ~ '^\+[1-9][0-9]{7,14}$');
exception when duplicate_object then null; end $$;
do $$ begin
  -- A number may exist only with consent, and consent only with a number.
  alter table public.rsvp_guests add constraint rsvp_guests_phone_needs_consent
    check ((whatsapp_phone is null) = (not photo_reminder_consent));
exception when duplicate_object then null; end $$;
create index if not exists rsvp_guests_dash_idx on public.rsvp_guests(dashboard_id, updated_at desc);
alter table public.rsvp_dashboards enable row level security;
alter table public.rsvp_guests enable row level security;
revoke all on public.rsvp_dashboards, public.rsvp_guests from anon, authenticated;

-- Old 5-arg signature replaced by 7-arg with defaults (named-arg calls keep working).
drop function if exists public.submit_rsvp(text,text,text,boolean,int);
create or replace function public.submit_rsvp(
  p_slug text, p_guest_token text, p_guest_name text, p_attending boolean, p_companions int default 0,
  p_whatsapp_phone text default null, p_photo_reminder_consent boolean default false)
returns table(attending_count bigint, declined_count bigint, companions_count bigint, total_people bigint)
language plpgsql security definer set search_path = public as $$
declare d public.rsvp_dashboards; n int; token_hash text; phone text; consent boolean;
begin
  if char_length(trim(coalesce(p_guest_name,''))) < 2 then raise exception 'bad_name'; end if;
  if coalesce(p_companions,0) < 0 or coalesce(p_companions,0) > 20 then raise exception 'bad_companions'; end if;
  if char_length(coalesce(p_guest_token,'')) < 16 then raise exception 'bad_token'; end if;
  -- Photo-reminder phone: normalize server-side; without explicit consent the
  -- number is discarded, never stored. Consent with an invalid number is rejected.
  consent := coalesce(p_photo_reminder_consent,false);
  phone := regexp_replace(coalesce(p_whatsapp_phone,''), '[\s\-().]', '', 'g');
  if phone like '00%' then phone := '+' || substr(phone,3); end if;
  if phone ~ '^01[0125][0-9]{8}$' then phone := '+20' || substr(phone,2);
  elsif phone ~ '^1[0125][0-9]{8}$' then phone := '+20' || phone;
  elsif phone ~ '^[0-9]+$' then phone := '+' || phone; end if;
  if not consent then
    phone := null;
  elsif phone !~ '^\+[1-9][0-9]{7,14}$' then
    raise exception 'bad_phone';
  end if;
  select * into d from public.rsvp_dashboards where slug=p_slug;
  if not found or d.submit_close_after <= now() then raise exception 'rsvp_closed'; end if;
  token_hash := encode(extensions.digest(p_guest_token,'sha256'),'hex');
  select count(*) into n from public.rsvp_guests where dashboard_id=d.id;
  if n >= d.max_guests and not exists(select 1 from public.rsvp_guests where dashboard_id=d.id and guest_token_hash=token_hash) then
    raise exception 'rsvp_full';
  end if;
  -- basic anti-spam: max 30 new/updated rows per dashboard per minute
  select count(*) into n from public.rsvp_guests where dashboard_id=d.id and updated_at > now()-interval '1 minute';
  if n >= 30 then raise exception 'rate_limited'; end if;
  insert into public.rsvp_guests(dashboard_id,guest_token_hash,guest_name,attending,companions,whatsapp_phone,photo_reminder_consent)
  values(d.id,token_hash,left(trim(p_guest_name),80),p_attending,case when p_attending then coalesce(p_companions,0) else 0 end,phone,consent)
  on conflict(dashboard_id,guest_token_hash) do update
    set guest_name=excluded.guest_name, attending=excluded.attending,
        companions=excluded.companions, whatsapp_phone=excluded.whatsapp_phone,
        photo_reminder_consent=excluded.photo_reminder_consent,
        reminder_sent_at=case when excluded.whatsapp_phone is distinct from public.rsvp_guests.whatsapp_phone
                              then null else public.rsvp_guests.reminder_sent_at end,
        updated_at=now();
  return query select
    count(*) filter(where attending), count(*) filter(where not attending),
    coalesce(sum(companions) filter(where attending),0),
    coalesce(sum(case when attending then 1+companions else 0 end),0)
  from public.rsvp_guests where dashboard_id=d.id;
end $$;

drop function if exists public.list_rsvp_guests(text,text);
create or replace function public.list_rsvp_guests(p_slug text, p_secret text)
returns table(id uuid, guest_name text, attending boolean, companions int, whatsapp_phone text, photo_reminder_consent boolean, reminder_sent_at timestamptz, created_at timestamptz, updated_at timestamptz, submit_close_after timestamptz, view_close_after timestamptz)
language plpgsql security definer set search_path = public as $$
declare d public.rsvp_dashboards;
begin
  select * into d from public.rsvp_dashboards where slug=p_slug;
  if not found or d.view_close_after <= now() or d.secret_hash <> encode(extensions.digest(coalesce(p_secret,''),'sha256'),'hex') then
    raise exception 'bad_secret';
  end if;
  return query select g.id,g.guest_name,g.attending,g.companions,g.whatsapp_phone,g.photo_reminder_consent,g.reminder_sent_at,g.created_at,g.updated_at,d.submit_close_after,d.view_close_after
    from public.rsvp_guests g where g.dashboard_id=d.id order by g.updated_at desc;
end $$;

create or replace function public.mark_rsvp_reminder_sent(p_slug text, p_secret text, p_guest uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare d public.rsvp_dashboards;
begin
  select * into d from public.rsvp_dashboards where slug=p_slug;
  if not found or d.secret_hash <> encode(extensions.digest(coalesce(p_secret,''),'sha256'),'hex') then raise exception 'bad_secret'; end if;
  update public.rsvp_guests set reminder_sent_at=now()
    where id=p_guest and dashboard_id=d.id and photo_reminder_consent and whatsapp_phone is not null;
  return found;
end $$;

create or replace function public.delete_rsvp_guest(p_slug text, p_secret text, p_guest uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare d public.rsvp_dashboards;
begin
  select * into d from public.rsvp_dashboards where slug=p_slug;
  if not found or d.secret_hash <> encode(extensions.digest(coalesce(p_secret,''),'sha256'),'hex') then raise exception 'bad_secret'; end if;
  delete from public.rsvp_guests where id=p_guest and dashboard_id=d.id;
  return found;
end $$;

revoke all on function public.submit_rsvp(text,text,text,boolean,int,text,boolean) from public;
revoke all on function public.list_rsvp_guests(text,text) from public;
revoke all on function public.delete_rsvp_guest(text,text,uuid) from public;
revoke all on function public.mark_rsvp_reminder_sent(text,text,uuid) from public;
grant execute on function public.submit_rsvp(text,text,text,boolean,int,text,boolean) to anon;
grant execute on function public.list_rsvp_guests(text,text) to anon;
grant execute on function public.delete_rsvp_guest(text,text,uuid) to anon;
grant execute on function public.mark_rsvp_reminder_sent(text,text,uuid) to anon;
