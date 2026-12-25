-- =====================================================================
-- 1. study_prefs: 「何時に1日を終えたいか」などの設定(iPhone・iPad・Claude で同じ値にする)
-- 2. connector_tokens: 「あなた専用のURL」でつないだ AI(Claude・ChatGPT など)が、予定と記録を読み書きするための鍵
--
-- 今あるテーブルは変えない(足すだけ)。
-- =====================================================================

create table if not exists public.study_prefs (
  user_id         uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  day_end_minutes integer check (day_end_minutes between 0 and 1800),   -- 1日を終えたい時刻(0時からの分。22:00 = 1320)
  wake_minutes    integer check (wake_minutes between 0 and 1439),      -- 起きる時刻
  daily_minutes   integer check (daily_minutes between 0 and 1440),     -- 1日に使いたい時間(分)
  day_ends        jsonb not null default '{}' check (jsonb_typeof(day_ends) = 'object'),  -- その日だけの終わり {"2026-12-26": 1320}
  updated_at      timestamptz not null default now()
);
comment on table public.study_prefs is '1日の終わりの目標など。アプリが書く。Claude は connector_set_day_end で書く';

alter table public.study_prefs enable row level security;
drop policy if exists "自分の設定だけ" on public.study_prefs;
create policy "自分の設定だけ" on public.study_prefs for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke all on public.study_prefs from anon;
grant select, insert, update, delete on public.study_prefs to authenticated;

-- ---------------------------------------------------------------------
-- 鍵。鍵そのものは残さず、計算した値(SHA-256)だけを残す(表を見られても、URL は作れない)
create table if not exists public.connector_tokens (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  token_hash   bytea not null unique,
  created_at   timestamptz not null default now(),
  last_used_at timestamptz
);
comment on table public.connector_tokens is 'AI をつなぐ URL の鍵(ハッシュだけ)。1人1つ。アプリからは関数でだけ触る';
alter table public.connector_tokens enable row level security;   -- 決まり(policy)が無い = アプリからは直接読めない
revoke all on public.connector_tokens from anon, authenticated;

-- 新しい鍵を作る(前の鍵は使えなくなる)。鍵そのものを返すのは、この1回だけ
create or replace function public.create_connector_token() returns text
language plpgsql security definer set search_path to '' as $$
declare
  v_user  uuid := auth.uid();
  v_token text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if v_user is null then raise exception 'ログインしてください'; end if;
  insert into public.connector_tokens (user_id, token_hash) values (v_user, sha256(convert_to(v_token, 'UTF8')))
  on conflict (user_id) do update set token_hash = excluded.token_hash, created_at = now(), last_used_at = null;
  return v_token;
end;
$$;

-- つながっているか(last_used_at が入っていれば、AI が一度は使った)
create or replace function public.connector_status()
returns table (created_at timestamptz, last_used_at timestamptz)
language sql stable security definer set search_path to '' as $$
  select t.created_at, t.last_used_at from public.connector_tokens t where t.user_id = auth.uid();
$$;

-- 切る(URL が使えなくなる)
create or replace function public.revoke_connector_token() returns void
language sql security definer set search_path to '' as $$
  delete from public.connector_tokens where user_id = auth.uid();
$$;

revoke all on function public.create_connector_token() from public, anon;
revoke all on function public.connector_status() from public, anon;
revoke all on function public.revoke_connector_token() from public, anon;
grant execute on function public.create_connector_token() to authenticated;
grant execute on function public.connector_status() to authenticated;
grant execute on function public.revoke_connector_token() to authenticated;

-- ---------------------------------------------------------------------
-- ここから下は、Edge Function(mystudy-mcp)と SQL のコネクタだけが呼ぶ(アプリからは呼べない)

-- 鍵 → だれか(無ければ null)。使った時刻も残す
create or replace function public.connector_user(p_token text) returns uuid
language sql set search_path to '' as $$
  update public.connector_tokens set last_used_at = now()
  where token_hash = sha256(convert_to(coalesce(p_token, ''), 'UTF8'))
  returning user_id;
