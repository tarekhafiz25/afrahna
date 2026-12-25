# Afrahna Roadmap Phase 3+4 — feasible models/code (2026-12-25)

New files only. **Not integrated** into `index.html` / `admin.html` / `template/`
(integration is a later, separately approved step).

| File | What |
|---|---|
| `supabase-roadmap-phase34.sql` | Idempotent tables + RPCs + RLS (see below) |
| `roadmap-features.js` | UMD pure helpers + Supabase RPC wrappers (`AfrahnaRoadmap` / `require()`) |
| `docs-roadmap-phase34.md` | This file |

## Implemented (model + RPC + JS helper)

1. **Guest named link / seats** — `af_event_access` (per invitation version) +
   `af_guest_invites` (name, `token_hash` only, `seats_allowed`, `table_no`, `side`).
   RPCs `af_get_guest_invite`, `af_submit_named_rsvp` (companions ≤ seats−1, else
   `seats_exceeded`). JS: `randomToken`, `sha256Hex`, `guestLink`, `validateNamedRsvp`.
2. **RSVP QR door check-in, once** — `af_door_checkin(slug, token, door_secret, by)`:
   atomic `checked_in_at` set only where null; repeat scan returns
   `already_checked_in` + original time. Window via `checkin_opens/closes_at`.
   JS: `checkinQrPayload` / `parseCheckinQr` (`afrahna-checkin:v1:<slug>:<token>`,
   no door secret in QR). Door secret stored as SHA-256 hash only.
3. **Optional noqoot (نقوط) InstaPay** — fields on `af_event_access`, off by default,
   check constraint requires the couple's own handle (`x@instapay`) or `https://ipn.eg/…`
   URL when enabled; never defaults to owner payment details.
   RPC `af_get_public_event_extras` returns it only when enabled. JS `validateNoqoot`.
4. **Save the Date** — `af_save_the_dates` (title/names/date/time/timezone/venue/city/
   photo/message/locale/link to full invitation), public RPC `af_get_save_the_date`
   only when `published`. JS `saveTheDateCard`, `icsForSaveTheDate` (calendar file).
5. **Thank-you / memories retention fee fields** — `thank_you_*`, `memories_plan`
   (`free_window|retention_paid|lifetime`), `memories_retention_until`,
   `retention_fee_amount/currency/status`. JS `retentionQuote` — fee is
   owner-supplied; unset returns `retention_fee_not_set_by_owner` (no invented price).
6. **Referral discount/cash** — `af_referral_codes` (% and/or fixed discount +
   cash reward, currency, max uses, expiry) + `af_referral_redemptions`
   (unique `order_ref`). Public `af_validate_referral`; owner-only idempotent
   `af_redeem_referral` (anon cannot burn codes or mint rewards).
7. **Hall/photographer commissions** — `af_partners` (`hall|photographer|planner|other`,
   % + fixed, payout method/label) + `af_commission_ledger`
   (unique partner+order, `pending→approved→paid/void`).
   Owner-only `af_record_commission`, idempotent per order.
8. **Reseller wholesale** — `af_resellers` (wholesale % and/or per-occasion
   `wholesale_prices` JSON, credit limit, balance) + `af_reseller_orders`.
   JS `wholesaleAmount`. Prices unset until owner decides.
9. **New occasions** — `af_occasion_catalog` seeded with live 6 (wedding 299,
   others 149 EGP, mirroring live site) + `shop_opening` افتتاح محل,
   `iftar` إفطار رمضاني, `conference` مؤتمر, each with its field list.
   New three are `active=false`, `price_egp=null` pending template + owner price.
   Public RPC `af_list_occasions` returns active only. JS `OCCASIONS`.
10. **Gulf currencies/payment/dialect** — `af_market_configs` EG/SA/AE/KW/QA/BH/OM:
    currency, minor units (KWD/BHD/OMR = 3), locale, dialect, timezone, payment
    methods, greetings. Only EG is `active` (Vodafone Cash + InstaPay manual, as
    live); Gulf methods (mada/STC Pay/KNET/BenefitPay/card/bank) seeded
    `enabled=false`. RPC `af_get_market_config` (active only).
    JS `MARKETS`, `formatMoney`, `enabledPayments`, `convert` (requires a
    caller-supplied dated FX rate — no rates invented).
11. **Auto payment/delivery state machine** — `af_feature_flags` (singleton,
    `auto_payment_enabled`/`auto_delivery_enabled` default **off**; DB check
    forbids enabling auto-payment without provider + key-present flags) +
    `af_payment_orders` + `af_order_events` audit.
    States: `draft→pending_payment→paid→generating→delivered`, plus
    `payment_failed/cancelled/refunded`; illegal jumps raise `bad_transition`.
    Owner-only `af_transition_order`; customer `af_get_order_status(order_ref, token)`
    reveals `delivery_url` only when delivered. JS `TRANSITIONS`, `canTransition`,
    `autoPaymentReady`.

## Security / RLS

- RLS enabled on all 14 new tables; `anon`/`authenticated` table access revoked.
- Owner access: `authenticated` + policy `af_is_owner()` (exact owner email,
  same pattern as `supabase-admin-auth.sql`).
- Public access only via the 9 anon RPCs above, each gated by a hashed secret
  token, a published/active flag, or returning public catalog/config only.
- **No gateway keys/secrets stored anywhere** — only boolean
  `gateway_*_key_present` flags. Real keys must live in Edge Function secrets.

## External blockers (not code)

- **Payment gateway account + keys** (Paymob/Fawry/Stripe/Moyasar/Tap…): business
  registration, KYC, live secret + webhook secret → then an Edge Function webhook
  (service role) verifies signatures and calls the transition logic; until then
  auto-payment stays off and manual Vodafone Cash/InstaPay verification remains.
- **Gulf payment methods**: local entity/bank or gateway coverage per country
  (mada, KNET, BenefitPay…); manual bank transfer needs owner accounts per market.
- **Owner decisions**: prices for shop_opening/iftar/conference + their templates,
  retention fee amounts, referral/commission/wholesale rates, Gulf price lists
  (per-currency, not auto-converted), FX source if conversion is ever shown.
- **Integration**: admin UI to create guest invites/partners/codes, template UI for
  named greeting/noqoot/thank-you/Save-the-Date, door scanner page (camera QR),
  WhatsApp sending of named links (manual wa.me or WhatsApp Business API).
- **Legal/tax**: referral cash, commissions, reseller credit, retention fees and
  Gulf sales need owner/legal review before charging.

## Verify

```bash
node --check roadmap-features.js
node -e "const R=require('./roadmap-features.js'); console.log(R.canTransition('paid','delivered'), R.validateNamedRsvp(2,true,2), R.formatMoney(1.5,'KWD'))"
# SQL: apply via Supabase Management API, then check RLS:
#   select tablename, rowsecurity from pg_tables where tablename like 'af_%';
#   select grantee, table_name, privilege_type from information_schema.role_table_grants
#     where table_name like 'af_%' and grantee in ('anon','authenticated');
```
