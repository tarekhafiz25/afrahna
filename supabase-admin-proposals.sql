-- Afrahna admin proposals (2026-12-25): Google-primary gate support,
-- idle lock setting, login log, non-owner alerts, roles, logout-all support,
-- automatic backup export RPC, in-admin notifications, quick search,
-- maintenance mode. Idempotent. Depends on supabase-roadmap-phase2.sql
-- (afrahna_admins/afrahna_orders/afrahna_current_role) and reviews tables.
-- No secrets. Direct table access is denied; RPCs enforce roles server-side.
begin;

create table if not exists public.afrahna_admin_settings (
  id int primary key check (id = 1),
  maintenance_enabled boolean not null default false,
  maintenance_message text not null default 'بنعمل صيانة سريعة دلوقتي، والطلبات واقفة مؤقتًا. جرّب تاني بعد شوية، أو كلمنا واتساب لو مناسبتك قريبة.',
  idle_lock_minutes int not null default 15 check (idle_lock_minutes between 2 and 240),
  auto_backup_enabled boolean not null default true,
  updated_by text,
  updated_at timestamptz not null default now()
);
insert into public.afrahna_admin_settings(id) values (1) on conflict (id) do nothing;

create table if not exists public.afrahna_login_log (
  id bigint generated always as identity primary key,
  actor_email text not null,
  role text,
  success boolean not null,
  device text,
  created_at timestamptz not null default now()
);
create index if not exists afrahna_login_log_created_idx
  on public.afrahna_login_log(created_at desc);

create table if not exists public.afrahna_admin_notifications (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('order','review','login_denied','system')),
  title text not null,
  body text not null default '',
  ref_code text,
  is_read boolean not null default false,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  read_by text
);
create index if not exists afrahna_admin_notifications_unread_idx
  on public.afrahna_admin_notifications(is_read, created_at desc);

alter table public.afrahna_admin_settings enable row level security;
alter table public.afrahna_login_log enable row level security;
alter table public.afrahna_admin_notifications enable row level security;
revoke all on public.afrahna_admin_settings, public.afrahna_login_log,
  public.afrahna_admin_notifications from public, anon, authenticated;
revoke all on sequence public.afrahna_login_log_id_seq
  from public, anon, authenticated;

-- Public storefront may read only maintenance state/message.
create or replace function public.afrahna_public_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'maintenance_enabled', maintenance_enabled,
    'maintenance_message', maintenance_message)
  from public.afrahna_admin_settings where id = 1
$$;

-- Maintenance also blocks order creation server-side (WhatsApp fallback in
-- the storefront is disabled by the UI when maintenance is known on).
create or replace function public.afrahna_block_maintenance_order()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.afrahna_admin_settings
             where id = 1 and maintenance_enabled) then
    raise exception 'maintenance_mode' using errcode = '55000';
  end if;
  return new;
end $$;
drop trigger if exists afrahna_orders_maintenance_guard on public.afrahna_orders;
create trigger afrahna_orders_maintenance_guard
  before insert on public.afrahna_orders
  for each row execute function public.afrahna_block_maintenance_order();

create or replace function public.afrahna_notify_new_order()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.afrahna_admin_notifications(kind,title,body,ref_code)
  values ('order','طلب جديد وصل',
          new.customer_name || ' — ' || new.occasion || ' — ' ||
          coalesce(new.quoted_total_egp::text,'') || ' جنيه',
          new.order_code);
  return new;
end $$;
drop trigger if exists afrahna_orders_admin_notify on public.afrahna_orders;
create trigger afrahna_orders_admin_notify
  after insert on public.afrahna_orders
  for each row execute function public.afrahna_notify_new_order();

create or replace function public.afrahna_notify_new_review()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.afrahna_admin_notifications(kind,title,body,ref_code)
  values ('review','تقييم جديد قيد المراجعة',
          coalesce(new.name,'عميل') || ' — ' || coalesce(new.stars::text,'') || ' نجوم',
          new.id::text);
  return new;
end $$;
drop trigger if exists reviews_admin_notify on public.reviews;
create trigger reviews_admin_notify
  after insert on public.reviews
  for each row when (new.status = 'pending')
  execute function public.afrahna_notify_new_review();