$$;

-- 予定を読む(62日まで)
create or replace function public.connector_plan(p_user_id uuid, p_from date, p_to date) returns jsonb
language plpgsql stable set search_path to '' as $$
begin
  if p_to < p_from or p_to - p_from > 61 then raise exception '日付の範囲は、62日までにしてください'; end if;
  return jsonb_build_object(
    'now', to_char(now() at time zone 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI'),
    'settings', (select jsonb_build_object('day_end_minutes', s.day_end_minutes, 'wake_minutes', s.wake_minutes,
                                           'daily_minutes', s.daily_minutes, 'day_ends', s.day_ends)
                 from public.study_prefs s where s.user_id = p_user_id),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', d.date, 'goal', d.goal, 'reflection', d.reflection,
                                                          'target_minutes', d.target_minutes) order by d.date)
                      from public.days d where d.user_id = p_user_id and d.date between p_from and p_to), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object(
                         'id', i.id, 'date', i.date, 'kind', i.kind,
                         'start_time', to_char(i.start_time, 'HH24:MI'), 'end_time', to_char(i.end_time, 'HH24:MI'),
                         'title', i.title, 'subject', i.subject, 'note', i.note, 'done', i.done,
                         'actual_minutes', i.actual_minutes, 'source', i.source)
                         order by i.date, i.start_time nulls last, i.sort_order)
                       from public.items i where i.user_id = p_user_id and i.date between p_from and p_to), '[]'));
end;
$$;

-- 実際の時間(タイマーの区間)を読む
create or replace function public.connector_records(p_user_id uuid, p_from date, p_to date) returns jsonb
language plpgsql stable set search_path to '' as $$
begin
  if p_to < p_from or p_to - p_from > 61 then raise exception '日付の範囲は、62日までにしてください'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'title', s.title, 'subject', s.subject,
      'start', to_char(s.started_at at time zone 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI'),
      'end', to_char(s.ended_at at time zone 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI'),
      'minutes', s.minutes, 'end_reason', s.end_reason) order by s.started_at)
    from public.study_sessions s
    where s.user_id = p_user_id
      and s.started_at >= (p_from::timestamp at time zone 'Asia/Tokyo')
      and s.started_at < ((p_to + 1)::timestamp at time zone 'Asia/Tokyo')), '[]');
end;
$$;

-- 予定を入れ直す。決まり(今日以降だけ・チェック済みと手で直した予定は残す)は replace_plan のまま。
-- replace_plan は auth.users を読むが、service_role には読む権限が無いので、作った人(postgres)の権限で動かす
create or replace function public.connector_replace_plan(p_user_id uuid, p_date date, p_goal text, p_items jsonb)
returns table (deleted_count integer, inserted_count integer)
language sql security definer set search_path to '' as $$
  select * from public.replace_plan(p_user_id, p_date, p_goal, p_items);
$$;

-- 1日を終えたい時刻を決める(p_date を入れると、その日だけ)
create or replace function public.connector_set_day_end(p_user_id uuid, p_minutes integer, p_date date default null) returns void
language plpgsql set search_path to '' as $$
begin
  if p_minutes is null or p_minutes not between 0 and 1800 then raise exception '時刻が正しくありません'; end if;
  if p_date is null then
    insert into public.study_prefs (user_id, day_end_minutes) values (p_user_id, p_minutes)
    on conflict (user_id) do update set day_end_minutes = excluded.day_end_minutes, updated_at = now();
  else
    insert into public.study_prefs (user_id, day_ends) values (p_user_id, jsonb_build_object(p_date::text, p_minutes))
    on conflict (user_id) do update set day_ends = public.study_prefs.day_ends || excluded.day_ends, updated_at = now();
  end if;
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['connector_user(text)', 'connector_plan(uuid, date, date)', 'connector_records(uuid, date, date)',
                           'connector_replace_plan(uuid, date, text, jsonb)', 'connector_set_day_end(uuid, integer, date)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
