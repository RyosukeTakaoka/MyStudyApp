#!/usr/bin/env python3
"""Mac の Anki から MyStudyApp(Supabase)へ、1 つのデッキ(とその子デッキ)を移すスクリプト。

使いかた(Mac のターミナルで):
    cd ~/Desktop/MyStudyApp
    python3 scripts/anki_migrate/migrate.py --dry-run     # 送らずに、数だけ確かめる
    python3 scripts/anki_migrate/migrate.py               # 本当に送る(移行用のコードを聞かれます)

本当に送る前に、Supabase の SQL Editor で
    select anki_new_import_code();
を実行して、「ABCD-EF12-3456」のような移行用のコードを出しておいてください(24 時間有効)。
(MyStudyApp のログインは「Apple でサインイン」だけでパスワードが無いので、メールとパスワードの代わりにこのコードを使います)

安全のための決まり:
  ・Anki のデータ(collection.anki2)は「読むだけ」で開き、一時フォルダにコピーしてから読みます。
    本物のファイルには何も書きこみません。
  ・Anki の設定(プリセット)は AnkiConnect から「読むだけ」の命令(getDeckConfig)で取ります。
    そのため、Anki を開いたまま実行してください。
  ・Supabase へは、アプリと同じ「公開してよい鍵」(Config/Secrets.xcconfig の SUPABASE_KEY)と、
    移行用のコードで送ります。秘密の鍵(service role)は使いません。
    コードでできるのは「Anki のデータを入れる」ことと数の照らし合わせだけで、24 時間で使えなくなります。
  ・何回実行しても、同じ結果になります(2 回目は、まだアプリでさわっていないカードだけ Anki の状態に合わせます)。
外部のライブラリは使いません(Python 3 の標準だけ)。
"""

import argparse
import datetime as dt
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import unicodedata
import urllib.error
import urllib.request
import uuid

JST = dt.timezone(dt.timedelta(hours=9))
ROLLOVER_HOUR = 4  # Anki の「1 日」は 4:00 に切りかわる
ALLOWED_NOTE_TYPES = {"Basic+++", "Basic", "Basic (and reversed card)"}
STAGES = {0: "new", 1: "learning", 2: "review", 3: "relearning"}
REVLOG_KINDS = {0: "learn", 1: "review", 2: "relearn", 3: "filtered", 4: "manual", 5: "reschedule"}
REVIEW_NAMESPACE = uuid.uuid5(uuid.NAMESPACE_URL, "https://mystudyapp/anki-revlog")
ANKI_DIR = os.path.expanduser("~/Library/Application Support/Anki2")
ANKICONNECT = "http://127.0.0.1:8765"


def say(text=""):
    print(text, flush=True)


def fail(text):
    say("")
    say("❌ " + text)
    sys.exit(1)


# ---------------------------------------------------------------- 日付
def anki_day(when):
    """その時刻が、Anki のどの「日」に入るか(4:00 で切りかわる)。"""
    return (when.astimezone(JST) - dt.timedelta(hours=ROLLOVER_HOUR)).date()


def from_unix(seconds):
    return dt.datetime.fromtimestamp(seconds, dt.timezone.utc)


def iso(when):
    return when.isoformat() if when else None


# ---------------------------------------------------------------- Anki のデータを読む
def find_collection(profile, deck):
    if profile:
        path = os.path.join(ANKI_DIR, profile, "collection.anki2")
        if not os.path.exists(path):
            fail(f"プロフィール「{profile}」が見つかりません: {path}")
        return path
    found = []
    for name in sorted(os.listdir(ANKI_DIR)):
        path = os.path.join(ANKI_DIR, name, "collection.anki2")
        if not os.path.exists(path):
            continue
        try:
            con = open_readonly(path)
            names = [n.replace("\x1f", "::") for (n,) in con.execute("select name from decks")]
            con.close()
        except sqlite3.Error:
            continue
        if deck in names:
            found.append(path)
    if len(found) != 1:
        fail(f"デッキ「{deck}」があるプロフィールを 1 つに決められませんでした({len(found)} 個)。--profile で名前を指定してください。")
    return found[0]


