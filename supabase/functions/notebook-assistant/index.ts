import { handle } from "./handler.ts";

const keys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}");
const config = {
  url: Deno.env.get("SUPABASE_URL") ?? "",
  publicKey: keys.default || Object.values(keys)[0] ||
    Deno.env.get("SUPABASE_ANON_KEY") || "",
  groqKey: Deno.env.get("GROQ_API_KEY") ?? "",
};

Deno.serve((request) => handle(request, config));
