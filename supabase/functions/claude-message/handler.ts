// 「Claude に送る」の合図係。
//
//   アプリが send_claude_message でメッセージを保存したあとに、{ "id": "…" } を送ってくる。
//   1. ログインの鍵から「だれか」を調べる
//   2. 写真を開くための、期限つきのリンクを作る
//   3. Claude の自動タスクに合図を送る(送るのはメッセージの id だけ。文と写真は送らない)。
//      自動タスクは、返事がまだのメッセージを自分で探して読む
//
//   合図の鍵(CLAUDE_FIRE_TOKEN)は、Supabase の Secrets からだけ読む(ここにもアプリにも書かない)

export interface Env {
  url: string;
  serviceKey: string;
  publicKey: string;
  fireUrl: string;
  fireToken?: string;
}

const linkSeconds = 7 * 24 * 60 * 60;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

export async function handle(request: Request, env: Env, http: typeof fetch = fetch): Promise<Response> {
  // 鍵が入っているかだけを確かめる(鍵そのものは返さない)
  if (request.method === "GET") return json({ ready: Boolean(env.fireToken?.startsWith("sk-ant-")) });
  if (request.method !== "POST") return new Response(null, { status: 405, headers: { allow: "GET, POST" } });

  const authorization = request.headers.get("authorization") ?? "";
  const who = await http(`${env.url}/auth/v1/user`, { headers: { apikey: env.publicKey, authorization } });
  if (!who.ok) return json({ error: "ログインし直してください" }, 401);
  const user = (await who.json())?.id;
  if (typeof user !== "string") return json({ error: "ログインし直してください" }, 401);

  const id = String((await request.json().catch(() => null))?.id ?? "").toLowerCase();
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id)) return json({ error: "id が正しくありません" }, 400);
  if (!env.fireToken) return json({ status: "not_ready" });

  const admin = { "content-type": "application/json", apikey: env.serviceKey, authorization: `Bearer ${env.serviceKey}` };
  const rpc = async (name: string, args: Record<string, unknown>) => {
    const response = await http(`${env.url}/rest/v1/rpc/${name}`, { method: "POST", headers: admin, body: JSON.stringify(args) });
    if (!response.ok) throw new Error(`${name} ${response.status}`);
    const text = await response.text();
    return text ? JSON.parse(text) : null;
  };

  // 番が取れなければ、もう合図ずみ(二重に起こさない)
  const claimed = await rpc("claude_message_claim", { p_id: id, p_user_id: user });
  if (!claimed) return json({ status: "already" });

  try {
    let links: string[] | null = null;
    if (claimed.photos.length) {
      const signed = await http(`${env.url}/storage/v1/object/sign/claude-photos`, {
        method: "POST", headers: admin, body: JSON.stringify({ expiresIn: linkSeconds, paths: claimed.photos }),
      });
      if (!signed.ok) throw new Error(`sign ${signed.status}`);
      const rows = (await signed.json()) as { signedURL: string | null }[];
      if (rows.some((row) => !row.signedURL)) throw new Error("sign: 写真がありません");
      links = rows.map((row) => `${env.url}/storage/v1${row.signedURL}`);
    }
    // Claude が読み始める前に、リンクを置いておく
    await rpc("claude_message_notified", { p_id: id, p_ok: true, p_links: links });

    const fired = await http(env.fireUrl, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "anthropic-version": "2023-06-01",
        "anthropic-beta": "experimental-cc-routine-2026-04-01",
        authorization: `Bearer ${env.fireToken}`,
      },
      body: JSON.stringify({ text: `message_id: ${id}` }),
    });
    if (!fired.ok) throw new Error(`fire ${fired.status}`);
    return json({ status: "notified" });
  } catch (error) {
    console.error(String(error));
    await rpc("claude_message_notified", { p_id: id, p_ok: false }).catch(() => null);
    return json({ status: "failed" });
  }
}