def open_readonly(path):
    con = sqlite3.connect("file:" + urllib.request.pathname2url(path) + "?mode=ro", uri=True, timeout=10)
    con.create_collation("unicase", lambda a, b: (a.lower() > b.lower()) - (a.lower() < b.lower()))
    return con


def snapshot(path, workdir):
    """本物を読むだけで開き、SQLite の backup で一時フォルダにまるごと写す(書きこみ中でも、きれいな状態で写る)。"""
    src = open_readonly(path)
    copy_path = os.path.join(workdir, "collection.anki2")
    dst = sqlite3.connect(copy_path)
    src.backup(dst)
    src.close()
    dst.close()
    con = sqlite3.connect(copy_path)
    con.create_collation("unicase", lambda a, b: (a.lower() > b.lower()) - (a.lower() < b.lower()))
    return con


def read_varint(buf, i):
    shift = result = 0
    while True:
        b = buf[i]
        i += 1
        result |= (b & 0x7F) << shift
        if not b & 0x80:
            return result, i
        shift += 7


def proto_fields(buf):
    """protobuf を、(番号 → 値) にほどく(必要な分だけの、かんたんな読みかた)。"""
    out = {}
    i = 0
    while i < len(buf):
        key, i = read_varint(buf, i)
        num, wire = key >> 3, key & 7
        if wire == 0:
            val, i = read_varint(buf, i)
        elif wire == 2:
            size, i = read_varint(buf, i)
            val, i = buf[i:i + size], i + size
        elif wire == 1:
            val, i = buf[i:i + 8], i + 8
        elif wire == 5:
            val, i = buf[i:i + 4], i + 4
        else:
            break
        out[num] = val
    return out


def deck_limits(kind_blob):
    """デッキだけの上限(「このデッキ」の上限)。Deck.Normal の 6 = 復習、7 = 新規。"""
    top = proto_fields(bytes(kind_blob or b""))
    normal = top.get(1)
    if not isinstance(normal, (bytes, bytearray)):
        return None, None
    f = proto_fields(bytes(normal))
    return f.get(7), f.get(6)


