-- Afrahna admin fallback email gate (2026-12-25).
-- Before password or magic-link auth, the browser asks this RPC whether the
-- typed email is an active authorized admin. Manager email is never in
-- public code/UI; authorization lives only in afrahna_admins (server-side).
-- Non-authorized emails are rejected immediately, no magic link is sent by
-- the client, and the attempt is logged + owner-notified (throttled).
-- Idempotent. Depends on supabase-roadmap-phase2.sql + admin proposals.
begin;

create or replace function public.afrahna_check_admin_email(
  p_email text, p_purpose text default 'fallback', p_device text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(btrim(coalesce(p_email,'')));
  v_purpose text := case when p_purpose in ('password','magic') then p_purpose else 'fallback' end;
  v_allowed boolean := false;
  v_recent int := 0;
  v_recent_denied int := 0;
begin
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
     or char_length(v_email) > 254 then
    return jsonb_build_object('allowed', false, 'reason', 'invalid_email');
  end if;

  -- Rate limit: max 10 checks per email per 15 minutes.
  select count(*) into v_recent
    from public.afrahna_login_log
   where actor_email = v_email
     and device like 'email_gate:%'
     and created_at > now() - interval '15 minutes';
  if v_recent >= 10 then
    return jsonb_build_object('allowed', false, 'reason', 'rate_limited',
                              'retry_after_seconds', 900);
  end if;

  select exists (
    select 1 from public.afrahna_admins a
     where a.email = v_email and a.is_active
  ) into v_allowed;

  insert into public.afrahna_login_log(actor_email, role, success, device)
  values (v_email,
          case when v_allowed then (select a.role from public.afrahna_admins a
                                     where a.email = v_email and a.is_active)
               else null end,
          false,
          left('email_gate:' || v_purpose || ':' ||
               case when v_allowed then 'allowed' else 'denied' end || ':' ||
               coalesce(p_device,''), 300));

  if not v_allowed then
    -- Owner notification at most once per denied email per hour.
    select count(*) into v_recent_denied
      from public.afrahna_admin_notifications
     where kind = 'login_denied' and ref_code = v_email
       and created_at > now() - interval '1 hour';
    if v_recent_denied = 0 then
      insert into public.afrahna_admin_notifications(kind,title,body,ref_code)
      values ('login_denied','محاولة دخول ببريد غير مصرح',
              'اتكتب بريد غير بريد الإدارة في الدخول الاحتياطي وتم رفضه قبل كلمة السر/رابط الدخول: ' || v_email,
              v_email);
    end if;
    return jsonb_build_object('allowed', false, 'reason', 'not_authorized');
  end if;

  return jsonb_build_object('allowed', true);
end $$;

revoke execute on function public.afrahna_check_admin_email(text,text,text)
  from public, anon, authenticated;
grant execute on function public.afrahna_check_admin_email(text,text,text)
  to anon, authenticated;

commit;
