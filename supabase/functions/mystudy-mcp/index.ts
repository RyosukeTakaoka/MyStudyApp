import { handle, type Rpc } from "./handler.ts";

/** データベースの関数を呼ぶ。鍵は Supabase が環境変数で渡すものを使う */
const rpc: Rpc = async (name, args) => {
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const response = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { "content-type": "application/json", apikey: key, authorization: `Bearer ${key}` },
    body: JSON.stringify(args),
  });
  const text = await response.text();
  if (!response.ok) {
    let message = "データベースで失敗しました";
    // 関数が出した説明(「過去の日付は…」など)だけを返す。ほかの中身は返さない
    try {
      const body = JSON.parse(text);
      if (body.code === "P0001") message = body.message;
    } catch { /* そのまま */ }
    console.error(name, response.status);
    throw new Error(message);
  }
  return text ? JSON.parse(text) : null;
};

Deno.serve((request) => handle(request, rpc));