-- Called after every authenticated gate check. Records device/time; a
-- non-admin authenticated account creates a login_denied alert for owner.
create or replace function public.afrahna_log_login(p_device text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_email text := public.afrahna_actor_email();
  v_role text := public.afrahna_current_role();
begin
  if v_email = '' then raise exception 'forbidden' using errcode='42501'; end if;
  insert into public.afrahna_login_log(actor_email,role,success,device)
  values (v_email, v_role, v_role is not null, left(coalesce(p_device,''),300));
  if v_role is null then
    insert into public.afrahna_admin_notifications(kind,title,body,ref_code)
    values ('login_denied','محاولة دخول من حساب غير مصرح',
            'حساب حاول يدخل الإدارة وتم رفضه: ' || v_email, v_email);
  end if;
  return jsonb_build_object('role', v_role, 'allowed', v_role is not null);
end $$;

create or replace function public.afrahna_admin_dashboard()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_role text := public.afrahna_current_role();
begin
  perform public.afrahna_require_admin('viewer');
  return jsonb_build_object(
    'role', v_role,
    'settings', (select to_jsonb(s) from public.afrahna_admin_settings s where id=1),
    'unread_notifications', (select count(*) from public.afrahna_admin_notifications where not is_read),
    'notifications', coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at desc)
      from (select * from public.afrahna_admin_notifications
            order by created_at desc limit 50) n), '[]'::jsonb),
    'login_log', coalesce((select jsonb_agg(to_jsonb(l) order by l.created_at desc)
      from (select * from public.afrahna_login_log
            order by created_at desc limit 30) l), '[]'::jsonb),
    'admins', case when v_role='owner' then coalesce((select jsonb_agg(to_jsonb(a) order by a.role,a.email)
      from public.afrahna_admins a), '[]'::jsonb) else '[]'::jsonb end,
    'counts', jsonb_build_object(
      'orders_new', (select count(*) from public.afrahna_orders where status='new'),
      'reviews_pending', (select count(*) from public.reviews where status='pending'))
  );
end $$;

create or replace function public.afrahna_admin_mark_notifications_read()
returns int language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  perform public.afrahna_require_admin('viewer');
  update public.afrahna_admin_notifications
     set is_read=true, read_at=now(), read_by=public.afrahna_actor_email()
   where not is_read;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.afrahna_admin_set_maintenance(
  p_enabled boolean, p_message text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform public.afrahna_require_admin('admin');
  update public.afrahna_admin_settings set
    maintenance_enabled = coalesce(p_enabled,false),
    maintenance_message = coalesce(nullif(btrim(p_message),''),
      'بنعمل صيانة سريعة دلوقتي، والطلبات واقفة مؤقتًا. جرّب تاني بعد شوية، أو كلمنا واتساب لو مناسبتك قريبة.'),
    updated_by = public.afrahna_actor_email(), updated_at = now()
  where id=1;
  insert into public.afrahna_admin_notifications(kind,title,body)
  values ('system',
    case when p_enabled then 'وضع الصيانة اتفعّل' else 'وضع الصيانة اتوقف' end,
    'بواسطة ' || public.afrahna_actor_email());
  return public.afrahna_public_settings();
end $$;

create or replace function public.afrahna_admin_set_idle_lock(p_minutes int)
returns int language plpgsql security definer set search_path = public as $$
begin
  perform public.afrahna_require_admin('admin');
  if p_minutes is null or p_minutes < 2 or p_minutes > 240 then
    raise exception 'invalid_idle_minutes' using errcode='22023';
  end if;
  update public.afrahna_admin_settings
     set idle_lock_minutes=p_minutes,
         updated_by=public.afrahna_actor_email(), updated_at=now()
   where id=1;
  return p_minutes;
end $$;

-- Owner-only role management. Owner row itself cannot be demoted/disabled.
create or replace function public.afrahna_admin_manage_role(
  p_email text, p_role text, p_active boolean default true)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_email text := lower(btrim(coalesce(p_email,'')));
begin
  perform public.afrahna_require_admin('owner');
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
     or p_role not in ('owner','admin','viewer') then
    raise exception 'invalid_role_payload' using errcode='22023';
  end if;
  if v_email = 'tarekhafiz25@gmail.com' and (p_role <> 'owner' or not coalesce(p_active,true)) then
    raise exception 'owner_locked' using errcode='55000';
  end if;
  insert into public.afrahna_admins(email,role,is_active,created_by,updated_at)
  values (v_email,p_role,coalesce(p_active,true),public.afrahna_actor_email(),now())
  on conflict (email) do update set role=excluded.role,
    is_active=excluded.is_active, updated_at=now();
  return jsonb_build_object('email',v_email,'role',p_role,
                            'is_active',coalesce(p_active,true));
end $$;

create or replace function public.afrahna_admin_quick_search(p_query text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_q text := btrim(coalesce(p_query,''));
  v_digits text := regexp_replace(coalesce(p_query,''),'[^0-9]','','g');
begin
  perform public.afrahna_require_admin('viewer');
  if char_length(v_q) < 2 then return jsonb_build_object('orders','[]'::jsonb,'reviews','[]'::jsonb); end if;
  return jsonb_build_object(
    'orders', coalesce((select jsonb_agg(jsonb_build_object(
        'order_code',o.order_code,'customer_name',o.customer_name,
        'customer_phone',o.customer_phone,'status',o.status,
        'quoted_total_egp',o.quoted_total_egp,'created_at',o.created_at)
        order by o.created_at desc)
      from (select * from public.afrahna_orders
            where order_code ilike '%'||v_q||'%'
               or customer_name ilike '%'||v_q||'%'
               or (v_digits<>'' and customer_phone like '%'||v_digits||'%')
            order by created_at desc limit 20) o),'[]'::jsonb),
    'reviews', coalesce((select jsonb_agg(jsonb_build_object(
        'id',r.id,'name',r.name,'phone',r.phone,'status',r.status,
        'stars',r.stars,'created_at',r.created_at) order by r.created_at desc)
      from (select * from public.reviews
            where name ilike '%'||v_q||'%'
               or (v_digits<>'' and coalesce(phone,'') like '%'||v_digits||'%')
            order by created_at desc limit 20) r),'[]'::jsonb));
end $$;

-- Automatic backup payload (admin UI downloads it on entry when enabled and
-- last backup is >24h, plus manual button). No tokens/password hashes.
create or replace function public.afrahna_admin_backup()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.afrahna_require_admin('admin');
  return jsonb_build_object(
    'app','afrahna-supabase-backup','version',1,'exported_at',now(),
    'settings',(select to_jsonb(s) from public.afrahna_admin_settings s where id=1),
    'admins',coalesce((select jsonb_agg(to_jsonb(a)) from public.afrahna_admins a),'[]'::jsonb),
    'orders',coalesce((select jsonb_agg(to_jsonb(o)-'access_token_hash' order by o.created_at)
      from public.afrahna_orders o),'[]'::jsonb),
    'order_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at)
      from public.afrahna_order_events e),'[]'::jsonb),
    'reviews',coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at)
      from public.reviews r),'[]'::jsonb),
    'notifications',coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at)
      from public.afrahna_admin_notifications n),'[]'::jsonb),
    'login_log',coalesce((select jsonb_agg(to_jsonb(l) order by l.created_at)
      from public.afrahna_login_log l),'[]'::jsonb));
