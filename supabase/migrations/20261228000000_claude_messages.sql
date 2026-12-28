-- =====================================================================
-- 「Claude に送る」(制限中でも、アプリから Claude に文と写真を送る)
--
--   アプリ ── send_claude_message ──→ claude_messages(+ 写真は Storage の claude-photos)
--        └─ Edge Function「claude-message」──→ Claude の自動タスクに合図
--   Claude ── claude_inbox_read で読む → claude_pull_forward で予定を前に詰める → claude_reply で返事
--
-- 決まり(12/28 本人の了承):
--   ・予定を前に詰められるのは、答案の写真がある「早く終わった」だけ
--   ・スマホの制限(集中モード)は、元の終わりの時刻まで外さない。
--     そのため、終わった予定の行(end_time)には、ここの関数はさわらない
--
-- 今あるテーブルは変えない(足すだけ)。
-- =====================================================================

-- 使ってよい人。ここに入っている人だけが送れる(Claude の契約の使用量を使うので、ほかの人が使えないように)
create table if not exists public.claude_inbox_users (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);
comment on table public.claude_inbox_users is '「Claude に送る」を使ってよい人。アプリからは読むだけ';
alter table public.claude_inbox_users enable row level security;
drop policy if exists "自分の行だけ読める" on public.claude_inbox_users;
create policy "自分の行だけ読める" on public.claude_inbox_users for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.claude_inbox_users from anon, authenticated;
grant select on public.claude_inbox_users to authenticated;

create table if not exists public.claude_messages (
  id           uuid primary key,                    -- アプリが決める(送り直しても二重にならない)
  user_id      uuid not null references auth.users (id) on delete cascade,
  kind         text not null check (kind in ('finished', 'question')),   -- 早く終わった / 質問・そのほか
  body         text not null default '' check (length(body) <= 2000),
  photos       text[] not null default '{}' check (cardinality(photos) <= 10),   -- claude-photos の中の場所
  photo_links  jsonb,                               -- Claude が写真を開くためのリンク(7日で切れる)
  item_id      uuid references public.items (id) on delete set null,     -- どの予定が終わったか
  created_at   timestamptz not null default now(),
  notified_at  timestamptz,                         -- Claude に合図を送った時刻
  opened_at    timestamptz,                         -- Claude が読み始めた時刻
  moves        jsonb,                               -- 前に詰めた予定(id・題名・前の時刻・新しい時刻)
  reply        text,
  replied_at   timestamptz,
  seen_at      timestamptz,                         -- 本人が返事を見た時刻
  check (length(trim(body)) > 0 or cardinality(photos) > 0)
);
comment on table public.claude_messages is 'アプリから Claude へのメッセージと返事。アプリは関数で書き、Claude は claude_inbox_read / claude_pull_forward / claude_reply を使う';
create index if not exists claude_messages_user_created on public.claude_messages (user_id, created_at desc);
create index if not exists claude_messages_item on public.claude_messages (item_id);
alter table public.claude_messages enable row level security;
drop policy if exists "自分のメッセージだけ読める" on public.claude_messages;
create policy "自分のメッセージだけ読める" on public.claude_messages for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.claude_messages from anon, authenticated;
grant select on public.claude_messages to authenticated;

