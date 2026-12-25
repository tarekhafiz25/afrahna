/* Afrahna Roadmap Phase 3+4 helpers (2026-12-25). NEW file, not yet wired
 * into index/admin/template. Pure helpers + thin Supabase RPC wrappers.
 * No keys/secrets here: pass a configured supabase client (anon key only
 * in browser; owner calls need the owner's authenticated session). */
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.AfrahnaRoadmap = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  /* ---------- markets: Gulf + Egypt currencies / dialect / payments ---- */
  var MARKETS = {
    EG: { currency: "EGP", minorUnits: 2, locale: "ar-EG", dialect: "مصري", timezone: "Africa/Cairo",
          payments: [ { id: "vodafone_cash", label: "فودافون كاش", kind: "manual", enabled: true },
                      { id: "instapay", label: "إنستاباي", kind: "manual", enabled: true } ],
          greetings: { welcome: "أهلًا بيكم", congrats: "ألف مبروك" } },
    SA: { currency: "SAR", minorUnits: 2, locale: "ar-SA", dialect: "سعودي", timezone: "Asia/Riyadh",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "mada", label: "مدى", kind: "gateway", enabled: false },
                      { id: "stc_pay", label: "STC Pay", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } },
    AE: { currency: "AED", minorUnits: 2, locale: "ar-AE", dialect: "إماراتي", timezone: "Asia/Dubai",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "card", label: "بطاقة", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } },
    KW: { currency: "KWD", minorUnits: 3, locale: "ar-KW", dialect: "كويتي", timezone: "Asia/Kuwait",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "knet", label: "KNET", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } },
    QA: { currency: "QAR", minorUnits: 2, locale: "ar-QA", dialect: "قطري", timezone: "Asia/Qatar",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "card", label: "بطاقة", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } },
    BH: { currency: "BHD", minorUnits: 3, locale: "ar-BH", dialect: "بحريني", timezone: "Asia/Bahrain",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "benefit", label: "BenefitPay", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } },
    OM: { currency: "OMR", minorUnits: 3, locale: "ar-OM", dialect: "عُماني", timezone: "Asia/Muscat",
          payments: [ { id: "bank_transfer", label: "تحويل بنكي", kind: "manual", enabled: false },
                      { id: "card", label: "بطاقة", kind: "gateway", enabled: false } ],
          greetings: { welcome: "حياكم الله", congrats: "ألف مبروك" } }
  };
  var MINOR = { EGP: 2, SAR: 2, AED: 2, QAR: 2, USD: 2, KWD: 3, BHD: 3, OMR: 3 };

  function roundMoney(amount, currency) {
    var f = Math.pow(10, MINOR[currency] != null ? MINOR[currency] : 2);
    return Math.round(Number(amount || 0) * f) / f;
  }
  function formatMoney(amount, currency, locale) {
    var m = Object.keys(MARKETS).map(function (k) { return MARKETS[k]; })
      .filter(function (x) { return x.currency === currency; })[0];
    try {
      return new Intl.NumberFormat(locale || (m && m.locale) || "ar-EG",
        { style: "currency", currency: currency }).format(Number(amount || 0));
    } catch (e) { return roundMoney(amount, currency) + " " + currency; }
  }
  /* No FX rates are invented: caller must supply a dated rate. */
  function convert(amount, from, to, rate) {
    if (!(rate > 0)) throw new Error("fx_rate_required");
    return roundMoney(Number(amount || 0) * rate, to);
  }
  function enabledPayments(country) {
    var m = MARKETS[String(country || "").toUpperCase()];
    return m ? m.payments.filter(function (p) { return p.enabled; }) : [];
  }

  /* ---------- pricing defaults (owner-editable, 2026-12-25) ----------- */
  /* DEFAULTS ONLY for the new/undecided items below — the owner can change
   * every value here (keep supabase-pricing-defaults.sql in sync; the SQL
   * config table is authoritative once applied). Settled live prices are
   * NOT in this object and must not change via it: wedding 349, other
   * occasions 199, VIP +149, guest album +149, bundle 548 (was 645), bride
   * version +149, couple photo +99, extra edit +99, short link +149,
   * reminder +99, story video +149. See docs-pricing-defaults.md. */
  var PRICING_DEFAULTS = {
    currency: "EGP",
    ownerEditable: true,
    /* New occasions: default price ready, still inactive until the owner
     * activates them (template + activation are separate steps). */
    newOccasionPricesEGP: { shop_opening: 299, iftar: 249, conference: 449 },
    /* Memories retention after the free window: 12 months, or one-time
     * for the lifetime of the platform. */
    retentionEGP: { retention_paid: 149, retentionMonths: 12, lifetime: 299 },
    /* Referral: buyer discount + referrer cash, each % of the order,
     * each capped per order; cash paid out from the threshold, monthly,
     * after delivery. One acquisition channel per order (referral XOR
     * partner commission XOR reseller) — never stacked. */
    referral: { buyerDiscountPercent: 10, buyerDiscountCapEGP: 50,
                referrerCashPercentOfNet: 10, referrerCashCapEGP: 50,
                payoutThresholdEGP: 100 },
    /* Partner commission on net collected (after discount), capped per
     * order, paid monthly from the threshold. Retention renewals excluded. */
    commission: { hallPercent: 15, photographerPercent: 10, plannerPercent: 15,
                  otherPercent: 10, capPerOrderEGP: 75, payoutThresholdEGP: 200 },
    /* Reseller wholesale: % off retail (base + addons), prepaid
     * (credit limit stays 0), advertised price at most 10% under retail.
     * Volume rebate: extra % credited the next month at/above the monthly
     * paid-order threshold (not an upfront discount). */
    reseller: { wholesaleDiscountPercent: 30, creditLimitEGP: 0,
                maxAdvertisedDiscountPercent: 10,
                volumeRebatePercent: 5, volumeRebateMonthlyOrders: 20 }
  };

  /* ---------- occasions incl. new shop_opening / iftar / conference --- */
  /* New ones carry their default price but stay active:false until the
   * owner activates them; af_list_occasions returns active rows only. */
  var OCCASIONS = {
    wedding:      { labelAr: "زفاف", couple: true,  priceEGP: 349, active: true,  fields: ["groom", "bride", "date", "venue"] },
    engagement:   { labelAr: "خطوبة / كتب كتاب", couple: true, priceEGP: 199, active: true, fields: ["groom", "bride", "date", "venue"] },
    graduation:   { labelAr: "تخرج", couple: false, priceEGP: 199, active: true,  fields: ["name", "degree", "date", "venue"] },
    ijazah:       { labelAr: "إجازة قرآن", couple: false, priceEGP: 199, active: true, fields: ["name", "sheikh", "date", "venue"] },
    sebo3:        { labelAr: "سبوع", couple: false, priceEGP: 199, active: true,  fields: ["baby", "parents", "date", "venue"] },
    birthday:     { labelAr: "عيد ميلاد", couple: false, priceEGP: 199, active: true, fields: ["name", "age", "date", "venue"] },
    shop_opening: { labelAr: "افتتاح محل", couple: false, priceEGP: 299, active: false, fields: ["shop_name", "owner", "date", "address", "map_url", "offer"] },
    iftar:        { labelAr: "إفطار رمضاني", couple: false, priceEGP: 249, active: false, fields: ["host", "date", "venue", "guests_note"] },
    conference:   { labelAr: "مؤتمر / فعالية", couple: false, priceEGP: 449, active: false, fields: ["title", "organizer", "date", "venue", "agenda", "speakers"] }
  };

  /* ---------- guest named link / seats / QR door check-in ------------- */
  function randomToken(bytes) {
    var n = bytes || 24, arr = new Uint8Array(n);
    if (typeof crypto !== "undefined" && crypto.getRandomValues) crypto.getRandomValues(arr);
    else for (var i = 0; i < n; i++) arr[i] = Math.floor(Math.random() * 256);
    return Array.prototype.map.call(arr, function (b) {
      return ("0" + b.toString(16)).slice(-2);
    }).join("");
  }
  /* Store ONLY sha256(token) in af_guest_invites.token_hash (owner side). */
  function sha256Hex(text) {
    if (typeof crypto !== "undefined" && crypto.subtle) {
      return crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))
        .then(function (buf) {
          return Array.prototype.map.call(new Uint8Array(buf), function (b) {
            return ("0" + b.toString(16)).slice(-2);
          }).join("");
        });
    }
    return Promise.reject(new Error("webcrypto_unavailable"));
  }
  function guestLink(baseUrl, slug, token) {
    return String(baseUrl).replace(/\/?$/, "/") + encodeURIComponent(slug) +
      "/?g=" + encodeURIComponent(token);
  }
  /* QR payload scanned at the door; contains no door secret. */
  function checkinQrPayload(slug, token) {
    return "afrahna-checkin:v1:" + slug + ":" + token;
  }
  function parseCheckinQr(text) {
    var m = /^afrahna-checkin:v1:([a-z0-9][a-z0-9-]{1,90}):([A-Za-z0-9_-]{16,})$/
      .exec(String(text || "").trim());
    return m ? { slug: m[1], token: m[2] } : null;
  }
  function validateNamedRsvp(seatsAllowed, attending, companions) {
    if (!attending) return { ok: true, companions: 0 };
    var c = Math.max(0, Math.floor(Number(companions) || 0));
    if (c > seatsAllowed - 1)
      return { ok: false, error: "seats_exceeded", maxCompanions: seatsAllowed - 1 };
    return { ok: true, companions: c };
  }

  /* ---------- optional noqoot (نقوط) InstaPay ------------------------- */
  function validateNoqoot(cfg) {
    cfg = cfg || {};
    if (!cfg.enabled) return { ok: true, show: false };
    var handleOk = /^[A-Za-z0-9._-]{2,60}@instapay$/.test(cfg.instapayHandle || "");
    var urlOk = /^https:\/\/ipn\.eg\/[A-Za-z0-9/._~%+-]+$/.test(cfg.instapayUrl || "");
    if (!handleOk && !urlOk) return { ok: false, show: false, error: "noqoot_link_required" };
    return { ok: true, show: true, label: cfg.label || "النقوط — هدية للعروسين",
             handle: handleOk ? cfg.instapayHandle : null,
             url: urlOk ? cfg.instapayUrl : null };
  }

  /* ---------- Save the Date card data + calendar ---------------------- */
  function saveTheDateCard(d) {
    d = d || {};
    if (!d.title || !d.eventDate) throw new Error("save_the_date_title_date_required");
    return { slug: d.slug || null, title: d.title, names: d.names || null,
             eventDate: d.eventDate, eventTime: d.eventTime || null,
             timezone: d.timezone || "Africa/Cairo", venue: d.venue || null,
             city: d.city || null, photoUrl: d.photoUrl || null,
             message: d.message || null, locale: d.locale || "ar-EG",
             invitationSlug: d.invitationSlug || null };
  }
  function icsForSaveTheDate(d) {
    var c = saveTheDateCard(d);
    var dt = String(c.eventDate).replace(/-/g, "") +
      (c.eventTime ? "T" + String(c.eventTime).replace(/:/g, "").slice(0, 6) : "");
    return ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Afrahna//SaveTheDate//AR",
      "BEGIN:VEVENT", "UID:" + (c.slug || "save-the-date") + "@afrahna",
      "DTSTART" + (c.eventTime ? ";TZID=" + c.timezone : ";VALUE=DATE") + ":" + dt,
      "SUMMARY:" + c.title, c.venue ? "LOCATION:" + c.venue : null,
      c.message ? "DESCRIPTION:" + String(c.message).replace(/\n/g, "\\n") : null,
      "END:VEVENT", "END:VCALENDAR"].filter(Boolean).join("\r\n");
  }

  /* ---------- thank-you / memories retention fee ---------------------- */
  /* Default tiers from PRICING_DEFAULTS (owner-editable). A caller may
   * override per plan; passing an explicit null for a plan still means
   * "not offered" and returns retention_fee_not_set_by_owner. */
  function retentionQuote(plan, tiers, currency) {
    tiers = tiers || {};
    if (plan === "free_window") return { plan: plan, fee: 0, currency: currency || "EGP" };
    var fee = Object.prototype.hasOwnProperty.call(tiers, plan)
      ? tiers[plan] : PRICING_DEFAULTS.retentionEGP[plan];
    if (fee == null) return { plan: plan, fee: null, currency: currency || "EGP",
                              error: "retention_fee_not_set_by_owner" };
    return { plan: plan, fee: roundMoney(fee, currency || "EGP"), currency: currency || "EGP",
             months: plan === "retention_paid" ? PRICING_DEFAULTS.retentionEGP.retentionMonths : null };
  }

  /* ---------- referral / commission / reseller math (mirrors SQL) ---- */
  function referralDiscount(subtotal, code, currency) {
    var d = Math.min(Number(subtotal || 0),
      roundMoney(Number(subtotal || 0) * (Number(code.discountPercent) || 0) / 100, currency) +
      (Number(code.discountAmount) || 0));
    return { discount: roundMoney(d, currency),
             totalAfter: roundMoney(Number(subtotal || 0) - d, currency),
             cashRewardDue: roundMoney(code.cashRewardAmount || 0, currency) };
  }
  function commissionAmount(base, partner, currency) {
    return roundMoney(Number(base || 0) * (Number(partner.commissionPercent) || 0) / 100 +
      (Number(partner.commissionFixed) || 0), currency || partner.currency || "EGP");
  }
  function wholesaleAmount(retail, occasion, reseller, currency) {
    var fixed = reseller.wholesalePrices && reseller.wholesalePrices[occasion];
    if (fixed != null) return roundMoney(fixed, currency || reseller.currency || "EGP");
    return roundMoney(Number(retail || 0) *
      (1 - (Number(reseller.wholesalePercent) || 0) / 100),
      currency || reseller.currency || "EGP");
  }

  /* Default-rate quotes (owner-editable via PRICING_DEFAULTS; per-code /
   * per-partner / per-reseller negotiated rates still win when supplied
   * through referralDiscount / commissionAmount / wholesaleAmount above).
   * Caps keep total acquisition cost bounded on large orders. */
  function referralQuote(subtotal, currency) {
    var d = PRICING_DEFAULTS.referral, sub = Number(subtotal || 0);
    var discount = Math.min(d.buyerDiscountCapEGP,
      roundMoney(sub * d.buyerDiscountPercent / 100, currency));
    var net = roundMoney(sub - discount, currency);
    var cash = Math.min(d.referrerCashCapEGP,
      roundMoney(net * d.referrerCashPercentOfNet / 100, currency));
    return { discount: roundMoney(discount, currency), totalAfter: net,
             cashRewardDue: roundMoney(cash, currency),
             payoutThresholdEGP: d.payoutThresholdEGP };
  }
  function commissionQuote(netCollected, partnerType, currency) {
    var d = PRICING_DEFAULTS.commission;
    var pct = { hall: d.hallPercent, photographer: d.photographerPercent,
                planner: d.plannerPercent, other: d.otherPercent }[partnerType];
    if (pct == null) pct = d.otherPercent;
    return { percent: pct,
             commissionAmount: roundMoney(Math.min(d.capPerOrderEGP,
               Number(netCollected || 0) * pct / 100), currency),
             payoutThresholdEGP: d.payoutThresholdEGP };
  }
  function wholesaleQuote(retail, monthlyPaidOrders, currency) {
    var d = PRICING_DEFAULTS.reseller;
    var rebate = Number(monthlyPaidOrders || 0) >= d.volumeRebateMonthlyOrders
      ? d.volumeRebatePercent : 0;
    return { wholesaleDiscountPercent: d.wholesaleDiscountPercent,
             wholesaleAmount: roundMoney(Number(retail || 0) *
               (1 - d.wholesaleDiscountPercent / 100), currency),
             volumeRebatePercentNextMonth: rebate,
             effectiveDiscountPercent: d.wholesaleDiscountPercent + rebate,
             creditLimitEGP: d.creditLimitEGP,
             maxAdvertisedDiscountPercent: d.maxAdvertisedDiscountPercent };
  }

  /* ---------- auto payment / delivery state machine ------------------- */
  var TRANSITIONS = {
    draft: ["pending_payment", "cancelled"],
    pending_payment: ["paid", "payment_failed", "cancelled"],
    payment_failed: ["pending_payment", "cancelled"],
    paid: ["generating", "refunded"],
    generating: ["delivered", "paid"],
    delivered: ["refunded"],
    cancelled: [], refunded: []
  };
  function canTransition(from, to) {
    return (TRANSITIONS[from] || []).indexOf(to) !== -1;
  }
  /* Flags only — never pass/store actual gateway keys in browser or DB. */
  function autoPaymentReady(flags) {
    flags = flags || {};
    return !!(flags.autoPaymentEnabled && flags.gatewayProvider &&
      flags.gatewaySecretKeyPresent && flags.gatewayWebhookSecretPresent);
  }

  /* ---------- Supabase RPC wrappers (client injected) ----------------- */
  function rpc(client, fn, args) {
    return client.rpc(fn, args).then(function (r) {
      if (r.error) throw r.error;
      return r.data;
    });
  }
  function api(client) {
    return {
      getGuestInvite: function (slug, token) {
        return rpc(client, "af_get_guest_invite", { p_slug: slug, p_token: token }); },
      submitNamedRsvp: function (slug, token, attending, companions) {
        return rpc(client, "af_submit_named_rsvp", { p_slug: slug, p_token: token,
          p_attending: !!attending, p_companions: companions || 0 }); },
      doorCheckin: function (slug, token, doorSecret, by) {
        return rpc(client, "af_door_checkin", { p_slug: slug, p_token: token,
          p_door_secret: doorSecret, p_by: by || null }); },
      publicEventExtras: function (slug) {
        return rpc(client, "af_get_public_event_extras", { p_slug: slug }); },
      getSaveTheDate: function (slug) {
        return rpc(client, "af_get_save_the_date", { p_slug: slug }); },
      validateReferral: function (code, subtotal, currency) {
        return rpc(client, "af_validate_referral", { p_code: code,
          p_subtotal: subtotal, p_currency: currency || "EGP" }); },
      redeemReferral: function (code, orderRef, subtotal, currency) { /* owner session */
        return rpc(client, "af_redeem_referral", { p_code: code, p_order_ref: orderRef,
          p_subtotal: subtotal, p_currency: currency || "EGP" }); },
      recordCommission: function (partnerId, orderRef, base) { /* owner session */
        return rpc(client, "af_record_commission", { p_partner: partnerId,
          p_order_ref: orderRef, p_base: base }); },
      marketConfig: function (country) {
        return rpc(client, "af_get_market_config", { p_country: country }); },
      listOccasions: function () { return rpc(client, "af_list_occasions", {}); },
      orderStatus: function (orderRef, token) {
        return rpc(client, "af_get_order_status", { p_order_ref: orderRef, p_token: token }); },
      transitionOrder: function (orderRef, to, opts) { /* owner session */
        opts = opts || {};
        return rpc(client, "af_transition_order", { p_order_ref: orderRef, p_to: to,
          p_actor: opts.actor || "owner",
          p_gateway_txn_id: opts.gatewayTxnId || null,
          p_delivery_url: opts.deliveryUrl || null }); }
    };
  }

  return { MARKETS: MARKETS, OCCASIONS: OCCASIONS, TRANSITIONS: TRANSITIONS,
    PRICING_DEFAULTS: PRICING_DEFAULTS,
    referralQuote: referralQuote, commissionQuote: commissionQuote,
    wholesaleQuote: wholesaleQuote,
    roundMoney: roundMoney, formatMoney: formatMoney, convert: convert,
    enabledPayments: enabledPayments, randomToken: randomToken,
    sha256Hex: sha256Hex, guestLink: guestLink,
    checkinQrPayload: checkinQrPayload, parseCheckinQr: parseCheckinQr,
    validateNamedRsvp: validateNamedRsvp, validateNoqoot: validateNoqoot,
    saveTheDateCard: saveTheDateCard, icsForSaveTheDate: icsForSaveTheDate,
    retentionQuote: retentionQuote, referralDiscount: referralDiscount,
    commissionAmount: commissionAmount, wholesaleAmount: wholesaleAmount,
    canTransition: canTransition, autoPaymentReady: autoPaymentReady, api: api };
});
