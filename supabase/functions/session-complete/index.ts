import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
);

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (authHeader !== `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")}`) {
    return new Response("Unauthorized", { status: 401 });
  }

  const { session_id, user_id } = await req.json();
  if (!session_id || !user_id) {
    return new Response("Missing session_id or user_id", { status: 400 });
  }

  // Fetch profile to check if research participant
  const { data: profile } = await supabase
    .from("profiles")
    .select("research_variant")
    .eq("id", user_id)
    .single();

  if (!profile?.research_variant) {
    // Non-research user — no survey needed
    return Response.json({ sent: false, reason: "not_research_participant" });
  }

  // Fetch session for context
  const { data: session } = await supabase
    .from("sessions")
    .select("mode, duration_seconds, research_variant")
    .eq("id", session_id)
    .single();

  if (!session) {
    return new Response("Session not found", { status: 404 });
  }

  // Send survey email via Resend (or swap for any email provider)
  const resendKey = Deno.env.get("RESEND_API_KEY");
  if (!resendKey) {
    console.warn("RESEND_API_KEY not set — skipping email");
    return Response.json({ sent: false, reason: "no_email_provider" });
  }

  const surveyUrl = `${Deno.env.get("RESEARCH_SUITE_URL")}/survey?session=${session_id}`;

  const emailRes = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${resendKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: "SURGE Research <research@surge.ai>",
      to:   [Deno.env.get("RESEARCH_EMAIL_OVERRIDE") ?? user_id],  // override for testing
      subject: "Quick check-in after your SURGE session",
      html: `
        <p>Thanks for your session today.</p>
        <p>It'd mean a lot if you filled in this short survey — takes under 2 minutes:</p>
        <p><a href="${surveyUrl}">${surveyUrl}</a></p>
        <p>— The SURGE team</p>
      `,
    }),
  });

  if (!emailRes.ok) {
    console.error("Resend error:", await emailRes.text());
    return new Response("Email send failed", { status: 502 });
  }

  // Mark survey as sent
  await supabase
    .from("sessions")
    .update({ survey_sent_at: new Date().toISOString() })
    .eq("id", session_id);

  return Response.json({ sent: true });
});
