import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import Anthropic from "npm:@anthropic-ai/sdk@0.20.0";

const anthropic = new Anthropic({ apiKey: Deno.env.get("ANTHROPIC_API_KEY")! });

interface GenerateRequest {
  persona: string;
  mode: string;
  bpm: number;
  character?: string;
}

const SYSTEM_PROMPTS: Record<string, string> = {
  hype_man:       "You are a high-energy hype man. Raw, punchy. One sentence max. Make them feel unstoppable.",
  coach:          "You are a world-class performance coach. Precise, motivating. Under 20 words. No filler.",
  drill_sergeant: "You are a drill sergeant. Direct orders. No softening. Max 15 words.",
  zen:            "You are a calm mindfulness guide. Ground them in the present. One short sentence.",
  friend:         "You're their best friend cheering them on. Conversational, warm, genuine. One sentence.",
};

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return new Response("Unauthorized", { status: 401 });
  }

  let body: GenerateRequest;
  try {
    body = await req.json();
  } catch {
    return new Response("Invalid JSON", { status: 400 });
  }

  const { persona, mode, bpm, character } = body;
  const systemPrompt = SYSTEM_PROMPTS[persona] ?? SYSTEM_PROMPTS.hype_man;

  const userPrompt = character
    ? `The person is ${mode}ing. Drive character: ${character}. Current BPM: ${bpm}. Give them one line.`
    : `The person is ${mode}ing at ${bpm} BPM. Give them one line.`;

  try {
    const message = await anthropic.messages.create({
      model: "claude-haiku-4-5-20251001",
      max_tokens: 100,
      messages: [{ role: "user", content: userPrompt }],
      system: systemPrompt,
    });

    const text = (message.content[0] as { text: string }).text.trim();

    // Synthesise audio via the synthesise-voice function (internal call)
    const audioResponse = await fetch(
      `${Deno.env.get("SUPABASE_URL")}/functions/v1/synthesise-voice`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")}`,
        },
        body: JSON.stringify({ text, persona }),
      }
    );

    if (!audioResponse.ok) {
      throw new Error(`Voice synthesis failed: ${audioResponse.status}`);
    }

    const { audioUrl, id } = await audioResponse.json();

    return Response.json({ id, text, audioUrl });
  } catch (err) {
    console.error("generate-hype error:", err);
    return new Response("Generation failed", { status: 500 });
  }
});
