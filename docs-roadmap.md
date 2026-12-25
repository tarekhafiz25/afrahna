# Afrahna Roadmap — Phase 2 backend (orders before WhatsApp)

Status 2026-12-25: **backend applied and verified** on Supabase project
`sftpjwvxuoptxffsnaez` via `supabase-roadmap-phase2.sql` (idempotent, re-run
safe). **Frontend not touched** — `index.html` / `admin.html` integration is
the next step and needs the owner's go-ahead. No secrets in this doc or the SQL.

The same Supabase project also hosts Hamzat Wasl (`link_*` tables), so every
Phase 2 object carries the `afrahna_` prefix. Nothing existing was altered:
reviews / RSVP / guest-album tables and policies are untouched.

## Why

Today an order exists only if the customer actually sends the WhatsApp
message. Phase 2 saves the order in Supabase **before** opening WhatsApp, so:

- every WhatsApp chat carries an order code (`AFR-YYYYMMDD-XXXXXX`),
- saved-but-never-sent / unpaid orders appear in a follow-up queue,
- payment verification, production and delivery have real statuses,
- admin access is enforced server-side (RLS + RPC role checks), not by
  hiding buttons,
- custom domains have a registry to plan against.

## Data model

| Table | Purpose |
|---|---|
| `afrahna_orders` | One row per order. Filter columns (status, occasion, phone, totals) + `payload` jsonb snapshot of the full invitation form. `client_request_id` = browser idempotency key; `access_token_hash` = sha256 of the one-time customer token. |
| `afrahna_order_events` | Append-only timeline per order (created, whatsapp_opened, payment_*, contacted, assigned, delivered…). |
| `afrahna_admins` | Back-office roles: `owner` > `admin` > `viewer`. Owner email `tarekhafiz25@gmail.com` is seeded and also works as a bootstrap gate with no row. |
| `afrahna_price_book` | Expected prices (wedding 299, other 149, VIP/album/story +99, bundle 498). Used only to flag `price_mismatch`; never blocks an order (owner discounts are legitimate). Re-running the SQL never overwrites edited prices. |
| `afrahna_domains` | Custom-domain intent/state registry (see Domains). A row here never makes a domain live by itself. |
| `afrahna_audit_log` | Trigger-written who-changed-what for orders/admins/domains/price book. Token hashes redacted. |

### Status lifecycle

```
new ──(WhatsApp opened)──▶ awaiting_payment ──▶ payment_submitted
 ▲                                                    │        │
 │                                              verified    rejected ──▶ payment_submitted / awaiting_payment
 │                                                    ▼
 └────────────── cancelled ◀── (most states)    payment_verified ──▶ in_production ──▶ delivered ──▶ completed
                                                                                            ▲          │
                                                                                            └── fix ───┘
```

Transitions are enforced inside `afrahna_admin_set_status`; invalid jumps
raise `invalid_transition:<from>-><to>`. `payment_status`
(unpaid/submitted/verified/rejected/refunded) is kept in sync by the RPCs.
Direct `UPDATE` on orders is revoked for everyone except the DB owner, so
events + audit cannot be bypassed from the browser.

## RPC contract (PostgREST `/rest/v1/rpc/<name>`, anon key)

Customer (anon, no table access at all — verified: anon has no
select/insert on any `afrahna_*` table, execute on exactly these 4):

| RPC | Args | Returns / notes |
|---|---|---|
| `afrahna_submit_order` | `p` jsonb (below) | `{order_code, access_token, status, quoted_total_egp, already_exists}`. Token shown once; storefront keeps it in localStorage. Same `client_request_id` → same order, `already_exists:true`, token **not** re-issued. Max 5 orders/phone/hour. |
| `afrahna_order_mark_whatsapp` | `p_code, p_token` | Call right before opening `wa.me`; `new → awaiting_payment`, stamps `whatsapp_opened_at`. |
| `afrahna_order_submit_payment` | `p_code, p_token, p_method` (`vodafone_cash`/`instapay`/`other`), `p_ref` | Customer says "I paid". Verification stays manual, as today. |
| `afrahna_order_status` | `p_code, p_token` | Minimal status view incl. `invitation_url` once delivered. Wrong token = `order_not_found` (no oracle). |

Submit payload:

```json
{ "client_request_id": "<uuid generated once per checkout>",
  "occasion": "wedding|engagement|birthday|graduation|ijazah|sebo3|other",
  "customer_name": "…", "customer_phone": "01xxxxxxxxx (or +20…)",
  "customer_email": "optional",
  "addons": [{"code": "vip|guest_album|story_video|bundle_all", "label": "…", "price": 99}],
  "quoted_total_egp": 498, "discount_code": "optional", "source": "storefront",
  "data": { "…full invitation form snapshot…" } }
```

Admin (authenticated Supabase Auth user + role check inside every function;
a signed-in non-admin gets `42501 forbidden` — verified):