-- ---------------------------------------------------------------------
-- 写真の置き場所(非公開)。場所は「<user_id>/<メッセージの id>/<番号>.jpg」
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('claude-photos', 'claude-photos', false, 5242880, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "claude-photos: 使ってよい人が自分の場所に足せる" on storage.objects;
create policy "claude-photos: 使ってよい人が自分の場所に足せる" on storage.objects for insert to authenticated
  with check (bucket_id = 'claude-photos'
              and (storage.foldername(name))[1] = (select auth.uid())::text
              and exists (select 1 from public.claude_inbox_users u where u.user_id = (select auth.uid())));
drop policy if exists "claude-photos: 自分の写真だけ読める" on storage.objects;
create policy "claude-photos: 自分の写真だけ読める" on storage.objects for select to authenticated
  using (bucket_id = 'claude-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- ---------------------------------------------------------------------
-- アプリが呼ぶ関数

-- 送る。同じ id をもう一度送っても、何も起きない
create or replace function public.send_claude_message(
  p_id uuid, p_kind text, p_body text, p_photos text[] default '{}', p_item_id uuid default null
) returns void
language plpgsql security definer set search_path to '' as $$
declare
  v_user   uuid := auth.uid();
  v_photos text[] := coalesce(p_photos, '{}');
begin
  if v_user is null or not exists (select 1 from public.claude_inbox_users where user_id = v_user) then
    raise exception 'このアカウントでは、Claude に送れません';
  end if;
  perform pg_advisory_xact_lock(hashtext('claude_messages'), hashtext(v_user::text));
  if exists (select 1 from public.claude_messages where id = p_id and user_id = v_user) then return; end if;
  -- Claude の契約の使用量を使い切らないための上限
  if (select count(*) from public.claude_messages where user_id = v_user and created_at > now() - interval '24 hours') >= 20 then
    raise exception 'Claude に送れるのは、24時間で20回までです';
  end if;
  if exists (select 1 from unnest(v_photos) p
             where not exists (select 1 from storage.objects o
                               where o.bucket_id = 'claude-photos' and o.name = p
                                 and p like v_user::text || '/' || p_id::text || '/%')) then
    raise exception '写真がまだ送られていません。もう一度送ってください';
  end if;
  if p_kind = 'finished' then
    if cardinality(v_photos) = 0 then raise exception '「早く終わった」には、答案の写真を付けてください'; end if;
    if p_item_id is null then raise exception '終わった予定を選んでください'; end if;
  end if;
  if p_item_id is not null and not exists (select 1 from public.items where id = p_item_id and user_id = v_user) then
    raise exception '選んだ予定が見つかりません。アプリを開き直してください';
  end if;
  insert into public.claude_messages (id, user_id, kind, body, photos, item_id)
  values (p_id, v_user, p_kind, trim(coalesce(p_body, '')), v_photos, p_item_id);
end;
$$;

-- 返事を見た
create or replace function public.see_claude_replies() returns void
language sql security definer set search_path to '' as $$
  update public.claude_messages set seen_at = now()
  where user_id = auth.uid() and replied_at is not null and seen_at is null;
$$;

revoke all on function public.send_claude_message(uuid, text, text, text[], uuid) from public, anon;
revoke all on function public.see_claude_replies() from public, anon;
grant execute on function public.send_claude_message(uuid, text, text, text[], uuid) to authenticated;
grant execute on function public.see_claude_replies() to authenticated;

-- ---------------------------------------------------------------------
-- Edge Function(claude-message)だけが呼ぶ関数

-- 合図を送る番を取る。送ってよければ写真の場所を返し、だめなら null(返事ずみ・10分以内に合図ずみ・ほかの人の分)
create or replace function public.claude_message_claim(p_id uuid, p_user_id uuid) returns jsonb
language sql security definer set search_path to '' as $$
  update public.claude_messages set notified_at = now()
  where id = p_id and user_id = p_user_id and replied_at is null
    and (notified_at is null or notified_at < now() - interval '10 minutes')
  returning jsonb_build_object('photos', to_jsonb(photos));
$$;

-- 合図のあと: 送れたら写真のリンクを残す。失敗したら番を返して、すぐ送り直せるようにする
create or replace function public.claude_message_notified(p_id uuid, p_ok boolean, p_links jsonb default null) returns void
language sql security definer set search_path to '' as $$
  update public.claude_messages
  set notified_at = case when p_ok then notified_at end, photo_links = coalesce(p_links, photo_links)
  where id = p_id;
$$;

-- ---------------------------------------------------------------------
-- Claude(SQL のコネクタ)だけが呼ぶ関数

-- 読む。写真のリンク・今の時刻・終わった予定・今日の予定・前のやりとりを、まとめて返す
create or replace function public.claude_inbox_read(p_id uuid) returns jsonb
language plpgsql set search_path to '' as $$
declare
  m       public.claude_messages;
  v_now   timestamp := now() at time zone 'Asia/Tokyo';
  v_today date := v_now::date;
begin
  update public.claude_messages set opened_at = coalesce(opened_at, now()) where id = p_id returning * into m;
  if m.id is null then raise exception 'メッセージが見つかりません: %', p_id; end if;
  return jsonb_build_object(
    'now', to_char(v_now, 'YYYY-MM-DD HH24:MI'),
    'kind', m.kind, 'body', m.body, 'sent_at', to_char(m.created_at at time zone 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI'),
    'photo_links', coalesce(m.photo_links, '[]'), 'photo_count', cardinality(m.photos),
    'already_replied', m.replied_at is not null, 'already_moved', m.moves,
    'finished_item', (select jsonb_build_object('id', i.id, 'date', i.date, 'title', i.title, 'subject', i.subject, 'note', i.note, 'steps', i.steps,
                                                'start', to_char(i.start_time, 'HH24:MI'), 'end', to_char(i.end_time, 'HH24:MI'))
                      from public.items i where i.id = m.item_id),
    'today', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'start', to_char(i.start_time, 'HH24:MI'), 'end', to_char(i.end_time, 'HH24:MI'),
                                                          'title', i.title, 'subject', i.subject, 'done', i.done, 'source', i.source)
                                       order by i.start_time nulls last, i.sort_order)
                       from public.items i where i.user_id = m.user_id and i.date = v_today), '[]'),
    'history', coalesce((select jsonb_agg(jsonb_build_object('sent_at', to_char(h.created_at at time zone 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI'),
                                                            'body', h.body, 'reply', h.reply) order by h.created_at)
                         from (select * from public.claude_messages x
                               where x.user_id = m.user_id and x.id <> m.id and x.created_at > now() - interval '2 days'
                               order by x.created_at desc limit 4) h), '[]'));
end;
$$;

