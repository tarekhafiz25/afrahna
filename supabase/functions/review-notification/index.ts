// Sends queued Afrahna review notifications by email via Resend.
// Required secrets: RESEND_API_KEY, REVIEW_FROM_EMAIL.
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase Edge Functions.
Deno.serve(async () => {
  const url = Deno.env.get("SUPABASE_URL")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const resend = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("REVIEW_FROM_EMAIL");
  if (!resend || !from) return Response.json({ ok: false, error: "email secrets not configured" }, { status: 503 });
  const headers = { apikey: service, Authorization: `Bearer ${service}`, "Content-Type": "application/json" };
  const queued = await fetch(`${url}/rest/v1/review_notifications?status=eq.queued&select=id,recipient,review_id&limit=20`, { headers }).then(r => r.json());
  let sent = 0;
  for (const n of queued) {
    const reviews = await fetch(`${url}/rest/v1/reviews?id=eq.${n.review_id}&select=name,occasion,stars,text`, { headers }).then(r => r.json());
    const rv = reviews[0]; if (!rv) continue;
    const mail = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${resend}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from, to: [n.recipient], subject: "تقييم جديد في أفراحنا ⭐", text: `${rv.name} — ${rv.stars}/5 — ${rv.occasion}\n\n${rv.text}\n\nراجعه من لوحة الإدارة قبل النشر.` })
    });
    if (mail.ok) {
      await fetch(`${url}/rest/v1/review_notifications?id=eq.${n.id}`, { method: "PATCH", headers, body: JSON.stringify({ status: "sent", sent_at: new Date().toISOString() }) });
      sent++;
    }
  }
  return Response.json({ ok: true, sent });
});
