-- Afrahna optional customer photo with a review (2026-12-25)
-- Private bucket. Anon may upload a random pending JPEG and may read it
-- only after the referencing review is approved. Owner email may moderate.

alter table public.reviews add column if not exists photo_path text;

alter table public.reviews drop constraint if exists reviews_photo_path_format;
alter table public.reviews add constraint reviews_photo_path_format
  check (photo_path is null or photo_path ~ '^pending/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$');

grant insert (photo_path) on public.reviews to anon;
grant select (photo_path) on public.reviews to anon;
grant select (photo_path), update (photo_path) on public.reviews to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('review-photos', 'review-photos', false, 1048576, array['image/jpeg'])
on conflict (id) do update
set public = false,
    file_size_limit = 1048576,
    allowed_mime_types = array['image/jpeg'];

drop policy if exists "review_photos_anon_insert_pending" on storage.objects;
create policy "review_photos_anon_insert_pending" on storage.objects
  for insert to anon
  with check (
    bucket_id = 'review-photos'
    and name ~ '^pending/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  );

drop policy if exists "review_photos_anon_select_approved" on storage.objects;
create policy "review_photos_anon_select_approved" on storage.objects
  for select to anon
  using (
    bucket_id = 'review-photos'
    and exists (
      select 1 from public.reviews r
      where r.photo_path = storage.objects.name
        and r.status = 'approved'
    )
  );

drop policy if exists "review_photos_owner_select" on storage.objects;
create policy "review_photos_owner_select" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'review-photos'
    and lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com'
  );

drop policy if exists "review_photos_owner_update" on storage.objects;
create policy "review_photos_owner_update" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'review-photos'
    and lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com'
  )
  with check (
    bucket_id = 'review-photos'
    and lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com'
  );

drop policy if exists "review_photos_owner_delete" on storage.objects;
create policy "review_photos_owner_delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'review-photos'
    and lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com'
  );

alter table public.reviews add column if not exists gender text;
alter table public.reviews drop constraint if exists reviews_gender_check;
alter table public.reviews add constraint reviews_gender_check
  check (gender is null or gender in ('boy','girl'));
grant insert (gender) on public.reviews to anon;
grant select (gender) on public.reviews to anon;
grant select (gender), update (gender) on public.reviews to authenticated;

-- Storage SELECT policies are evaluated together. Security-definer helpers
-- prevent an unrelated private-table policy from denying approved photos.
create or replace function public.review_photo_approved(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.reviews r
    where r.photo_path = p_name and r.status = 'approved'
  )
$$;
revoke all on function public.review_photo_approved(text) from public;
grant execute on function public.review_photo_approved(text) to anon, authenticated;

drop policy if exists "review_photos_anon_select_approved" on storage.objects;
create policy "review_photos_anon_select_approved" on storage.objects
  for select to anon
  using (bucket_id = 'review-photos' and public.review_photo_approved(name));

create or replace function public.link_asset_readable(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.link_profiles p
    where (p_name = p.logo_path or p_name = p.background_path)
      and (
        (p.status = 'active' and (p.expires_at is null or p.expires_at > now()))
        or (p.status = 'trial'
            and (p.trial_expires_at is null or p.trial_expires_at > now())
            and (p.expires_at is null or p.expires_at > now()))
      )
  )
$$;
revoke all on function public.link_asset_readable(text) from public;
grant execute on function public.link_asset_readable(text) to anon, authenticated;

drop policy if exists "link_assets_active_select" on storage.objects;
create policy "link_assets_active_select" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'link-assets' and public.link_asset_readable(name));

-- Review proposals: verified badge, owner reply, invitation photo, notifications.
alter table public.reviews add column if not exists verified boolean not null default false;
alter table public.reviews add column if not exists owner_reply text;
alter table public.reviews add column if not exists invitation_photo_path text;
alter table public.reviews add column if not exists invitation_photo_consent boolean not null default false;
alter table public.reviews drop constraint if exists reviews_owner_reply_len;
alter table public.reviews add constraint reviews_owner_reply_len
  check (owner_reply is null or char_length(owner_reply) <= 600);
alter table public.reviews drop constraint if exists reviews_invitation_photo_format;
alter table public.reviews add constraint reviews_invitation_photo_format
  check (invitation_photo_path is null or invitation_photo_path ~ '^pending/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$');
alter table public.reviews drop constraint if exists reviews_invitation_photo_consent_check;
alter table public.reviews add constraint reviews_invitation_photo_consent_check
  check (invitation_photo_path is null or invitation_photo_consent = true);

grant insert (invitation_photo_path, invitation_photo_consent) on public.reviews to anon;
grant select (verified, owner_reply, invitation_photo_path) on public.reviews to anon;
grant select (verified, owner_reply, invitation_photo_path, invitation_photo_consent),
      update (verified, owner_reply, invitation_photo_path, invitation_photo_consent)
  on public.reviews to authenticated;

create or replace function public.review_photo_approved(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.reviews r
    where r.status = 'approved'
      and (r.photo_path = p_name
           or (r.invitation_photo_path = p_name and r.invitation_photo_consent = true))
  )
$$;

create table if not exists public.review_notifications (
  id uuid primary key default gen_random_uuid(),
  review_id uuid not null references public.reviews(id) on delete cascade,
  channel text not null default 'email',
  recipient text not null default 'tarekhafiz25@gmail.com',
  status text not null default 'queued',
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique(review_id, channel)
);
alter table public.review_notifications enable row level security;
grant select, update, delete on public.review_notifications to authenticated;
drop policy if exists "owner review notifications" on public.review_notifications;
create policy "owner review notifications" on public.review_notifications
  for all to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com')
  with check (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');

create or replace function public.queue_review_notification()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.review_notifications(review_id) values (new.id)
  on conflict (review_id, channel) do nothing;
  return new;
end $$;
drop trigger if exists reviews_queue_notification on public.reviews;
create trigger reviews_queue_notification
after insert on public.reviews
for each row when (new.status = 'pending')
execute function public.queue_review_notification();