def anki_connect(action, **params):
    body = json.dumps({"action": action, "version": 6, "params": params}).encode()
    req = urllib.request.Request(ANKICONNECT, body, {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=10) as res:
            data = json.loads(res.read())
    except (urllib.error.URLError, OSError):
        fail("AnkiConnect につながりません。Anki を開いてから、もう一度実行してください。")
    if data.get("error"):
        fail(f"AnkiConnect がエラーを返しました: {data['error']}")
    return data["result"]


def preset_row(conf):
    new, rev, lapse = conf.get("new", {}), conf.get("rev", {}), conf.get("lapse", {})
    return {
        "anki_id": conf["id"],
        "name": conf["name"],
        "new_per_day": new.get("perDay", 20),
        "reviews_per_day": rev.get("perDay", 200),
        "learn_steps": new.get("delays", [1, 10]),
        "relearn_steps": lapse.get("delays", [10]),
        "desired_retention": conf.get("desiredRetention", 0.9),
        "fsrs_params": conf.get("fsrsParams6") or [],
        "max_interval": rev.get("maxIvl", 36500),
        "leech_threshold": lapse.get("leechFails", 8),
        "leech_action": lapse.get("leechAction", 1),
        "bury_new": bool(new.get("bury", False)),
        "bury_review": bool(rev.get("bury", False)),
        "bury_interday": bool(conf.get("buryInterdayLearning", False)),
        "new_gather_priority": conf.get("newGatherPriority", 0),
        "new_sort_order": conf.get("newSortOrder", 0),
        "review_order": conf.get("reviewOrder", 0),
        "new_mix": conf.get("newMix", 0),
        "interday_learning_mix": conf.get("interdayLearningMix", 0),
        "raw": conf,
    }


def build(con, deck_name):
    """Anki のデータから、送る行(presets / decks / notes / cards / reviews)をつくる。"""
    (crt,) = con.execute("select crt from col").fetchone()
    crt_day = anki_day(from_unix(crt))
    today = anki_day(dt.datetime.now(dt.timezone.utc))

    decks = {}
    for did, name, kind in con.execute("select id, name, kind from decks"):
        name = name.replace("\x1f", "::")
        if name == deck_name or name.startswith(deck_name + "::"):
            decks[did] = (name, kind)
    if not decks:
        fail(f"デッキ「{deck_name}」が見つかりません。")

    # プリセット(AnkiConnect から読むだけ)
    presets, deck_rows, deck_preset = {}, [], {}
    for did, (name, kind) in sorted(decks.items(), key=lambda x: x[1][0]):
        conf = anki_connect("getDeckConfig", deck=name)
        if not conf or conf.get("dyn"):
            fail(f"デッキ「{name}」の設定が読めませんでした(フィルターデッキかもしれません)。")
        presets[conf["id"]] = preset_row(conf)
        deck_preset[did] = presets[conf["id"]]
        new_limit, review_limit = deck_limits(kind)
        deck_rows.append({
            "anki_id": did, "name": name, "preset_anki_id": conf["id"],
            "new_limit": new_limit, "review_limit": review_limit,
            "raw": {"anki_conf_id": conf["id"], "new_limit": new_limit, "review_limit": review_limit},
        })

    note_types = dict(con.execute("select id, name from notetypes"))
    field_names = {}
    for ntid, ord_, name in con.execute("select ntid, ord, name from fields order by ntid, ord"):
        field_names.setdefault(ntid, []).append(name)

    placeholders = ",".join("?" * len(decks))
    ids = list(decks)
    card_rows, note_ids, skipped = [], set(), {}
    card_query = f"""
        select c.id, c.nid, c.did, c.ord, c.type, c.queue, c.due, c.ivl, c.reps, c.lapses, c.left, c.odid, c.odue,
               c.flags, c.data, n.mid
        from cards c join notes n on n.id = c.nid
        where c.did in ({placeholders}) or c.odid in ({placeholders})"""
    last_review = dict(con.execute(
        "select cid, max(id) from revlog where type in (0, 1, 2, 3) group by cid"))
    for (cid, nid, did, ord_, ctype, queue, due, ivl, reps, lapses, left, odid, odue,
         flags, data, mid) in con.execute(card_query, ids + ids):
        nt = note_types.get(mid, "?")
        if nt not in ALLOWED_NOTE_TYPES:
            skipped[nt] = skipped.get(nt, 0) + 1
            continue
        if odid:  # フィルターデッキに入っているカードは、元のデッキと元の期日で考える
            did, due = odid, odue
        try:
            extra = json.loads(data) if data else {}
        except ValueError:
            extra = {}
        preset = deck_preset[did]
        row = {
            "anki_id": cid, "note_anki_id": nid, "ord": ord_, "deck_anki_id": did,
            "stage": STAGES.get(ctype, "new"),
            "suspended": queue == -1,
            "buried_until": today.isoformat() if queue in (-2, -3) else None,
            "flag": flags & 7,
            "new_position": None, "due_at": None, "due_day": None,
            "interval_days": 0,
            "stability": extra.get("s"), "difficulty": extra.get("d"),
            "desired_retention": extra.get("dr"), "decay": extra.get("decay"),
            "last_review_at": None,
            "reps": reps, "lapses": lapses, "learning_step": 0,
            "created_at": iso(from_unix(cid / 1000)),
        }
        if ctype == 0:
            row["new_position"] = due
        else:
            row["new_position"] = extra.get("pos")
            if ctype in (1, 3) and due > 1_000_000_000:
                row["due_at"] = iso(from_unix(due))          # 今日中の学習: 時刻で決まる
            else:
                row["due_day"] = (crt_day + dt.timedelta(days=due)).isoformat()  # 日で決まる
            if ctype in (2, 3):
                row["interval_days"] = max(ivl, 0)
            if ctype in (1, 3):
                steps = preset["learn_steps"] if ctype == 1 else preset["relearn_steps"]
                remaining = left % 1000
                row["learning_step"] = min(max(len(steps) - remaining, 0), max(len(steps) - 1, 0))
            if extra.get("lrt"):
                row["last_review_at"] = iso(from_unix(extra["lrt"]))
            elif cid in last_review:
                row["last_review_at"] = iso(from_unix(last_review[cid] / 1000))
        card_rows.append(row)
        note_ids.add(nid)

    note_rows = []
    for nid, guid, mid, tags, flds in con.execute(
            f"select id, guid, mid, tags, flds from notes where id in ({','.join('?' * len(note_ids))})",
            list(note_ids)):
        names = field_names.get(mid, [])
        values = flds.split("\x1f")
        fields = {names[i] if i < len(names) else f"Field{i + 1}": v for i, v in enumerate(values)}
        note_rows.append({
            "anki_id": nid, "guid": guid, "note_type": note_types[mid], "fields": fields,
            "tags": [t for t in tags.split() if t], "created_at": iso(from_unix(nid / 1000)),
        })

    # 答えた記録: このデッキのカードの記録 + カードが消えた記録(どのデッキか分からないもの)
    card_ids = {r["anki_id"] for r in card_rows}
    review_rows, orphan, seen_first = [], 0, set()
    for rid, cid, ease, ivl, last_ivl, factor, taken, rtype in con.execute(
            "select id, cid, ease, ivl, lastIvl, factor, time, type from revlog "
            "where cid not in (select id from cards) or cid in (select id from cards where did in "
            f"({placeholders}) or odid in ({placeholders})) order by id", ids + ids):
        if cid not in card_ids:
            exists = con.execute("select 1 from cards where id = ?", (cid,)).fetchone()
            if exists:  # 使わないノートタイプのカード
                continue
            orphan += 1
        if rtype == 0 and cid not in seen_first:
            before = {"stage": "new", "anki_last_ivl": last_ivl}
        else:
            before = {"anki_last_ivl": last_ivl}
        if rtype in (0, 1, 2, 3):
            seen_first.add(cid)
        review_rows.append({
            "id": str(uuid.uuid5(REVIEW_NAMESPACE, str(rid))),
            "anki_card_id": cid, "anki_revlog_id": rid,
            "reviewed_at": iso(from_unix(rid / 1000)),
            "rating": max(0, min(ease, 4)),
            "kind": REVLOG_KINDS.get(rtype, "manual"),
            "ms_total": max(taken, 0),
            "before": before,
            "after": {"interval_days": max(ivl, 0), "anki_ivl": ivl, "anki_factor": factor},
        })

    return {
        "presets": list(presets.values()), "decks": deck_rows, "notes": note_rows,
        "cards": card_rows, "reviews": review_rows,
        "orphan": orphan, "skipped": skipped, "today": today,
    }


def local_summary(data):
    cards = data["cards"]
    today = data["today"]
    by_deck_id = {}
    for c in cards:
        by_deck_id[c["deck_anki_id"]] = by_deck_id.get(c["deck_anki_id"], 0) + 1
    stages, due = {}, {}
    for c in cards:
        stages[c["stage"]] = stages.get(c["stage"], 0) + 1
        if c["stage"] == "review" and not c["suspended"] and c["due_day"]:
            d = dt.date.fromisoformat(c["due_day"])
            if d < today + dt.timedelta(days=30):
                key = max(d, today).isoformat()
                due[key] = due.get(key, 0) + 1
    positions = [c["new_position"] for c in cards if c["stage"] == "new"]
    return {
        "decks": len(data["decks"]),
        "notes": len(data["notes"]),
        "cards": len(cards),
        "reviews": len(data["reviews"]) - data["orphan"],
        "orphan_reviews": data["orphan"],
        "stages": stages,
        "suspended": sum(1 for c in cards if c["suspended"]),
        "flags": sum(1 for c in cards if c["flag"] > 0),
        "with_fsrs": sum(1 for c in cards if c["stability"] is not None),
        "by_deck": {d["name"]: by_deck_id.get(d["anki_id"], 0) for d in data["decks"]},
        "due": due,
        "positions": {"min": min(positions) if positions else None, "max": max(positions) if positions else None},
    }


# ---------------------------------------------------------------- Supabase へ送る
def read_secrets(repo):
    path = os.path.join(repo, "Config", "Secrets.xcconfig")
    if not os.path.exists(path):
        fail(f"{path} がありません。アプリと同じ設定ファイルを使います。")
    values = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("//") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = value.strip()
    host = values.get("SUPABASE_HOST", "").replace("https://", "").strip("/")
    key = values.get("SUPABASE_KEY", "")
    if not host or not key:
        fail("Secrets.xcconfig に SUPABASE_HOST と SUPABASE_KEY がありません。")
    if "secret" in key or "service_role" in key:
        fail("SUPABASE_KEY が秘密の鍵のようです。アプリ用の公開してよい鍵(publishable / anon)にしてください。")
    return host, key


def post(url, headers, body):
    req = urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json", **headers})
    try:
        with urllib.request.urlopen(req, timeout=120) as res:
            text = res.read()
            return json.loads(text) if text else None
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        fail(f"サーバーがエラーを返しました({e.code}): {detail}")
    except urllib.error.URLError as e:
        fail(f"サーバーにつながりませんでした: {e.reason}")


def ask_code(host, key, deck_name):
    say("SQL Editor で  select anki_new_import_code();  を実行して出たコードを入れてください。")
    raw = input("  移行用のコード: ")
    # iPhone などから貼りつけると、見えない文字や全角文字がまじることがあるので、
    # 0-9 と A-F だけを取り出して XXXX-XXXX-XXXX の形に組み立てなおす
    text = re.sub(r"\x1b\[[0-9;]*[~A-Za-z]", "", raw)  # 貼りつけの合図(ESC[200~ など)を消す
    text = unicodedata.normalize("NFKC", text).upper().replace("O", "0").replace("I", "1").replace("L", "1")
    chars = "".join(c for c in text if c in "0123456789ABCDEF")
    if len(chars) != 12:
        fail(f"コードは 12 文字(0-9 と A-F)のはずですが、{len(chars)} 文字でした。入力: {raw!r}")
    code = f"{chars[0:4]}-{chars[4:8]}-{chars[8:12]}"
    if code != raw.strip().upper():
        say(f"  (コードを {code} として送ります)")
    # 先に、コードが使えるかだけ確かめる(まちがっていれば、ここで止まる)
    post(f"https://{host}/rest/v1/rpc/anki_import_summary_with_code", {"apikey": key},
         {"p_code": code, "p_prefix": deck_name})
    return code


def upload(host, key, code, data):
    headers = {"apikey": key}
    url = f"https://{host}/rest/v1/rpc/anki_import_with_code"
    sizes = {"presets": 50, "decks": 100, "notes": 200, "cards": 300, "reviews": 1000}
    for kind in ("presets", "decks", "notes", "cards", "reviews"):
        rows = data[kind]
        written = 0
        for start in range(0, len(rows), sizes[kind]):
            written += post(url, headers, {"p_code": code, "p_kind": kind,
                                           "p_rows": rows[start:start + sizes[kind]]}) or 0
            say(f"  {kind}: {min(start + sizes[kind], len(rows))}/{len(rows)} 送信")
        say(f"  → {kind}: {written} 行を書きこみ(すでにあって変わらない行は 0 と数えます)")
    return post(f"https://{host}/rest/v1/rpc/anki_import_summary_with_code", headers,
                {"p_code": code, "p_prefix": data["deck_name"]})


def compare(local, remote):
    say("")
    say("=== 照らし合わせ(Anki ↔ MyStudyApp) ===")
    ok = True
    for key in ("decks", "notes", "cards", "reviews", "orphan_reviews", "suspended", "flags", "with_fsrs"):
        a, b = local[key], remote.get(key)
        mark = "✅" if a == b else "❌"
        ok &= a == b
        say(f"  {mark} {key}: Anki {a} / アプリ {b}")
    for key in ("stages", "by_deck", "due", "positions"):
        a, b = local[key], remote.get(key) or {}
        b = {k: v for k, v in b.items()}
        same = a == b
        ok &= same
        say(f"  {'✅' if same else '❌'} {key}")
        if not same:
            for k in sorted(set(a) | set(b)):
                if a.get(k) != b.get(k):
                    say(f"       {k}: Anki {a.get(k)} / アプリ {b.get(k)}")
    say("")
    say("ぜんぶ一致しました 🎉" if ok else "一致しないところがあります。上の ❌ を Claude に見せてください。")
    return ok


def main():
    parser = argparse.ArgumentParser(description="Anki のデッキを MyStudyApp に移します。")
    parser.add_argument("--deck", default="鑑定評価基準", help="移すデッキ(子デッキもいっしょに移ります)")
    parser.add_argument("--profile", help="Anki のプロフィール名(省略すると自動で探します)")
    parser.add_argument("--dry-run", action="store_true", help="送らずに、数を確かめるだけ")
    parser.add_argument("--dump", help="送る予定の中身を JSON に書き出す(確認用)")
    args = parser.parse_args()

    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    path = find_collection(args.profile, args.deck)
    say(f"Anki のデータ: {path}(読むだけ)")
    workdir = tempfile.mkdtemp(prefix="anki_migrate_")
    try:
        con = snapshot(path, workdir)
        data = build(con, args.deck)
        con.close()
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    data["deck_name"] = args.deck
    local = local_summary(data)

    say("")
    say(f"=== 移すもの(デッキ「{args.deck}」と子デッキ) ===")
    say(f"  プリセット {len(data['presets'])} / デッキ {local['decks']} / ノート {local['notes']} / カード {local['cards']}")
    say(f"  答えた記録 {local['reviews']}(+ カードが消えた記録 {local['orphan_reviews']})")
    say(f"  段階: {local['stages']} / 一時停止 {local['suspended']} / フラグ {local['flags']} / FSRS の値あり {local['with_fsrs']}")
    if data["skipped"]:
        say(f"  使わないノートタイプなので移さないカード: {data['skipped']}")
    for d in data["decks"]:
        if d["new_limit"] is not None or d["review_limit"] is not None:
            say(f"  デッキだけの上限: {d['name']} 新規 {d['new_limit']} / 復習 {d['review_limit']}")
    for p in data["presets"]:
        say(f"  プリセット「{p['name']}」: 新規 {p['new_per_day']}/日, 復習 {p['reviews_per_day']}/日, "
            f"ステップ {p['learn_steps']} / {p['relearn_steps']}, 目標の想起率 {p['desired_retention']}")
    say(f"  今日(Anki の日)は {data['today']}。これから 30 日の復習: {sum(local['due'].values())} 枚")

    if args.dump:
        with open(args.dump, "w", encoding="utf-8") as f:
            json.dump({k: v for k, v in data.items() if k != "today"}, f, ensure_ascii=False, indent=1, default=str)
        say(f"  中身を {args.dump} に書き出しました")

    if args.dry_run:
        say("")
        say("--dry-run なので、ここで終わります(何も送っていません)。")
        return

    host, key = read_secrets(repo)
    say("")
    code = ask_code(host, key, args.deck)
    say("送っています…")
    remote = upload(host, key, code, data)
    compare(local, remote)


if __name__ == "__main__":
    main()