end $$;

-- Role-based review/album/dashboard access (viewer read, admin+ mutate),
-- replacing owner-email-only policies while owner keeps full access.
drop policy if exists "owner select reviews" on public.reviews;
drop policy if exists "admin select reviews" on public.reviews;
create policy "admin select reviews" on public.reviews
  for select to authenticated using (public.afrahna_is_admin('viewer'));
drop policy if exists "owner update reviews" on public.reviews;
drop policy if exists "admin update reviews" on public.reviews;
create policy "admin update reviews" on public.reviews
  for update to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));
drop policy if exists "owner delete reviews" on public.reviews;
drop policy if exists "admin delete reviews" on public.reviews;
create policy "admin delete reviews" on public.reviews
  for delete to authenticated using (public.afrahna_is_admin('admin'));
drop policy if exists "owner manage guest albums" on public.guest_albums;
drop policy if exists "admin manage guest albums" on public.guest_albums;
create policy "admin manage guest albums" on public.guest_albums
  for all to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));
drop policy if exists "owner manage rsvp dashboards" on public.rsvp_dashboards;
drop policy if exists "admin manage rsvp dashboards" on public.rsvp_dashboards;
create policy "admin manage rsvp dashboards" on public.rsvp_dashboards
  for all to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));
drop policy if exists "owner review notifications" on public.review_notifications;
drop policy if exists "admin review notifications" on public.review_notifications;
create policy "admin review notifications" on public.review_notifications
  for all to authenticated
  using (public.afrahna_is_admin('admin'))
  with check (public.afrahna_is_admin('admin'));

revoke execute on function
  public.afrahna_public_settings(), public.afrahna_log_login(text),
  public.afrahna_admin_dashboard(), public.afrahna_admin_mark_notifications_read(),
  public.afrahna_admin_set_maintenance(boolean,text),
  public.afrahna_admin_set_idle_lock(int),
  public.afrahna_admin_manage_role(text,text,boolean),
  public.afrahna_admin_quick_search(text), public.afrahna_admin_backup(),
  public.afrahna_block_maintenance_order(), public.afrahna_notify_new_order(),
  public.afrahna_notify_new_review()
  from public, anon, authenticated;
grant execute on function public.afrahna_public_settings() to anon, authenticated;
grant execute on function
  public.afrahna_log_login(text), public.afrahna_admin_dashboard(),
  public.afrahna_admin_mark_notifications_read(),
  public.afrahna_admin_set_maintenance(boolean,text),
  public.afrahna_admin_set_idle_lock(int),
  public.afrahna_admin_manage_role(text,text,boolean),
  public.afrahna_admin_quick_search(text), public.afrahna_admin_backup()
  to authenticated;

commit;
