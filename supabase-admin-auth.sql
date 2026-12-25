-- Afrahna owner email login (2026-12-25)
-- Owner: tarekhafiz25@gmail.com. Public anon behavior is unchanged:
-- anon may insert pending reviews and select approved reviews without phone.
-- Authenticated access is restricted by RLS to the exact owner email claim.

alter table public.reviews enable row level security;
alter table public.guest_albums enable row level security;
alter table public.rsvp_dashboards enable row level security;

-- Table privileges are still gated by the owner-only RLS policies below.
grant select, update, delete on public.reviews to authenticated;
grant select, insert, update on public.guest_albums to authenticated;
grant select, insert, update on public.rsvp_dashboards to authenticated;

drop policy if exists "owner select reviews" on public.reviews;
create policy "owner select reviews" on public.reviews
  for select to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');

drop policy if exists "owner update reviews" on public.reviews;
create policy "owner update reviews" on public.reviews
  for update to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com')
  with check (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');

drop policy if exists "owner delete reviews" on public.reviews;
create policy "owner delete reviews" on public.reviews
  for delete to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');

drop policy if exists "owner manage guest albums" on public.guest_albums;
create policy "owner manage guest albums" on public.guest_albums
  for all to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com')
  with check (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');

drop policy if exists "owner manage rsvp dashboards" on public.rsvp_dashboards;
create policy "owner manage rsvp dashboards" on public.rsvp_dashboards
  for all to authenticated
  using (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com')
  with check (lower(coalesce(auth.jwt() ->> 'email', '')) = 'tarekhafiz25@gmail.com');