-- 予定を前に詰める。p_moves = [{"id": "予定の id", "start": "11:00"}, …](長さはそのまま)
--   ・答案の写真がある「早く終わった」だけ。1つのメッセージで1回だけ
--   ・動かせるのは、終わった予定よりあとの、Claude が入れた・まだ終わっていない・授業ではない予定だけ。早くする方向だけ
--   ・終わった予定の行にはさわらない(集中モードは、元の end_time まで続く)
create or replace function public.claude_pull_forward(p_id uuid, p_moves jsonb) returns jsonb
language plpgsql set search_path to '' as $$
declare
  m        public.claude_messages;
  f        public.items;
  v_now    timestamp := now() at time zone 'Asia/Tokyo';
  v_count  integer;
  v_moves  jsonb;
  v_bad    text;
begin
  select * into m from public.claude_messages where id = p_id for update;
  if m.id is null then raise exception 'メッセージが見つかりません: %', p_id; end if;
  if m.kind <> 'finished' or cardinality(m.photos) = 0 then
    raise exception '予定を詰められるのは、答案の写真がある「早く終わった」だけです';
  end if;
  if m.replied_at is not null or m.moves is not null then raise exception 'このメッセージでは、もう予定を動かしました(または返事ずみです)'; end if;

  select * into f from public.items where id = m.item_id;
  if f.id is null or f.end_time is null or f.date <> v_now::date then raise exception '今日の、終わりの時刻がある予定ではないので、詰められません'; end if;
  if f.end_time <= f.start_time then raise exception '日付をまたぐ予定は、詰められません'; end if;
  if v_now::time < f.start_time or v_now::time >= f.end_time then raise exception '予定の時間(%〜%)の外なので、詰める時間がありません', f.start_time, f.end_time; end if;
  if f.subject in ('生活', '授業', '睡眠', '休憩', '食事', '移動', '自由', '風呂', '家事') then raise exception '勉強の予定ではないので、詰められません'; end if;

  if jsonb_typeof(p_moves) is distinct from 'array' or jsonb_array_length(p_moves) = 0 then raise exception '動かす予定がありません'; end if;
  if (select count(distinct x.id) from jsonb_to_recordset(p_moves) as x(id uuid)) <> jsonb_array_length(p_moves) then
    raise exception '同じ予定が2回入っているか、id がありません';
  end if;

  -- 動かしてよい予定か
  select string_agg(coalesce(i.title, x.id::text), '、') into v_bad
  from jsonb_to_recordset(p_moves) as x(id uuid, start time)
  left join public.items i on i.id = x.id and i.user_id = m.user_id and i.date = f.date
  where i.id is null or i.kind <> 'block' or i.source <> 'claude' or i.done or i.end_time is null or i.end_time <= i.start_time
     or i.subject in ('授業', '睡眠') or i.id = f.id or i.start_time < f.end_time
     or x.start is null or x.start >= i.start_time or x.start < date_trunc('minute', v_now)::time;
  if v_bad is not null then
    raise exception '動かせない予定か、時刻が正しくありません: %(動かせるのは、終わった予定よりあとの、source=claude・未チェックの予定を、今より前にならない範囲で早くすることだけ)', v_bad;
  end if;

  -- 前の時刻を取っておく
  select jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title,
           'from', to_char(i.start_time, 'HH24:MI'), 'to', to_char(x.start, 'HH24:MI')) order by x.start)
  into v_moves
  from jsonb_to_recordset(p_moves) as x(id uuid, start time) join public.items i on i.id = x.id;

  update public.items i set start_time = x.start, end_time = x.start + (i.end_time - i.start_time)
  from jsonb_to_recordset(p_moves) as x(id uuid, start time) where i.id = x.id;
  get diagnostics v_count = row_count;

  -- ほかの予定と重なっていないか(終わった予定とは重なってよい。チェック済みも見ない)。重なっていれば、全部取り消す
  select string_agg(distinct a.title || ' と ' || b.title, '、') into v_bad
  from public.items a
  join jsonb_to_recordset(p_moves) as x(id uuid) on x.id = a.id
  join public.items b on b.user_id = a.user_id and b.date = a.date and b.kind = 'block' and b.id <> a.id and b.id <> f.id
                     and not b.done and b.end_time is not null
                     and a.start_time < b.end_time and b.start_time < a.end_time;
  if v_bad is not null then raise exception '予定が重なるので、取り消しました: %', v_bad; end if;

  update public.claude_messages set moves = v_moves where id = p_id;
  return jsonb_build_object('moved', v_count, 'moves', v_moves);
end;
$$;

-- 返事を書く(アプリに出る)。書き直すと上書きする
create or replace function public.claude_reply(p_id uuid, p_reply text) returns void
language plpgsql set search_path to '' as $$
begin
  if length(trim(coalesce(p_reply, ''))) = 0 then raise exception '返事が空です'; end if;
  update public.claude_messages set reply = trim(p_reply), replied_at = now(), seen_at = null where id = p_id;
  if not found then raise exception 'メッセージが見つかりません: %', p_id; end if;
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['claude_message_claim(uuid, uuid)', 'claude_message_notified(uuid, boolean, jsonb)',
                           'claude_inbox_read(uuid)', 'claude_pull_forward(uuid, jsonb)', 'claude_reply(uuid, text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
grant execute on function public.claude_message_claim(uuid, uuid) to service_role;
grant execute on function public.claude_message_notified(uuid, boolean, jsonb) to service_role;
