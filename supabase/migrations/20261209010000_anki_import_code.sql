-- Anki の移行を「移行用のコード」で行えるようにする
-- (MyStudyApp のログインは「Apple でサインイン」だけで、パスワードが無いため)
--
-- 使いかた:
--   1. Supabase の SQL Editor で  select anki_new_import_code();  を実行
--      → 「ABCD-EF12-3456」のようなコードが出る(24 時間有効)
--   2. Mac で  python3 scripts/anki_migrate/migrate.py  を実行し、そのコードを入れる
-- コードでできるのは、そのユーザーの Anki のデータを「入れる」ことと、数の照らし合わせだけです(消す・カードを読むはできない)。
-- 20261209000000_anki.sql のあとに実行してください。何回実行しても同じ結果になります。

create table if not exists public.anki_import_codes (
  code_hash  text primary key,                 -- コードそのものは保存しない(sha256 だけ)
  user_id    uuid not null references auth.users (id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.anki_import_codes enable row level security;
revoke all on table public.anki_import_codes from public, anon, authenticated;

-- 中身(だれのデータに入れるかを、引数で受け取る版)
create or replace function public.anki_import_rows(p_user uuid, p_kind text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := p_user;
  v_count integer := 0;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'p_rows は配列にしてください';
  end if;

  if p_kind = 'presets' then
    insert into public.anki_presets as p (user_id, anki_id, name, new_per_day, reviews_per_day, learn_steps, relearn_steps,
      desired_retention, fsrs_params, max_interval, leech_threshold, leech_action, bury_new, bury_review, bury_interday,
      new_gather_priority, new_sort_order, review_order, new_mix, interday_learning_mix, raw)
    select v_user, (x->>'anki_id')::bigint, x->>'name', (x->>'new_per_day')::integer, (x->>'reviews_per_day')::integer,
      array(select jsonb_array_elements_text(x->'learn_steps')::double precision),
      array(select jsonb_array_elements_text(x->'relearn_steps')::double precision),
      (x->>'desired_retention')::double precision,
      array(select jsonb_array_elements_text(x->'fsrs_params')::double precision),
      (x->>'max_interval')::integer, (x->>'leech_threshold')::integer, (x->>'leech_action')::integer,
      (x->>'bury_new')::boolean, (x->>'bury_review')::boolean, (x->>'bury_interday')::boolean,
      (x->>'new_gather_priority')::integer, (x->>'new_sort_order')::integer, (x->>'review_order')::integer,
      (x->>'new_mix')::integer, (x->>'interday_learning_mix')::integer, x->'raw'
    from jsonb_array_elements(p_rows) x
    on conflict (user_id, anki_id) do update set
      name = excluded.name, new_per_day = excluded.new_per_day, reviews_per_day = excluded.reviews_per_day,
      learn_steps = excluded.learn_steps, relearn_steps = excluded.relearn_steps,
      desired_retention = excluded.desired_retention, fsrs_params = excluded.fsrs_params,
      max_interval = excluded.max_interval, leech_threshold = excluded.leech_threshold,
      leech_action = excluded.leech_action, bury_new = excluded.bury_new, bury_review = excluded.bury_review,
      bury_interday = excluded.bury_interday, new_gather_priority = excluded.new_gather_priority,
      new_sort_order = excluded.new_sort_order, review_order = excluded.review_order, new_mix = excluded.new_mix,
      interday_learning_mix = excluded.interday_learning_mix, raw = excluded.raw;
    get diagnostics v_count = row_count;

  elsif p_kind = 'decks' then
    insert into public.anki_decks as d (user_id, anki_id, name, preset_id, new_limit, review_limit, raw)
    select v_user, (x->>'anki_id')::bigint, x->>'name',
      (select p.id from public.anki_presets p where p.user_id = v_user and p.anki_id = (x->>'preset_anki_id')::bigint),
      (x->>'new_limit')::integer, (x->>'review_limit')::integer, x->'raw'
    from jsonb_array_elements(p_rows) x
    on conflict (user_id, anki_id) do update set
      name = excluded.name, preset_id = excluded.preset_id, new_limit = excluded.new_limit,
      review_limit = excluded.review_limit, raw = excluded.raw;
    get diagnostics v_count = row_count;

  elsif p_kind = 'notes' then
    insert into public.anki_notes (user_id, anki_id, guid, note_type, fields, tags, sort_field, check_key, created_at)
    select v_user, (x->>'anki_id')::bigint, x->>'guid', x->>'note_type', x->'fields',
      array(select jsonb_array_elements_text(x->'tags')),
      public.anki_plain(x#>>'{fields,Front}'), public.anki_norm(x#>>'{fields,Front}'),
      coalesce((x->>'created_at')::timestamptz, now())
    from jsonb_array_elements(p_rows) x
    on conflict (user_id, anki_id) do nothing;
    get diagnostics v_count = row_count;

  elsif p_kind = 'cards' then
    insert into public.anki_cards as c (user_id, note_id, anki_id, ord, deck_id, stage, suspended, buried_until, flag,
      new_position, due_at, due_day, interval_days, stability, difficulty, desired_retention, decay, last_review_at,
      reps, lapses, learning_step, created_at)
    select v_user,
      (select n.id from public.anki_notes n where n.user_id = v_user and n.anki_id = (x->>'note_anki_id')::bigint),
      (x->>'anki_id')::bigint, (x->>'ord')::integer,
      (select d.id from public.anki_decks d where d.user_id = v_user and d.anki_id = (x->>'deck_anki_id')::bigint),
      x->>'stage', (x->>'suspended')::boolean, (x->>'buried_until')::date, coalesce((x->>'flag')::integer, 0),
      (x->>'new_position')::integer, (x->>'due_at')::timestamptz, (x->>'due_day')::date,
      coalesce((x->>'interval_days')::integer, 0), (x->>'stability')::double precision,
      (x->>'difficulty')::double precision, (x->>'desired_retention')::double precision,
      (x->>'decay')::double precision, (x->>'last_review_at')::timestamptz,
      coalesce((x->>'reps')::integer, 0), coalesce((x->>'lapses')::integer, 0),
      coalesce((x->>'learning_step')::integer, 0), coalesce((x->>'created_at')::timestamptz, now())
    from jsonb_array_elements(p_rows) x
    on conflict (user_id, anki_id) do update set
      deck_id = excluded.deck_id, stage = excluded.stage, suspended = excluded.suspended,
      buried_until = excluded.buried_until, flag = excluded.flag, new_position = excluded.new_position,
      due_at = excluded.due_at, due_day = excluded.due_day, interval_days = excluded.interval_days,
      stability = excluded.stability, difficulty = excluded.difficulty,
      desired_retention = excluded.desired_retention, decay = excluded.decay,
      last_review_at = excluded.last_review_at, reps = excluded.reps, lapses = excluded.lapses,
      learning_step = excluded.learning_step, state_changed_at = now()
    where c.version = 0;
    get diagnostics v_count = row_count;

  elsif p_kind = 'reviews' then
    insert into public.anki_reviews (id, user_id, card_id, anki_card_id, anki_revlog_id, deck_id, reviewed_at, anki_day,
      rating, kind, ms_total, before, after, origin)
    select (x->>'id')::uuid, v_user, c.id, (x->>'anki_card_id')::bigint, (x->>'anki_revlog_id')::bigint, c.deck_id,
      (x->>'reviewed_at')::timestamptz, public.anki_day((x->>'reviewed_at')::timestamptz),
      (x->>'rating')::integer, x->>'kind', (x->>'ms_total')::integer, x->'before', x->'after', 'anki'
    from jsonb_array_elements(p_rows) x
    left join public.anki_cards c on c.user_id = v_user and c.anki_id = (x->>'anki_card_id')::bigint
    on conflict do nothing;
    get diagnostics v_count = row_count;

  else
    raise exception 'p_kind は presets / decks / notes / cards / reviews のどれかにしてください';
  end if;

  insert into public.anki_change_log (user_id, actor, function, args, after)
  values (v_user, 'migrate', 'anki_import', jsonb_build_object('kind', p_kind, 'rows', jsonb_array_length(p_rows)),
          jsonb_build_object('written', v_count));
  return v_count;
end;
$$;

-- 照らし合わせ用: デッキ(p_prefix とその子)の数をまとめて返す
create or replace function public.anki_import_summary_for(p_user uuid, p_prefix text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with dk as (
    select * from public.anki_decks
    where user_id = p_user and (name = p_prefix or name like p_prefix || '::%')
  ), cs as (
    select c.* from public.anki_cards c join dk on dk.id = c.deck_id
  )
  select jsonb_build_object(
    'decks', (select count(*) from dk),
    'notes', (select count(distinct note_id) from cs),
    'cards', (select count(*) from cs),
    'reviews', (select count(*) from public.anki_reviews r join cs on cs.id = r.card_id where r.origin = 'anki'),
    'orphan_reviews', (select count(*) from public.anki_reviews r where r.user_id = p_user and r.card_id is null and r.origin = 'anki'),
    'stages', (select jsonb_object_agg(stage, n) from (select stage, count(*) as n from cs group by stage) s),
    'suspended', (select count(*) from cs where suspended),
    'flags', (select count(*) from cs where flag > 0),
    'with_fsrs', (select count(*) from cs where stability is not null),
    'by_deck', (select jsonb_object_agg(dk.name, (select count(*) from cs where cs.deck_id = dk.id)) from dk),
    'due', (select jsonb_object_agg(d::text, n) from (
              select greatest(due_day, public.anki_day(now())) as d, count(*) as n from cs
              where stage = 'review' and not suspended and due_day < public.anki_day(now()) + 30 group by 1) s),
    'positions', (select jsonb_build_object('min', min(new_position), 'max', max(new_position)) from cs where stage = 'new'));
$$;

-- ログインした本人用(前と同じ使い方)
create or replace function public.anki_import(p_kind text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'ログインしてください';
  end if;
  return public.anki_import_rows(auth.uid(), p_kind, p_rows);
end;
$$;

create or replace function public.anki_import_summary(p_prefix text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select public.anki_import_summary_for(auth.uid(), p_prefix);
$$;

-- 移行用のコードをつくる(SQL Editor で実行する。ユーザーが 1 人なら、そのユーザーの分)
create or replace function public.anki_new_import_code(p_user_id uuid default null, p_hours integer default 24)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := p_user_id;
  v_raw  text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
  v_code text;
begin
  if v_user is null then
    if (select count(*) from auth.users) <> 1 then
      raise exception 'ユーザーが 1 人ではありません。select anki_new_import_code(''ユーザーのid''); のように指定してください';
    end if;
    select id into v_user from auth.users;
  end if;
  v_code := substr(v_raw, 1, 4) || '-' || substr(v_raw, 5, 4) || '-' || substr(v_raw, 9, 4);
  delete from public.anki_import_codes where expires_at < now();
  insert into public.anki_import_codes (code_hash, user_id, expires_at)
  values (encode(sha256(convert_to(v_code, 'UTF8')), 'hex'), v_user, now() + make_interval(hours => p_hours));
  return v_code;
end;
$$;

-- コードから、だれのデータかを決める(まちがい・期限切れはエラー)
create or replace function public.anki_import_code_user(p_code text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  select c.user_id into v_user from public.anki_import_codes c
  where c.code_hash = encode(sha256(convert_to(upper(btrim(coalesce(p_code, ''))), 'UTF8')), 'hex')
    and c.expires_at > now();
  if v_user is null then
    raise exception '移行用のコードがちがうか、期限(24 時間)が切れています。SQL Editor で select anki_new_import_code(); を実行して、新しいコードを出してください';
  end if;
  return v_user;
end;
$$;

-- 移行スクリプトが使う関数(コードつき)
create or replace function public.anki_import_with_code(p_code text, p_kind text, p_rows jsonb)
returns integer
language sql
security definer
set search_path = ''
as $$
  select public.anki_import_rows(public.anki_import_code_user(p_code), p_kind, p_rows);
$$;

create or replace function public.anki_import_summary_with_code(p_code text, p_prefix text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select public.anki_import_summary_for(public.anki_import_code_user(p_code), p_prefix);
$$;

-- 中で使うだけの関数は、外から呼べないようにする
revoke all on function public.anki_import_rows(uuid, text, jsonb) from public, anon, authenticated;
revoke all on function public.anki_import_summary_for(uuid, text) from public, anon, authenticated;
revoke all on function public.anki_new_import_code(uuid, integer) from public, anon, authenticated;
revoke all on function public.anki_import_code_user(text) from public, anon, authenticated;
revoke all on function public.anki_import(text, jsonb) from public, anon;
grant execute on function public.anki_import(text, jsonb) to authenticated;
revoke all on function public.anki_import_summary(text) from public, anon;
grant execute on function public.anki_import_summary(text) to authenticated;
-- コードつきの関数は、ログインしていなくても呼べる(コードが正しいときだけ動く)
revoke all on function public.anki_import_with_code(text, text, jsonb) from public;
grant execute on function public.anki_import_with_code(text, text, jsonb) to anon, authenticated;
revoke all on function public.anki_import_summary_with_code(text, text) from public;
grant execute on function public.anki_import_summary_with_code(text, text) to anon, authenticated;
