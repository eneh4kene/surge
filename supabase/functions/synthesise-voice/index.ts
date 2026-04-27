import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// ElevenLabs voice IDs per persona
const VOICE_IDS: Record<string, string> = {
  hype_man:       Deno.env.get("ELEVENLABS_VOICE_HYPEMAN")    ?? "",
  coach:          Deno.env.get("ELEVENLABS_VOICE_COACH")      ?? "",
  drill_sergeant: Deno.env.get("ELEVENLABS_VOICE_DRILL")      ?? "",
  zen:            Deno.env.get("ELEVENLABS_VOICE_ZEN")        ?? "",
  friend:         Deno.env.get("ELEVENLABS_VOICE_FRIEND")     ?? "",
};

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
);

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const { text, persona } = await req.json();
  const voiceId = VOICE_IDS[persona] ?? VOICE_IDS.hype_man;

  if (!voiceId) {
    return new Response("Voice ID not configured", { status: 500 });
  }

  // Call ElevenLabs TTS
  const ttsResponse = await fetch(
    `https://api.elevenlabs.io/v1/text-to-speech/${voiceId}`,
    {
      method: "POST",
      headers: {
        "xi-api-key": Deno.env.get("ELEVENLABS_API_KEY")!,
        "Content-Type": "application/json",
        Accept: "audio/mpeg",
      },
      body: JSON.stringify({
        text,
        model_id: "eleven_turbo_v2",
        voice_settings: { stability: 0.4, similarity_boost: 0.75 },
      }),
    }
  );

  if (!ttsResponse.ok) {
    const err = await ttsResponse.text();
    console.error("ElevenLabs error:", err);
    return new Response("Voice synthesis failed", { status: 502 });
  }

  const audioBuffer = await ttsResponse.arrayBuffer();
  const id          = crypto.randomUUID();
  const storagePath = `hype/${id}.mp3`;
  const ttl         = new Date(Date.now() + 3 * 60 * 1000); // 3 min

  // Upload to Supabase Storage
  const { error: uploadError } = await supabase.storage
    .from("hype-audio")
    .upload(storagePath, audioBuffer, {
      contentType: "audio/mpeg",
      upsert: false,
    });

  if (uploadError) {
    console.error("Storage upload error:", uploadError);
    return new Response("Storage upload failed", { status: 500 });
  }

  // Signed URL valid for 3 minutes (matches TTL)
  const { data: signedData, error: signError } = await supabase.storage
    .from("hype-audio")
    .createSignedUrl(storagePath, 180);

  if (signError || !signedData) {
    return new Response("Failed to create signed URL", { status: 500 });
  }

  // Record in hype_lines table
  await supabase.from("hype_lines").insert({
    id,
    persona_id: persona,
    text,
    audio_url: signedData.signedUrl,
    ttl_expires_at: ttl.toISOString(),
    mode: "unknown",    // caller can update if needed
    bpm: 0,
  });

  return Response.json({ id, audioUrl: signedData.signedUrl });
});
