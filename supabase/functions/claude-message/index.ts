import { handle } from "./handler.ts";

Deno.serve((request) =>
  handle(request, {
    url: Deno.env.get("SUPABASE_URL")!,
    serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    publicKey: Deno.env.get("SUPABASE_ANON_KEY")!,
    fireUrl: Deno.env.get("CLAUDE_FIRE_URL"),
    fireToken: Deno.env.get("CLAUDE_FIRE_TOKEN"),
  })
);