`afrahna_admin_list_orders(status?, search?, limit?, offset?)` ·
`afrahna_admin_order_detail(id)` (order + events, no token hash) ·
`afrahna_admin_set_status(id, status, note?, slug?, url?)` ·
`afrahna_admin_verify_payment(id, approved, note?)` ·
`afrahna_admin_followups(min_age_hours=2, cooldown_hours=24)` — incomplete
orders oldest-first, skipping recently-contacted ·
`afrahna_admin_mark_contacted(id, note?, followup_due_at?)` ·
`afrahna_admin_assign(id, admin_email)` · `afrahna_admin_stats()`.
Viewer = read-only; admin = operate; owner = also manages `afrahna_admins`
and reads the audit log. RLS mirrors this for direct table reads.

## Custom domains

Two different things, don't mix them:

1. **Platform domain** (e.g. `afra7na.com`, checked 2026-12-19 at
   11.81 USD/year, **not purchased**): point the storefront at it.
   GitHub Pages supports one custom domain per repo (CNAME + enforce HTTPS);
   Cloudflare Pages / Netlify are easier if subdomains are wanted later.
2. **Per-client domain/subdomain** (e.g. `mahmoud-dina.afra7na.com` or the
   client's own domain): needs wildcard DNS + wildcard TLS at the host —
   GitHub Pages does **not** do wildcard subdomains. Cloudflare Pages or a
   small Cloudflare Worker in front of the static files does.

`afrahna_domains` records hostname, kind (platform/client/subdomain), target
invitation slug, DNS records to create, verification TXT token, and
pending_dns → verifying → active/failed state. The actual DNS/TLS work stays
at the registrar/host; an admin (or a future checker job) flips the status.
Note: a Supabase "custom domain" is a separate paid add-on that only
rebrands the API/Auth URL — not needed for invitations.

Recommended order: buy platform domain → move storefront DNS → only then
sell client subdomains (Worker routing slug → invitation file).

## Keys / accounts needed

| Item | State | Needed for |
|---|---|---|
| Supabase project `sftpjwvxuoptxffsnaez` + anon key | ✅ exists, public by design, RLS-limited | All RPCs above |
| Supabase Auth owner user (`tarekhafiz25@gmail.com`) | ✅ exists (email gate already live for reviews) | Admin RPCs/RLS. Add staff by inserting into `afrahna_admins` + creating their Auth user |
| Supabase **service_role** key | Exists server-side; **never** put in browser/repo | Only future Edge Functions/cron |
| Supabase Management API token (connector) | ✅ registered; owner still to delete the old full-access setup token | Applying SQL like this file |
| Domain registrar account + payment card | ❌ not bought (`afra7na.com` undecided) | Platform domain, then client domains |
| Cloudflare account (free) | ❌ optional | Wildcard subdomains/TLS, Turnstile bot check |
| Turnstile/hCaptcha keys | ❌ optional, recommended before ads | Bot defence on `afrahna_submit_order` (today: phone rate limit + validation only) |
| WhatsApp Business API | ❌ not present | Only if automatic sending/reminders are ever wanted; Phase 2 keeps manual wa.me |
| SMTP for Supabase Auth emails | Default Supabase mailer (rate-limited) | Staff invites/password resets at scale |
| pg_cron / Edge Function | ❌ optional | Daily follow-up digest to owner instead of opening admin |

## Frontend integration checklist (NOT done — next step)

1. Storefront checkout: generate `client_request_id` once, call
   `afrahna_submit_order`, keep `{order_code, access_token}` in localStorage,
   put the order code in the WhatsApp message text, call
   `afrahna_order_mark_whatsapp` before opening `wa.me`.
   If Supabase is unreachable, fall back to today's WhatsApp-only flow —
   never block a paying customer on the backend.
2. Optional customer status page using `afrahna_order_status` +
   `afrahna_order_submit_payment` ("أنا دفعت" + reference).
3. Admin: orders tab (list/detail/status/payment verify), follow-up queue
   with wa.me links + `afrahna_admin_mark_contacted`, stats header,
   domains registry screen, admins roster (owner only).
4. QA at phone width with Arabic data before calling it live; verify one
   real order end-to-end (save → WhatsApp → payment → verified → delivered).

## Operations / safety notes

- Re-apply: run the whole SQL file again (Management API or SQL editor);
  it is transactional and idempotent. Verified 2026-12-25: applied 3×,
  policies/grants inspected, full customer flow smoke-tested
  (submit → duplicate-submit → whatsapp → payment) and test rows deleted,
  admin RPCs verified forbidden without owner JWT and working with it.
- Free-tier Supabase pauses after ~1 week idle; resume from dashboard,
  data unchanged. The storefront fallback (item 1) covers outages.
- Customer PII lives in `afrahna_orders.payload` + phone/name columns.
  Anon cannot read it; viewer role can — grant viewer sparingly.
  Retention/deletion policy for old orders is an owner decision, not set here.
- Rollback: drop the `afrahna_*` tables/functions (nothing pre-existing
  depends on them). Export orders first if any real ones exist.
