-- Afrahna guest photo album (2026-12-22)
-- Privacy model: album listing/moderation require the groom's random secret
-- (only its SHA-256 hash is stored). A single photo is reachable only via its
-- unguessable UUID storage path (the WhatsApp link the guest sends).
-- Uploads are accepted only while the album is open; photos start 'pending'
-- and are never published anywhere automatically.
create extension if not exists pgcrypto;

create table if not exists public.guest_albums (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,80}$'),
  secret_hash text not null check (secret_hash ~ '^[0-9a-f]{64}$'),
  close_after timestamptz not null,
  max_photos int not null default 500 check (max_photos between 1 and 5000),
  created_at timestamptz not null default now()
);
create table if not exists public.guest_photos (
  id uuid primary key default gen_random_uuid(),
  album_id uuid not null references public.guest_albums(id) on delete cascade,
  storage_path text not null unique,
  guest_name text not null default '' check (char_length(guest_name) <= 80),
  message text not null default '' check (char_length(message) <= 500),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  size_bytes bigint not null default 0 check (size_bytes between 0 and 5242880),
  created_at timestamptz not null default now()
);
create index if not exists guest_photos_album_idx on public.guest_photos(album_id, created_at desc);

alter table public.guest_albums enable row level security;
alter table public.guest_photos enable row level security;
-- No direct anon table access at all: everything goes through RPCs below.
revoke all on public.guest_albums, public.guest_photos from anon, authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('guest-photos','guest-photos', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=false, file_size_limit=5242880,
  allowed_mime_types=array['image/jpeg','image/png','image/webp'];


create or replace function public.guest_album_open(p_slug text)
returns boolean language sql security definer set search_path = public stable as $$
  select exists(select 1 from public.guest_albums where slug=p_slug and close_after>now())
$$;
create or replace function public.guest_photo_readable(p_path text)
returns boolean language sql security definer set search_path = public stable as $$
  select exists(select 1 from public.guest_photos p join public.guest_albums a on a.id=p.album_id
                where p.storage_path=p_path and p.status<>'rejected' and a.close_after>now())
$$;
revoke all on function public.guest_album_open(text) from public;
revoke all on function public.guest_photo_readable(text) from public;
grant execute on function public.guest_album_open(text) to anon;
grant execute on function public.guest_photo_readable(text) to anon;

-- Storage: anon may upload only into an open album folder, and may read only
-- a registered, non-rejected photo of an open album (by unguessable path).
drop policy if exists guest_photos_insert on storage.objects;
create policy guest_photos_insert on storage.objects for insert to anon
with check (
  bucket_id = 'guest-photos'
  and public.guest_album_open(split_part(name, '/', 1))
);
drop policy if exists guest_photos_select on storage.objects;
create policy guest_photos_select on storage.objects for select to anon
using (
  bucket_id = 'guest-photos'
  and public.guest_photo_readable(name)
);

create or replace function public.register_guest_photo(
  p_slug text, p_path text, p_guest_name text default '', p_message text default '', p_size bigint default 0)
returns uuid language plpgsql security definer set search_path = public as $$
declare a public.guest_albums; n int; new_id uuid;
begin
  select * into a from public.guest_albums where slug = p_slug;
  if not found or a.close_after <= now() then raise exception 'album_closed'; end if;
  if p_path !~ ('^' || p_slug || '/[0-9a-f-]{36}\.(jpg|png|webp)$') then raise exception 'bad_path'; end if;
  select count(*) into n from public.guest_photos where album_id = a.id and status <> 'rejected';
  if n >= a.max_photos then raise exception 'album_full'; end if;
  insert into public.guest_photos(album_id, storage_path, guest_name, message, size_bytes)
  values (a.id, p_path, left(coalesce(p_guest_name,''),80), left(coalesce(p_message,''),500),
          least(greatest(coalesce(p_size,0),0),5242880))
  returning id into new_id;
  return new_id;
end $$;

create or replace function public.guest_album_info(p_slug text)
returns table(close_after timestamptz, is_open boolean)
language sql security definer set search_path = public as $$
  select close_after, close_after > now() from public.guest_albums where slug = p_slug
$$;

create or replace function public.list_guest_photos(p_slug text, p_secret text)
returns table(id uuid, storage_path text, guest_name text, message text, status text, created_at timestamptz, close_after timestamptz)
language plpgsql security definer set search_path = public as $$
declare a public.guest_albums;
begin
  select * into a from public.guest_albums where slug = p_slug;
  if not found or a.secret_hash <> encode(extensions.digest(coalesce(p_secret,''),'sha256'),'hex') then
    raise exception 'bad_secret';
  end if;
  return query select p.id, p.storage_path, p.guest_name, p.message, p.status, p.created_at, a.close_after
    from public.guest_photos p where p.album_id = a.id and p.status <> 'rejected'
    order by p.created_at desc;
end $$;

create or replace function public.moderate_guest_photo(p_slug text, p_secret text, p_photo uuid, p_status text)
returns boolean language plpgsql security definer set search_path = public as $$
declare a public.guest_albums;
begin
  if p_status not in ('approved','rejected','pending') then raise exception 'bad_status'; end if;
  select * into a from public.guest_albums where slug = p_slug;
  if not found or a.secret_hash <> encode(extensions.digest(coalesce(p_secret,''),'sha256'),'hex') then
    raise exception 'bad_secret';
  end if;
  update public.guest_photos set status = p_status where id = p_photo and album_id = a.id;
  return found;
end $$;

revoke all on function public.register_guest_photo(text,text,text,text,bigint) from public;
revoke all on function public.guest_album_info(text) from public;
revoke all on function public.list_guest_photos(text,text) from public;
revoke all on function public.moderate_guest_photo(text,text,uuid,text) from public;
grant execute on function public.register_guest_photo(text,text,text,text,bigint) to anon;
grant execute on function public.guest_album_info(text) to anon;
grant execute on function public.list_guest_photos(text,text) to anon;
grant execute on function public.moderate_guest_photo(text,text,uuid,text) to anon;
