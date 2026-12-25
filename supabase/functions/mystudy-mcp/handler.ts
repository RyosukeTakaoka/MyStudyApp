// MyStudy の MCP サーバー(AI アプリの「カスタムコネクタ」から呼ばれる)。
//
//   URL: https://<プロジェクト>.supabase.co/functions/v1/mystudy-mcp/<鍵>
//
//   ・鍵から「だれか」を調べ、その人の予定と記録だけを読み書きする
//   ・できることは下の tools の5つだけ(SQL は受け取らない)
//   ・データベースの鍵は、Supabase が関数に渡す環境変数からだけ読む(ここには書かない)

export type Rpc = (name: string, args: Record<string, unknown>) => Promise<unknown>;

const date = { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$", description: "日本時間の日付 YYYY-MM-DD" };
const range = { type: "object", properties: { from: date, to: date }, required: ["from", "to"], additionalProperties: false };
const time = { type: "string", pattern: "^\\d{1,2}:\\d{2}$", description: "HH:MM(日本時間)" };

export const tools = [
  {
    name: "get_plan",
    description: "予定・チェック・実際にかかった分数・1日の目標・終わりたい時刻を読む(62日まで)。結果の now が今の日本時間。予定を立てる前に、まず今日の分を読む。",
    inputSchema: range,
    annotations: { readOnlyHint: true },
  },
  {
    name: "get_records",
    description: "タイマーで記録した実際の時間(いつ始めて、いつ止めたか)を読む(62日まで)。予定とのずれを考えるときに使う。subject が「離脱」「睡眠」のものは勉強ではない。",
    inputSchema: range,
    annotations: { readOnlyHint: true },
  },
  {
    name: "replace_plan",
    description:
      "1日の予定を入れ直す(今日以降だけ)。前に AI が入れた・まだ終わっていない予定は消えて、items に置きかわる。チェック済みの予定と、本人がアプリで足した・直した予定(source が app)は残るので、それと重ならない時刻にする。今日の予定を立てるときは、今より前の時刻に入れない。",
    inputSchema: {
      type: "object",
      properties: {
        date,
        goal: { type: "string", description: "その日の目標(省略すると今のまま)" },
        items: {
          type: "array",
          maxItems: 60,
          items: {
            type: "object",
            properties: {
              title: { type: "string", minLength: 1, maxLength: 200 },
              start: { ...time, description: "始まり HH:MM。時刻を決めないやることなら省略" },
              end: { ...time, description: "終わり HH:MM" },
              subject: { type: "string", description: "科目や種類(例: 英語、学校、生活)。食事・移動・運動は「生活」" },
              note: { type: "string" },
            },
            required: ["title"],
            additionalProperties: false,
          },
        },
      },
      required: ["date", "items"],
      additionalProperties: false,
    },
    annotations: { destructiveHint: true },
  },
  {
    name: "remove_plan_items",
    description: "AI が入れた・まだ終わっていない・今日以降の予定を、id を指定して消す。",
    inputSchema: {
      type: "object",
      properties: { ids: { type: "array", items: { type: "string", format: "uuid" }, minItems: 1, maxItems: 100 } },
      required: ["ids"],
      additionalProperties: false,
    },
    annotations: { destructiveHint: true },
  },
  {
    name: "set_day_end",
    description: "1日を終えたい時刻を決める。date を入れるとその日だけ、入れなければ毎日。",
    inputSchema: {
      type: "object",
      properties: { time, date },
      required: ["time"],
      additionalProperties: false,
    },
  },
];

class InputError extends Error {}

function needDate(value: unknown, name: string): string {
  const text = String(value ?? "");
  const parsed = new Date(`${text}T00:00:00Z`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(text) || isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== text) {
    throw new InputError(`${name} は 2026-12-26 の形で入れてください`);
  }
  return text;
}

/** "22:00" → 1320。最大 24:00 */
function minutesOf(value: unknown, name: string): number {
  const match = /^(\d{1,2}):(\d{2})$/.exec(String(value ?? ""));
  const minutes = match ? Number(match[1]) * 60 + Number(match[2]) : NaN;
  if (!match || Number(match[2]) > 59 || minutes > 1440) throw new InputError(`${name} は 09:30 の形で入れてください`);
  return minutes;
}

const clock = (minutes: number) => `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;

// deno-lint-ignore no-explicit-any
export function planItems(items: any): Record<string, unknown>[] {
  if (!Array.isArray(items) || items.length > 60) throw new InputError("items は60件までの一覧で入れてください");
  return items.map((item, index) => {
    const title = String(item?.title ?? "").trim();
    if (!title) throw new InputError(`${index + 1}件目の title がありません`);
    const common = { title, subject: item.subject ? String(item.subject) : "その他", note: item.note ? String(item.note) : null, sort_order: (index + 1) * 10 };
    if (!item.start) {
      if (item.end) throw new InputError(`「${title}」は、end だけでなく start も入れてください`);
      return { ...common, kind: "task" };
    }
    const start = minutesOf(item.start, `「${title}」の start`);
    if (start >= 1440) throw new InputError(`「${title}」の start は 23:59 までにしてください`);
    const block: Record<string, unknown> = { ...common, kind: "block", start_time: clock(start) };
    if (item.end) {
      const end = minutesOf(item.end, `「${title}」の end`);
      if (end <= start) throw new InputError(`「${title}」の end は start よりあとにしてください(夜0時をまたぐ予定は 23:59 まで)`);
      block.end_time = clock(Math.min(end, 1439));
    }
    return block;
  });
}

// deno-lint-ignore no-explicit-any
async function callTool(name: string, args: any, user: string, rpc: Rpc): Promise<unknown> {
  switch (name) {
    case "get_plan":
    case "get_records":
      return await rpc(name === "get_plan" ? "connector_plan" : "connector_records", {
        p_user_id: user, p_from: needDate(args.from, "from"), p_to: needDate(args.to, "to"),
      });
    case "replace_plan": {
      const day = needDate(args.date, "date");
      const result = await rpc("connector_replace_plan", {
        p_user_id: user, p_date: day, p_goal: args.goal ? String(args.goal) : null, p_items: planItems(args.items),
      });
      return { result, plan: await rpc("connector_plan", { p_user_id: user, p_from: day, p_to: day }) };
    }
    case "remove_plan_items": {
      const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
      if (!Array.isArray(args.ids) || !args.ids.length || !args.ids.every((id: unknown) => uuid.test(String(id)))) {
        throw new InputError("ids には、get_plan で読んだ id を入れてください");
      }
      return { removed: await rpc("remove_plan_items", { p_user_id: user, p_ids: args.ids }) };
    }
    case "set_day_end":
      await rpc("connector_set_day_end", {
        p_user_id: user, p_minutes: minutesOf(args.time, "time"), p_date: args.date ? needDate(args.date, "date") : null,
      });
      return { ok: true };
    default:
      throw new InputError(`知らない道具です: ${name}`);
  }
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

/** MCP(Streamable HTTP)の返事。1回の POST に、1回の JSON で答える(つなぎっぱなしにはしない) */
export async function handle(request: Request, rpc: Rpc): Promise<Response> {
  if (request.method !== "POST") return new Response(null, { status: 405, headers: { allow: "POST" } });
  const token = new URL(request.url).pathname.split("/").filter(Boolean).pop() ?? "";
  if (!/^[0-9a-f]{64}$/.test(token)) return json({ error: "URL が正しくありません" }, 404);

  const text = await request.text();
  if (text.length > 200_000) return json({ error: "送る内容が大きすぎます" }, 413);
  // deno-lint-ignore no-explicit-any
  let message: any;
  try { message = JSON.parse(text); } catch { message = null; }
  if (!message || typeof message !== "object" || Array.isArray(message) || typeof message.method !== "string") {
    return json({ jsonrpc: "2.0", id: null, error: { code: -32600, message: "読めない内容です" } }, 400);
  }

  let user: string | null;
  try {
    user = (await rpc("connector_user", { p_token: token })) as string | null;
  } catch {
    return json({ error: "いまは使えません。少し待ってからためしてください" }, 503);
  }
  // 切った URL・まちがった URL
  if (!user) return json({ error: "この URL は使えません。アプリで新しい URL を作ってください" }, 404);

  if (message.id === undefined || message.id === null) return new Response(null, { status: 202 });   // お知らせ(返事はいらない)
  const reply = (result: unknown) => json({ jsonrpc: "2.0", id: message.id, result });
  const params = message.params ?? {};
  switch (message.method) {
    case "initialize": {
      const known = ["2025-11-25", "2025-06-18", "2025-03-26"];
      return reply({
        protocolVersion: known.includes(params.protocolVersion) ? params.protocolVersion : "2025-06-18",
        capabilities: { tools: {} },
        serverInfo: { name: "MyStudy", version: "1.0.0" },
        instructions:
          "MyStudy は、予定と実際の時間をくらべるアプリです。予定を頼まれたら、get_plan で今日の予定・今の時刻・終わりたい時刻(settings)を読み、間に合うように replace_plan で入れてください。やることや時間がはっきりしないときは、入れる前に本人に聞いてください。",
      });
    }
    case "ping": return reply({});
    case "tools/list": return reply({ tools });
    case "tools/call":
      try {
        const result = await callTool(String(params.name), params.arguments ?? {}, user, rpc);
        return reply({ content: [{ type: "text", text: JSON.stringify(result) }] });
      } catch (error) {
        return reply({ content: [{ type: "text", text: error instanceof Error ? error.message : "うまくいきませんでした" }], isError: true });
      }
    default:
      return json({ jsonrpc: "2.0", id: message.id, error: { code: -32601, message: "知らない呼び方です" } });
  }
}
