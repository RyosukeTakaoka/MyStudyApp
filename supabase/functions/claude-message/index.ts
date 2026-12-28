import { handle } from "./handler.ts";

// 自動タスク「アプリからのメッセージに返事をする」の合図の送り先。これだけでは呼べない(鍵がいる)
const fireUrl = "https://api.anthropic.com/v1/claude_code/routines/trig_01QgDxWoRHPbDEHKRKumbyvX/fire";

Deno.serve((request) =>
  handle(request, {
    url: Deno.env.get("SUPABASE_URL")!,
    serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    publicKey: Deno.env.get("SUPABASE_ANON_KEY")!,
    fireUrl,
    fireToken: Deno.env.get("CLAUDE_FIRE_TOKEN")?.trim(),
  })
);
