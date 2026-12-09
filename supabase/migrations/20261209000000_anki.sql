-- =====================================================================
-- アプリの中の Anki(暗記カード)
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ。2回実行してもこわれません)
--
-- ・今あるテーブルは一切変えません。Anki 用のテーブルは名前が anki_ で始まります。
-- ・アプリ(ログインした本人)は、読むことと、答えた記録を送る関数(anki_submit_reviews)だけができます。
-- ・チャットの Claude は、anki_ で始まる関数を select で呼びます(テーブルに直接書かない)。
-- ・答えた記録(anki_reviews)は、消すことも書きかえることもできません。
-- =====================================================================

create extension if not exists pg_trgm with schema extensions;

-- ---------------------------------------------------------------------
-- 1. テーブル
-- ---------------------------------------------------------------------

-- プリセット(デッキの設定のまとまり)
create table if not exists public.anki_presets (
  id                    uuid primary key default gen_random_uuid(),
  user_id               uuid not null default auth.uid() references auth.users (id) on delete cascade,
  anki_id               bigint,
  name                  text not null,
  new_per_day           integer not null default 20,
  reviews_per_day       integer not null default 200,
  learn_steps           double precision[] not null default '{1,10}',   -- 学習ステップ(分)
  relearn_steps         double precision[] not null default '{10}',     -- 再学習ステップ(分)
  desired_retention     double precision not null default 0.9,          -- 目標の想起率
  fsrs_params           double precision[] not null default '{}',       -- 空なら FSRS-6 の既定の値
  max_interval          integer not null default 36500,
  leech_threshold       integer not null default 8,
  leech_action          integer not null default 1,                     -- 0 = 一時停止、1 = タグだけ
  bury_new              boolean not null default false,
  bury_review           boolean not null default false,
  bury_interday         boolean not null default false,
  new_gather_priority   integer not null default 0,                     -- 0 = デッキ順、1 = 位置の小さい順
  new_sort_order        integer not null default 0,
  review_order          integer not null default 0,
  new_mix               integer not null default 0,                     -- 0 = 復習と混ぜる、1 = 復習のあと、2 = 復習の前
  interday_learning_mix integer not null default 0,
  raw                   jsonb,                                          -- Anki の設定の全部
  updated_at            timestamptz not null default now(),
  unique (user_id, anki_id)
);

-- デッキ
create table if not exists public.anki_decks (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  anki_id      bigint,
  name         text not null,              -- "鑑定評価基準::完璧に覚える系::総論5章"
  preset_id    uuid references public.anki_presets (id),
  new_limit    integer,                    -- このデッキだけの新規の上限(null = プリセットどおり)
  review_limit integer,
  raw          jsonb,
  updated_at   timestamptz not null default now(),
  unique (user_id, anki_id),
  unique (user_id, name)
);

-- ノート(覚えたい情報 1 件)
create table if not exists public.anki_notes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  anki_id     bigint,
  guid        text,
  note_type   text not null default 'Basic+++',   -- 'Basic+++'(表→裏)/ 'Basic (and reversed card)'(表→裏と裏→表)
  fields      jsonb not null,                      -- {"Front":"…","Back":"…"}(HTML)
  tags        text[] not null default '{}',
  sort_field  text not null default '',            -- 表を HTML なしにしたもの
  check_key   text not null default '',            -- 重複チェック用(表をならしたもの)
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,                         -- 消したら日時を入れる(行は消さない)
  unique (user_id, anki_id),
  constraint anki_notes_fields_check check (jsonb_typeof(fields) = 'object')
);

-- カード(出題される 1 枚)
create table if not exists public.anki_cards (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  note_id           uuid not null references public.anki_notes (id),
  anki_id           bigint,
  ord               integer not null default 0,          -- 0 = 表→裏、1 = 裏→表
  deck_id           uuid not null references public.anki_decks (id),
  stage             text not null default 'new',
  suspended         boolean not null default false,
  buried_until      date,                                -- この日(Anki の日)まで出さない
  flag              integer not null default 0,
  new_position      integer,                             -- 新規の出す順番
  due_at            timestamptz,                         -- 学習中・再学習: 次に出す時刻
  due_day           date,                                -- 復習: 次に出す日(Anki の日 = 4:00 区切り)
  interval_days     integer not null default 0,
  stability         double precision,                    -- FSRS の安定度 S(日)
  difficulty        double precision,                    -- FSRS の難しさ D(1〜10)
  desired_retention double precision,
  decay             double precision,
  last_review_at    timestamptz,
  reps              integer not null default 0,
  lapses            integer not null default 0,          -- 忘れた回数
  learning_step     integer not null default 0,          -- 学習中・再学習の何番目のステップか
  version           integer not null default 0,          -- 状態を変えるたびに +1(0 = 移したまま)
  state_changed_at  timestamptz not null default now(),  -- 状態を最後に変えた時刻(古い記録で上書きしないため)
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  unique (user_id, anki_id),
  unique (note_id, ord),
  constraint anki_cards_stage_check check (stage in ('new', 'learning', 'review', 'relearning'))
);
create index if not exists anki_cards_user_idx on public.anki_cards (user_id, deck_id);

-- 答えのキーワード(合否の判定に使う)
create table if not exists public.anki_card_keywords (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id    uuid not null references public.anki_cards (id),
  text       text not null,
  aliases    text[] not null default '{}',   -- 言いかえで OK なもの
  match      text not null default 'normal', -- normal = 読み・言いかえ・AI でも探す / exact = 字が同じときだけ
  required   boolean not null default true,  -- false = 抜けても「もう一度」にしない
  sort_order integer not null default 0,
  source     text not null default 'claude',
  updated_at timestamptz not null default now(),
  constraint anki_card_keywords_match_check check (match in ('normal', 'exact'))
);
create index if not exists anki_card_keywords_card_idx on public.anki_card_keywords (card_id);

-- キーワードを変えた履歴
create table if not exists public.anki_keyword_history (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  card_id    uuid not null references public.anki_cards (id),
  changed_at timestamptz not null default now(),
  changed_by text not null,
  before     jsonb,
  after      jsonb
);

-- 答えた記録(1 回答えるごとに 1 行。消さない・書きかえない)
create table if not exists public.anki_reviews (
  id                uuid primary key,                    -- 端末で作る(同じ記録を 2 回送っても 1 行)
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id           uuid references public.anki_cards (id),   -- Anki で消したカードの昔の記録は null
  anki_card_id      bigint,
  anki_revlog_id    bigint,
  deck_id           uuid references public.anki_decks (id),
  reviewed_at       timestamptz not null,
  anki_day          date not null,                       -- 日本時間で 4:00 区切りの日付
  front_snapshot    text,                                -- そのときの表・裏(あとでカードを直しても分かるように)
  back_snapshot     text,
  typed_text        text,                                -- 打ちこんだ文の全部
  keyword_results   jsonb,                               -- [{keyword, found, method, evidence}]
  missing_keywords  text[] not null default '{}',
  used_ai           boolean not null default false,
  auto_rating       integer,                             -- 自動判定(1〜4。判定しなかったら null)
  rating            integer not null,                    -- 確定したボタン(1 もう一度 / 2 難しい / 3 正解 / 4 簡単。0 = 手で日付を変えた)
  overridden        boolean not null default false,      -- 判定を手で直したか
  ms_to_first_input integer,
  ms_to_check       integer,
  ms_answer_shown   integer,
  ms_total          integer,                             -- 合計の時間(ミリ秒。上限で切らない。Anki から移した分は 20 秒で切られている)
  ms_background     integer,
  insert_events     integer,                             -- まとめて入った文字のかたまりの数(音声入力・貼り付け)
  largest_insert    integer,                             -- いちばん大きいかたまりの文字数
  typed_chars       integer,
  final_chars       integer,
  deleted_chars     integer,
  kind              text not null,                       -- learn / review / relearn / filtered / manual / reschedule / undo
  before            jsonb,
  after             jsonb,
  device            text,
  offline           boolean not null default false,
  app_version       text,
  origin            text not null default 'app',         -- app / anki / claude_quiz / claude
  note              text,
  undoes_review_id  uuid,
  created_at        timestamptz not null default now(),
  constraint anki_reviews_rating_check check (rating between 0 and 4),
  constraint anki_reviews_kind_check check (kind in ('learn', 'review', 'relearn', 'filtered', 'manual', 'reschedule', 'undo')),
  constraint anki_reviews_origin_check check (origin in ('app', 'anki', 'claude_quiz', 'claude'))
);
create index if not exists anki_reviews_user_day_idx on public.anki_reviews (user_id, anki_day);
create index if not exists anki_reviews_card_idx on public.anki_reviews (card_id, reviewed_at);
create unique index if not exists anki_reviews_revlog_idx on public.anki_reviews (user_id, anki_revlog_id);

-- チャットの Claude・移行スクリプトが変えたことの記録(あとで取り消せるように)
create table if not exists public.anki_change_log (
  id        bigint generated always as identity primary key,
  user_id   uuid not null references auth.users (id) on delete cascade,
  at        timestamptz not null default now(),
  actor     text not null,       -- claude / migrate / app
  function  text not null,
  args      jsonb,
  before    jsonb,
  after     jsonb
);

-- updated_at を自動で新しくする
drop trigger if exists anki_presets_set_updated_at on public.anki_presets;
create trigger anki_presets_set_updated_at before update on public.anki_presets
  for each row execute function public.set_updated_at();
drop trigger if exists anki_decks_set_updated_at on public.anki_decks;
create trigger anki_decks_set_updated_at before update on public.anki_decks
  for each row execute function public.set_updated_at();
drop trigger if exists anki_notes_set_updated_at on public.anki_notes;
create trigger anki_notes_set_updated_at before update on public.anki_notes
  for each row execute function public.set_updated_at();
drop trigger if exists anki_cards_set_updated_at on public.anki_cards;
create trigger anki_cards_set_updated_at before update on public.anki_cards
  for each row execute function public.set_updated_at();
drop trigger if exists anki_card_keywords_set_updated_at on public.anki_card_keywords;
create trigger anki_card_keywords_set_updated_at before update on public.anki_card_keywords
  for each row execute function public.set_updated_at();

-- 答えた記録は消せない・書きかえられない(安全装置)
create or replace function public.anki_reviews_protect()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception '答えた記録(anki_reviews)は消したり書きかえたりできません。取り消しは「取り消し」の行を足して表します。';
end;
$$;
drop trigger if exists anki_reviews_protect on public.anki_reviews;
create trigger anki_reviews_protect before update or delete on public.anki_reviews
  for each row execute function public.anki_reviews_protect();

-- 読む権限(アプリはログインした本人の行だけ読める。書くのは関数だけ)
do $$
declare
  t text;
begin
  foreach t in array array['anki_presets', 'anki_decks', 'anki_notes', 'anki_cards',
                           'anki_card_keywords', 'anki_keyword_history', 'anki_reviews', 'anki_change_log'] loop
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "%s: 自分の行だけ読む" on public.%I', t, t);
    execute format('create policy "%s: 自分の行だけ読む" on public.%I for select to authenticated using ((select auth.uid()) = user_id)', t, t);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 2. 小さな道具
-- ---------------------------------------------------------------------

-- Anki の「日」(日本時間で朝 4:00 に切りかわる)
create or replace function public.anki_day(p_at timestamptz)
returns date
language sql
immutable
set search_path = ''
as $$
  select ((p_at at time zone 'Asia/Tokyo') - interval '4 hours')::date;
$$;

-- HTML を消して、ただの文字にする
create or replace function public.anki_plain(p_html text)
returns text
language sql
immutable
set search_path = ''
as $$
  select btrim(regexp_replace(
           replace(replace(replace(replace(replace(replace(
             regexp_replace(regexp_replace(coalesce(p_html, ''), '<(br|/div|/p|hr)[^>]*>', ' ', 'gi'), '<[^>]*>', '', 'g'),
             '&nbsp;', ' '), '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&#39;', ''''), '&amp;', '&'),
           '\s+', ' ', 'g'));
$$;

-- 比べるためにならす(全角半角をそろえる・空白と記号を消す・カタカナをひらがなに・英字を小文字に)
create or replace function public.anki_norm(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
  select translate(
           regexp_replace(lower(normalize(public.anki_plain(p_text), nfkc)),
                          '[[:space:]、。,.・「」『』()（）【】〔〕\[\]{}〈〉《》"''“”‘’!?！？:;：；…/／\\-]', '', 'g'),
           'ァアィイゥウェエォオカガキギクグケゲコゴサザシジスズセゼソゾタダチヂッツヅテデトドナニヌネノハバパヒビピフブプヘベペホボポマミムメモャヤュユョヨラリルレロヮワヰヱヲンヴヵヶ',
           'ぁあぃいぅうぇえぉおかがきぎくぐけげこごさざしじすずせぜそぞただちぢっつづてでとどなにぬねのはばぱひびぴふぶぷへべぺほぼぽまみむめもゃやゅゆょよらりるれろゎわゐゑをんゔゕゖ');
$$;

-- 今思い出せる確率 R(FSRS-6 の忘れ方の曲線)
create or replace function public.anki_retrievability(p_stability double precision, p_decay double precision,
                                                      p_last_review timestamptz, p_at timestamptz default now())
returns double precision
language sql
immutable
set search_path = ''
as $$
  select case
    when p_stability is null or p_stability <= 0 or p_last_review is null then null
    else power(1 + (power(0.9, 1 / -coalesce(p_decay, 0.1542)) - 1)
                   * greatest(public.anki_day(p_at) - public.anki_day(p_last_review), 0) / p_stability,
               -coalesce(p_decay, 0.1542))
  end;
$$;

-- user_id があるか確かめる(チャットの Claude の関数で使う)
create or replace function public.anki_check_user(p_user_id uuid)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_user_id is null or not exists (select 1 from auth.users where id = p_user_id) then
    raise exception 'user_id が見つかりません: %(FOR_CLAUDE.md の 2 章の方法で調べてください)', p_user_id;
  end if;
end;
$$;

-- カードの状態を jsonb にする(記録の before / after に使う)
create or replace function public.anki_card_state(p_card public.anki_cards)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'stage', p_card.stage, 'suspended', p_card.suspended, 'due_at', p_card.due_at, 'due_day', p_card.due_day,
    'interval_days', p_card.interval_days, 'stability', p_card.stability, 'difficulty', p_card.difficulty,
    'last_review_at', p_card.last_review_at, 'reps', p_card.reps, 'lapses', p_card.lapses,
    'learning_step', p_card.learning_step, 'new_position', p_card.new_position, 'buried_until', p_card.buried_until);
$$;

-- ---------------------------------------------------------------------
-- 3. アプリが答えた記録を送る関数(ログインした本人だけ)
-- ---------------------------------------------------------------------
-- p_reviews: [{ "id": "…", "card_id": "…", "reviewed_at": "…", "rating": 3, "kind": "review",
--               "after": {カードの新しい状態}, "add_tags": ["leech"], …(anki_reviews の列)}]
-- ・同じ id の記録は 2 回目以降は何もしない
-- ・カードの状態は、その記録が「最後に状態を変えた時刻」より新しいときだけ書きかえる
--   (オフラインの古い記録や、チャットの Claude があとで変えた出題日を、上書きしない)
create or replace function public.anki_submit_reviews(p_reviews jsonb)
returns table (review_id uuid, inserted boolean, applied boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
  r       jsonb;
  v_id    uuid;
  v_card  public.anki_cards;
  v_at    timestamptz;
  v_after jsonb;
  v_ins   boolean;
  v_app   boolean;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if jsonb_typeof(p_reviews) <> 'array' then
    raise exception 'p_reviews は配列にしてください';
  end if;
  for r in select * from jsonb_array_elements(p_reviews) loop
    v_id := (r->>'id')::uuid;
    v_at := (r->>'reviewed_at')::timestamptz;
    v_card := null;
    if r->>'card_id' is not null then
      select * into v_card from public.anki_cards c where c.id = (r->>'card_id')::uuid and c.user_id = v_user;
      if v_card.id is null then
        raise exception 'カードが見つかりません: %', r->>'card_id';
      end if;
    end if;

    insert into public.anki_reviews (
      id, user_id, card_id, anki_card_id, deck_id, reviewed_at, anki_day, front_snapshot, back_snapshot,
      typed_text, keyword_results, missing_keywords, used_ai, auto_rating, rating, overridden,
      ms_to_first_input, ms_to_check, ms_answer_shown, ms_total, ms_background, insert_events, largest_insert,
      typed_chars, final_chars, deleted_chars, kind, before, after, device, offline, app_version, origin, note,
      undoes_review_id)
    values (
      v_id, v_user, v_card.id, v_card.anki_id, coalesce((r->>'deck_id')::uuid, v_card.deck_id), v_at,
      public.anki_day(v_at), r->>'front_snapshot', r->>'back_snapshot',
      r->>'typed_text', r->'keyword_results',
      case when jsonb_typeof(r->'missing_keywords') = 'array'
           then coalesce((select array_agg(x) from jsonb_array_elements_text(r->'missing_keywords') x), '{}')
           else '{}' end,
      coalesce((r->>'used_ai')::boolean, false), (r->>'auto_rating')::integer, (r->>'rating')::integer,
      coalesce((r->>'overridden')::boolean, false),
      (r->>'ms_to_first_input')::integer, (r->>'ms_to_check')::integer, (r->>'ms_answer_shown')::integer,
      (r->>'ms_total')::integer, (r->>'ms_background')::integer, (r->>'insert_events')::integer,
      (r->>'largest_insert')::integer, (r->>'typed_chars')::integer, (r->>'final_chars')::integer,
      (r->>'deleted_chars')::integer, r->>'kind', r->'before', r->'after', r->>'device',
      coalesce((r->>'offline')::boolean, false), r->>'app_version', 'app', r->>'note',
      (r->>'undoes_review_id')::uuid)
    on conflict (id) do nothing;
    v_ins := found;
    v_app := false;

    v_after := r->'after';
    if v_ins and v_card.id is not null and v_after is not null and jsonb_typeof(v_after) = 'object'
       and v_at >= v_card.state_changed_at then
      update public.anki_cards c set
        stage          = coalesce(v_after->>'stage', c.stage),
        due_at         = (v_after->>'due_at')::timestamptz,
        due_day        = (v_after->>'due_day')::date,
        interval_days  = coalesce((v_after->>'interval_days')::integer, c.interval_days),
        stability      = (v_after->>'stability')::double precision,
        difficulty     = (v_after->>'difficulty')::double precision,
        last_review_at = (v_after->>'last_review_at')::timestamptz,
        reps           = coalesce((v_after->>'reps')::integer, c.reps),
        lapses         = coalesce((v_after->>'lapses')::integer, c.lapses),
        learning_step  = coalesce((v_after->>'learning_step')::integer, c.learning_step),
        suspended      = coalesce((v_after->>'suspended')::boolean, c.suspended),
        buried_until   = case when v_after ? 'buried_until' then (v_after->>'buried_until')::date else c.buried_until end,
        version        = c.version + 1,
        state_changed_at = v_at
      where c.id = v_card.id;
      v_app := true;
    end if;

    -- リーチなどのタグを足す
    if v_ins and v_card.id is not null and jsonb_typeof(r->'add_tags') = 'array' then
      update public.anki_notes n set tags = (
        select array_agg(distinct t order by t) from unnest(n.tags || array(select jsonb_array_elements_text(r->'add_tags'))) t)
      where n.id = v_card.note_id;
    end if;

    review_id := v_id;
    inserted := v_ins;
    applied := v_app;
    return next;
  end loop;
end;
$$;

revoke all on function public.anki_submit_reviews(jsonb) from public, anon;
grant execute on function public.anki_submit_reviews(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 4. 検索(Anki の検索の書き方)
-- ---------------------------------------------------------------------
-- 使える書き方: deck:名前  tag:名前  is:new / learn / review / due / suspended / buried
--   prop:ivl>10  prop:due<=0  prop:reps>5  prop:lapses>=3  prop:d>0.8(難しさ 0〜1)  prop:s>30  prop:r<0.9
--   rated:7(7 日以内に答えた) rated:7:1(7 日以内に「もう一度」)  added:3(3 日以内に足した)
--   flag:1  note:Basic+++  "文字"(表・裏の中の文字)  -で始めると「〜でない」  or  ( )
--   名前の * は「なんでも」。何も書かないと全部
create or replace function public.anki_search_condition(p_query text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  m       text[];
  tok     text;
  neg     boolean;
  cond    text;
  result  text := '';
  need_op boolean := false;
  k       text;
  v       text;
  op      text;
  num     text;
  today   text := 'public.anki_day(now())';
begin
  for m in select regexp_matches(coalesce(p_query, ''), '(-?)("[^"]*"|\(|\)|[^\s()]+)', 'g') loop
    neg := m[1] = '-';
    tok := m[2];
    if tok = '(' then
      if need_op then result := result || ' and '; end if;
      result := result || '(';
      need_op := false;
      continue;
    elsif tok = ')' then
      result := result || ')';
      need_op := true;
      continue;
    elsif lower(tok) = 'or' then
      result := result || ' or ';
      need_op := false;
      continue;
    elsif lower(tok) = 'and' then
      continue;
    end if;

    if left(tok, 1) = '"' then
      v := trim(both '"' from tok);
      cond := format('(n.sort_field ilike %L or public.anki_plain(n.fields::text) ilike %L)', '%' || v || '%', '%' || v || '%');
    elsif position(':' in tok) > 0 then
      k := lower(split_part(tok, ':', 1));
      v := substr(tok, length(k) + 2);
      if k = 'deck' then
        v := replace(v, '*', '%');
        cond := format('(d.name ilike %L or d.name ilike %L)', v, v || '::%');
      elsif k = 'tag' then
        v := replace(v, '*', '%');
        cond := format('exists (select 1 from unnest(n.tags) t where t ilike %L or t ilike %L)', v, v || '::%');
      elsif k = 'note' then
        cond := format('n.note_type ilike %L', replace(v, '*', '%'));
      elsif k = 'flag' then
        cond := format('c.flag = %s', v::integer);
      elsif k = 'is' then
        cond := case lower(v)
          when 'new' then 'c.stage = ''new'''
          when 'learn' then 'c.stage in (''learning'', ''relearning'')'
          when 'review' then 'c.stage in (''review'', ''relearning'')'
          when 'due' then format('((c.stage = ''review'' and c.due_day <= %s) or (c.stage in (''learning'', ''relearning'') and c.due_at <= now()))', today)
          when 'suspended' then 'c.suspended'
          when 'buried' then format('(c.buried_until is not null and c.buried_until >= %s)', today)
          else null end;
        if cond is null then
          raise exception 'is:% は使えません(new / learn / review / due / suspended / buried)', v;
        end if;
      elsif k = 'prop' then
        m := regexp_match(v, '^([a-z]+)(>=|<=|!=|>|<|=)(-?[0-9.]+)$');
        if m is null then
          raise exception 'prop の書き方がちがいます: %(例 prop:ivl>10、prop:d>0.8)', tok;
        end if;
        op := m[2];
        num := m[3];
        cond := case m[1]
          when 'ivl' then format('c.interval_days %s %s', op, num)
          when 'due' then format('(c.due_day - %s) %s %s', today, op, num)
          when 'reps' then format('c.reps %s %s', op, num)
          when 'lapses' then format('c.lapses %s %s', op, num)
          when 'd' then format('((c.difficulty - 1) / 9) %s %s', op, num)
          when 's' then format('c.stability %s %s', op, num)
          when 'r' then format('public.anki_retrievability(c.stability, c.decay, c.last_review_at) %s %s', op, num)
          when 'pos' then format('c.new_position %s %s', op, num)
          else null end;
        if cond is null then
          raise exception 'prop:% は使えません(ivl / due / reps / lapses / d / s / r / pos)', m[1];
        end if;
      elsif k = 'rated' then
        m := regexp_match(v, '^([0-9]+)(:([0-4]))?$');
        if m is null then
          raise exception 'rated の書き方がちがいます: %(例 rated:7、rated:7:1)', tok;
        end if;
        cond := format('exists (select 1 from public.anki_reviews rv where rv.card_id = c.id and rv.kind <> ''undo'' and rv.rating > 0 and rv.anki_day > %s - %s%s)',
                       today, m[1], case when m[3] is null then '' else format(' and rv.rating = %s', m[3]) end);
      elsif k = 'added' then
        cond := format('public.anki_day(n.created_at) > %s - %s', today, v::integer);
      else
        -- 「Front:文字」のようなフィールドの指定
        cond := format('public.anki_plain(n.fields->>%L) ilike %L', split_part(tok, ':', 1), replace(v, '*', '%'));
      end if;
    else
      cond := format('(n.sort_field ilike %L or public.anki_plain(n.fields::text) ilike %L)', '%' || tok || '%', '%' || tok || '%');
    end if;

    if need_op then result := result || ' and '; end if;
    result := result || case when neg then 'not ' else '' end || cond;
    need_op := true;
  end loop;
  return case when result = '' then 'true' else result end;
end;
$$;

-- 検索して、カードの中身と状態を返す
create or replace function public.anki_search(p_user_id uuid, p_query text default '', p_limit integer default 50)
returns table (card_id uuid, note_id uuid, deck text, front text, back text, tags text[], stage text, suspended boolean,
               due_day date, due_at timestamptz, interval_days integer, stability double precision,
               difficulty double precision, retrievability double precision, reps integer, lapses integer,
               new_position integer, keywords text[])
language plpgsql
stable
set search_path = ''
as $$
begin
  perform public.anki_check_user(p_user_id);
  return query execute format(
    'select c.id, n.id, d.name, public.anki_plain(n.fields->>''Front''), public.anki_plain(n.fields->>''Back''), n.tags,
            c.stage, c.suspended, c.due_day, c.due_at, c.interval_days, c.stability, c.difficulty,
            public.anki_retrievability(c.stability, c.decay, c.last_review_at), c.reps, c.lapses, c.new_position,
            array(select k.text from public.anki_card_keywords k where k.card_id = c.id order by k.sort_order, k.text)
     from public.anki_cards c
     join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
     join public.anki_decks d on d.id = c.deck_id
     where c.user_id = $1 and (%s)
     order by d.name, c.new_position nulls last, c.due_day nulls last
     limit $2', public.anki_search_condition(p_query))
  using p_user_id, greatest(coalesce(p_limit, 50), 1);
end;
$$;

-- ---------------------------------------------------------------------
-- 5. 読む関数(チャットの Claude 用)
-- ---------------------------------------------------------------------

-- デッキの木と、今日の枚数
create or replace function public.anki_decks(p_user_id uuid)
returns table (deck text, depth integer, preset text, cards integer, suspended integer,
               new_available integer, new_today integer, learning_due integer, review_due integer,
               new_limit integer, new_done_today integer)
language sql
stable
set search_path = ''
as $$
  with dk as (
    select d.*, p.name as preset_name, coalesce(d.new_limit, p.new_per_day, 20) as nlimit
    from public.anki_decks d left join public.anki_presets p on p.id = d.preset_id
    where d.user_id = p_user_id
  ), cs as (
    select c.*, d2.name as dname
    from public.anki_cards c
    join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
    join public.anki_decks d2 on d2.id = c.deck_id
    where c.user_id = p_user_id
  ), introduced as (
    select d2.name as dname, count(*) as n
    from public.anki_reviews r join public.anki_decks d2 on d2.id = r.deck_id
    where r.user_id = p_user_id and r.anki_day = public.anki_day(now()) and r.before->>'stage' = 'new'
    group by d2.name
  )
  select dk.name,
         array_length(string_to_array(dk.name, '::'), 1) - 1,
         dk.preset_name,
         count(cs.id)::integer,
         count(cs.id) filter (where cs.suspended)::integer,
         count(cs.id) filter (where cs.stage = 'new' and not cs.suspended)::integer,
         least(count(cs.id) filter (where cs.stage = 'new' and not cs.suspended),
               greatest(dk.nlimit - coalesce((select sum(i.n) from introduced i
                                               where i.dname = dk.name or i.dname like dk.name || '::%'), 0), 0))::integer,
         count(cs.id) filter (where cs.stage in ('learning', 'relearning') and not cs.suspended and cs.due_at <= now() + interval '20 minutes')::integer,
         count(cs.id) filter (where cs.stage = 'review' and not cs.suspended and cs.due_day <= public.anki_day(now())
                                and (cs.buried_until is null or cs.buried_until < public.anki_day(now())))::integer,
         dk.nlimit,
         coalesce((select sum(i.n) from introduced i where i.dname = dk.name or i.dname like dk.name || '::%'), 0)::integer
  from dk
  left join cs on cs.dname = dk.name or cs.dname like dk.name || '::%'
  group by dk.name, dk.preset_name, dk.nlimit
  order by dk.name;
$$;

-- 日ごと・デッキ(いちばん上の名前)ごとの、出る予定の枚数と予想時間(分)
create or replace function public.anki_forecast(p_user_id uuid, p_from date default null, p_days integer default 7)
returns table (day date, deck text, reviews integer, learning integer, new_cards integer, est_minutes integer)
language sql
stable
set search_path = ''
as $$
  with params as (
    select coalesce(p_from, public.anki_day(now())) as d0, greatest(coalesce(p_days, 7), 1) as nd
  ), days as (
    select (p.d0 + g)::date as day, g from params p, generate_series(0, (select nd from params) - 1) g
  ), cs as (
    select c.*, split_part(d.name, '::', 1) as top
    from public.anki_cards c
    join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
    join public.anki_decks d on d.id = c.deck_id
    where c.user_id = p_user_id and not c.suspended
  ), tops as (
    select distinct top from cs
  ), limits as (
    select t.top,
           coalesce((select coalesce(d.new_limit, p.new_per_day) from public.anki_decks d
                     left join public.anki_presets p on p.id = d.preset_id
                     where d.user_id = p_user_id and d.name = t.top), 20) as nlimit,
           (select count(*) from cs where cs.top = t.top and cs.stage = 'new') as new_total
    from tops t
  ), speed as (
    -- そのデッキの最近 30 日の「1 回にかかった秒」(無ければ 15 秒)
    select split_part(d.name, '::', 1) as top, avg(r.ms_total) / 1000.0 as sec
    from public.anki_reviews r join public.anki_decks d on d.id = r.deck_id
    where r.user_id = p_user_id and r.anki_day > public.anki_day(now()) - 30 and r.rating > 0 and r.ms_total is not null
    group by 1
  )
  select dy.day, l.top,
         (select count(*) from cs where cs.top = l.top and cs.stage = 'review'
            and (cs.due_day = dy.day or (dy.g = 0 and cs.due_day < dy.day)))::integer,
         (case when dy.g = 0 then (select count(*) from cs where cs.top = l.top and cs.stage in ('learning', 'relearning')) else 0 end)::integer,
         greatest(least(l.nlimit, l.new_total - l.nlimit * dy.g), 0)::integer,
         round(((select count(*) from cs where cs.top = l.top and cs.stage = 'review'
                   and (cs.due_day = dy.day or (dy.g = 0 and cs.due_day < dy.day)))
                + (case when dy.g = 0 then (select count(*) from cs where cs.top = l.top and cs.stage in ('learning', 'relearning')) else 0 end)
                + greatest(least(l.nlimit, l.new_total - l.nlimit * dy.g), 0) * 3)   -- 新規は 1 枚で 3 回くらい出る
               * coalesce((select s.sec from speed s where s.top = l.top), 15) / 60.0)::integer
  from days dy cross join limits l
  order by dy.day, l.top;
$$;

-- 1 枚の全部(中身・状態・キーワード・答えの履歴)
create or replace function public.anki_card_detail(p_user_id uuid, p_card_id uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform public.anki_check_user(p_user_id);
  select jsonb_build_object(
    'card_id', c.id, 'note_id', n.id, 'deck', d.name, 'note_type', n.note_type, 'fields', n.fields, 'tags', n.tags,
    'state', public.anki_card_state(c),
    'retrievability', public.anki_retrievability(c.stability, c.decay, c.last_review_at),
    'keywords', coalesce((select jsonb_agg(jsonb_build_object('text', k.text, 'aliases', k.aliases, 'match', k.match,
                                                              'required', k.required) order by k.sort_order, k.text)
                          from public.anki_card_keywords k where k.card_id = c.id), '[]'),
    'reviews', coalesce((select jsonb_agg(jsonb_build_object(
                          'at', r.reviewed_at, 'anki_day', r.anki_day, 'kind', r.kind, 'rating', r.rating,
                          'auto_rating', r.auto_rating, 'typed_text', r.typed_text, 'missing', r.missing_keywords,
                          'seconds', round(r.ms_total / 1000.0, 1), 'origin', r.origin, 'note', r.note) order by r.reviewed_at)
                         from public.anki_reviews r where r.card_id = c.id), '[]'))
  into v
  from public.anki_cards c
  join public.anki_notes n on n.id = c.note_id
  join public.anki_decks d on d.id = c.deck_id
  where c.id = p_card_id and c.user_id = p_user_id;
  if v is null then
    raise exception 'カードが見つかりません: %', p_card_id;
  end if;
  return v;
end;
$$;

-- 期間の答えの記録(Anki の日で from〜to)
create or replace function public.anki_reviews_between(p_user_id uuid, p_from date, p_to date)
returns setof public.anki_reviews
language sql
stable
set search_path = ''
as $$
  select * from public.anki_reviews
  where user_id = p_user_id and anki_day between p_from and p_to
  order by reviewed_at;
$$;

-- 毎朝 3:59 の分析用(その Anki の日の全部)
create or replace function public.anki_daily_report(p_user_id uuid, p_anki_day date default null)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_day date := coalesce(p_anki_day, public.anki_day(now()) - 1);
  v jsonb;
begin
  perform public.anki_check_user(p_user_id);
  with rv as (
    select r.*, d.name as deck, public.anki_plain(n.fields->>'Front') as front,
           lag(r.typed_text) over (partition by r.card_id order by r.reviewed_at) as prev_text,
           extract(hour from r.reviewed_at at time zone 'Asia/Tokyo')::integer as hour
    from public.anki_reviews r
    left join public.anki_decks d on d.id = r.deck_id
    left join public.anki_cards c on c.id = r.card_id
    left join public.anki_notes n on n.id = c.note_id
    where r.user_id = p_user_id and r.anki_day = v_day and r.kind <> 'undo' and r.rating > 0
      and not exists (select 1 from public.anki_reviews u where u.undoes_review_id = r.id)
  )
  select jsonb_build_object(
    'anki_day', v_day,
    'total', jsonb_build_object(
      'answers', (select count(*) from rv),
      'cards', (select count(distinct card_id) from rv),
      'minutes', (select round(coalesce(sum(ms_total), 0) / 60000.0, 1) from rv),
      'again_rate', (select round(avg(case when rating = 1 then 1.0 else 0 end), 3) from rv where kind = 'review')),
    'by_deck', coalesce((select jsonb_agg(x order by x->>'deck') from (
        select jsonb_build_object('deck', deck, 'answers', count(*), 'cards', count(distinct card_id),
                                  'minutes', round(coalesce(sum(ms_total), 0) / 60000.0, 1),
                                  'again', count(*) filter (where rating = 1),
                                  'review_again_rate', round(avg(case when rating = 1 then 1.0 else 0 end) filter (where kind = 'review'), 3)) as x
        from rv group by deck) s), '[]'),
    'answers', coalesce((select jsonb_agg(jsonb_build_object(
        'card_id', card_id, 'deck', deck, 'front', left(front, 120), 'at', reviewed_at, 'kind', kind,
        'rating', rating, 'auto_rating', auto_rating, 'overridden', overridden, 'typed_text', typed_text,
        'missing', missing_keywords, 'seconds', round(ms_total / 1000.0, 1),
        'flags', array_remove(array[
          case when ms_total is not null and ms_total < 3000 then '早すぎる(3秒未満)' end,
          case when final_chars is not null and final_chars < 5 and typed_text is not null then '答えが短すぎる' end,
          case when largest_insert is not null and largest_insert >= 60 then 'まとめて入った文字が多い(貼り付け?)' end,
          case when prev_text is not null and typed_text is not null and prev_text = typed_text then '前と同じ答え' end,
          case when coalesce(ms_background, 0) >= 30000 then 'とちゅうで別のアプリ(30秒以上)' end,
          case when hour between 0 and 3 then '夜中' end], null)) order by reviewed_at) from rv), '[]'),
    'left_due', coalesce((select jsonb_agg(jsonb_build_object('deck', d.name, 'cards', cnt) order by d.name) from (
        select c.deck_id, count(*) as cnt from public.anki_cards c
        join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
        where c.user_id = p_user_id and not c.suspended and c.stage = 'review' and c.due_day <= v_day
        group by c.deck_id) s join public.anki_decks d on d.id = s.deck_id), '[]'))
  into v;
  return v;
end;
$$;

-- よく抜けるキーワード
create or replace function public.anki_weak_keywords(p_user_id uuid, p_days integer default 14, p_limit integer default 30)
returns table (keyword text, missed integer, card_id uuid, front text)
language sql
stable
set search_path = ''
as $$
  select k, count(*)::integer, r.card_id, public.anki_plain(n.fields->>'Front')
  from public.anki_reviews r
  cross join unnest(r.missing_keywords) k
  join public.anki_cards c on c.id = r.card_id
  join public.anki_notes n on n.id = c.note_id
  where r.user_id = p_user_id and r.anki_day > public.anki_day(now()) - greatest(coalesce(p_days, 14), 1)
    and r.kind <> 'undo'
  group by k, r.card_id, n.fields
  order by count(*) desc, k
  limit greatest(coalesce(p_limit, 30), 1);
$$;

-- 最後の復習から長くあいたカード(17:00 の 1 問)。p_random = true なら、ランダムに並べる
create or replace function public.anki_stale_cards(p_user_id uuid, p_min_days integer default 14,
                                                   p_limit integer default 10, p_random boolean default false)
returns table (card_id uuid, deck text, front text, back text, days_since integer, interval_days integer,
               retrievability double precision, keywords text[])
language sql
volatile
set search_path = ''
as $$
  select c.id, d.name, public.anki_plain(n.fields->>'Front'), public.anki_plain(n.fields->>'Back'),
         public.anki_day(now()) - public.anki_day(c.last_review_at), c.interval_days,
         public.anki_retrievability(c.stability, c.decay, c.last_review_at),
         array(select k.text from public.anki_card_keywords k where k.card_id = c.id order by k.sort_order)
  from public.anki_cards c
  join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
  join public.anki_decks d on d.id = c.deck_id
  where c.user_id = p_user_id and not c.suspended and c.stage <> 'new' and c.last_review_at is not null
    and public.anki_day(now()) - public.anki_day(c.last_review_at) >= coalesce(p_min_days, 14)
  order by case when p_random then random() else 0 end, c.last_review_at
  limit greatest(coalesce(p_limit, 10), 1);
$$;

-- リーチ(何度も忘れる)のカード
create or replace function public.anki_leeches(p_user_id uuid)
returns table (card_id uuid, deck text, front text, lapses integer, suspended boolean, tags text[])
language sql
stable
set search_path = ''
as $$
  select c.id, d.name, public.anki_plain(n.fields->>'Front'), c.lapses, c.suspended, n.tags
  from public.anki_cards c
  join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
  join public.anki_decks d on d.id = c.deck_id
  where c.user_id = p_user_id and 'leech' = any (n.tags)
  order by c.lapses desc, d.name;
$$;

-- 足す前に「被りそうなカード」を探す
create or replace function public.anki_find_similar(p_user_id uuid, p_text text, p_deck text default null, p_limit integer default 10)
returns table (note_id uuid, card_id uuid, deck text, front text, back text, similarity real)
language sql
stable
set search_path = ''
as $$
  select n.id, c.id, d.name, public.anki_plain(n.fields->>'Front'), public.anki_plain(n.fields->>'Back'),
         greatest(extensions.similarity(public.anki_norm(n.fields->>'Front'), public.anki_norm(p_text)),
                  extensions.similarity(public.anki_norm(n.fields->>'Back'), public.anki_norm(p_text)))
  from public.anki_notes n
  join public.anki_cards c on c.note_id = n.id and c.ord = 0
  join public.anki_decks d on d.id = c.deck_id
  where n.user_id = p_user_id and n.deleted_at is null
    and (p_deck is null or d.name = p_deck or d.name like p_deck || '::%')
  order by 6 desc
  limit greatest(coalesce(p_limit, 10), 1);
$$;

-- ---------------------------------------------------------------------
-- 6. 書く関数(チャットの Claude 用)。変えたことは全部 anki_change_log に残す
-- ---------------------------------------------------------------------

create or replace function public.anki_log(p_user_id uuid, p_function text, p_args jsonb, p_before jsonb, p_after jsonb)
returns void
language sql
set search_path = ''
as $$
  insert into public.anki_change_log (user_id, actor, function, args, before, after)
  values (p_user_id, 'claude', p_function, p_args, p_before, p_after);
$$;

-- デッキの名前から id を探す(p_create = true なら、無いときに作る。プリセットは親のものを使う)
create or replace function public.anki_deck_id(p_user_id uuid, p_name text, p_create boolean default false)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id     uuid;
  v_parent text;
  v_preset uuid;
begin
  select id into v_id from public.anki_decks where user_id = p_user_id and name = p_name;
  if v_id is not null then
    return v_id;
  end if;
  if not coalesce(p_create, false) then
    raise exception 'デッキ「%」がありません。名前をたしかめるか、options に "create_deck": true を付けてください(anki_decks で一覧が見られます)', p_name;
  end if;
  v_parent := nullif(regexp_replace(p_name, '::[^:]*$', ''), p_name);
  if v_parent is not null then
    select preset_id into v_preset from public.anki_decks where id = public.anki_deck_id(p_user_id, v_parent, true);
  else
    select id into v_preset from public.anki_presets where user_id = p_user_id order by anki_id nulls last limit 1;
  end if;
  insert into public.anki_decks (user_id, name, preset_id) values (p_user_id, p_name, v_preset) returning id into v_id;
  perform public.anki_log(p_user_id, 'anki_deck_id', jsonb_build_object('name', p_name), null, jsonb_build_object('deck_id', v_id));
  return v_id;
end;
$$;

-- キーワードの JSON をそろえる("最有効使用" のような文字だけでもよい)
create or replace function public.anki_keywords_json(p_keywords jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(case when jsonb_typeof(k) = 'string' then jsonb_build_object('text', k #>> '{}') else k end
                            order by ord), '[]')
  from jsonb_array_elements(coalesce(p_keywords, '[]')) with ordinality as e(k, ord);
$$;

-- キーワードを入れる・入れかえる(そのカードの今のキーワードは全部入れかわる)
--   p_keywords: ["最有効使用", {"text":"市場性","aliases":["市場で売れる"],"match":"normal","required":true}]
create or replace function public.anki_set_keywords(p_user_id uuid, p_card_id uuid, p_keywords jsonb)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_before jsonb;
  v_kw     jsonb := public.anki_keywords_json(p_keywords);
  v_count  integer;
begin
  perform public.anki_check_user(p_user_id);
  if not exists (select 1 from public.anki_cards where id = p_card_id and user_id = p_user_id) then
    raise exception 'カードが見つかりません: %', p_card_id;
  end if;
  if jsonb_typeof(v_kw) <> 'array' then
    raise exception 'p_keywords は配列にしてください(例 ''["最有効使用","市場性"]'')';
  end if;
  if exists (select 1 from jsonb_array_elements(v_kw) k where coalesce(btrim(k->>'text'), '') = '') then
    raise exception 'キーワードの text が空のものがあります';
  end if;
  if exists (select 1 from jsonb_array_elements(v_kw) k where coalesce(k->>'match', 'normal') not in ('normal', 'exact')) then
    raise exception 'match は normal か exact にしてください';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('text', text, 'aliases', aliases, 'match', match, 'required', required)
                            order by sort_order), '[]')
  into v_before from public.anki_card_keywords where card_id = p_card_id;

  delete from public.anki_card_keywords where card_id = p_card_id;
  insert into public.anki_card_keywords (user_id, card_id, text, aliases, match, required, sort_order, source)
  select p_user_id, p_card_id, btrim(k->>'text'),
         coalesce((select array_agg(a) from jsonb_array_elements_text(k->'aliases') a), '{}'),
         coalesce(k->>'match', 'normal'), coalesce((k->>'required')::boolean, true), (ord * 10)::integer, 'claude'
  from jsonb_array_elements(v_kw) with ordinality as e(k, ord);
  get diagnostics v_count = row_count;

  insert into public.anki_keyword_history (user_id, card_id, changed_by, before, after)
  values (p_user_id, p_card_id, 'claude', v_before, v_kw);
  -- アプリが新しいキーワードを読みに来るように、カードの更新時刻を進める
  update public.anki_cards set updated_at = now() where id = p_card_id;
  return v_count;
end;
$$;

-- まとめて入れる: p_items = [{"card_id":"…","keywords":[…]}, …]。入れたキーワードの数を返す
create or replace function public.anki_set_keywords_bulk(p_user_id uuid, p_items jsonb)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_item  jsonb;
  v_total integer := 0;
begin
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'p_items は配列にしてください(例 ''[{"card_id":"…","keywords":["…"]}]'')';
  end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_total := v_total + public.anki_set_keywords(p_user_id, (v_item->>'card_id')::uuid, v_item->'keywords');
  end loop;
  return v_total;
end;
$$;

-- カードを足す(重複・似ているカードは止める)
--   p_notes: [{"deck":"鑑定評価基準::…","fields":{"Front":"…","Back":"…"},"tags":["rank::A"],
--             "keywords":["…"],"note_type":"Basic+++","position":120}]
--   p_options: {"allow_duplicate": false, "similarity": 0.5, "create_deck": false}
create or replace function public.anki_add_notes(p_user_id uuid, p_notes jsonb, p_options jsonb default '{}')
returns table (idx integer, status text, note_id uuid, card_ids uuid[], matched_note_id uuid, matched_front text, similarity real)
language plpgsql
set search_path = ''
as $$
declare
  v_note      jsonb;
  v_i         integer := 0;
  v_type      text;
  v_front     text;
  v_back      text;
  v_key       text;
  v_deck      uuid;
  v_allow     boolean := coalesce((p_options->>'allow_duplicate')::boolean, false);
  v_threshold real := coalesce((p_options->>'similarity')::real, 0.5);
  v_create    boolean := coalesce((p_options->>'create_deck')::boolean, false);
  v_match     record;
  v_nid       uuid;
  v_cids      uuid[];
  v_cid       uuid;
  v_pos       integer;
  v_ord       integer;
begin
  perform public.anki_check_user(p_user_id);
  if jsonb_typeof(p_notes) <> 'array' then
    raise exception 'p_notes は配列にしてください';
  end if;
  for v_note in select * from jsonb_array_elements(p_notes) loop
    v_i := v_i + 1;
    idx := v_i; note_id := null; card_ids := null; matched_note_id := null; matched_front := null; similarity := null;
    v_type := coalesce(v_note->>'note_type', 'Basic+++');
    if v_type not in ('Basic+++', 'Basic (and reversed card)') then
      raise exception '%件目: note_type は Basic+++ か Basic (and reversed card) にしてください', v_i;
    end if;
    v_front := v_note#>>'{fields,Front}';
    v_back := v_note#>>'{fields,Back}';
    if coalesce(btrim(public.anki_plain(v_front)), '') = '' or v_back is null then
      raise exception '%件目: fields に Front(表)と Back(裏)を入れてください', v_i;
    end if;
    if v_note->>'deck' is null then
      raise exception '%件目: deck(デッキの名前)を入れてください', v_i;
    end if;
    v_deck := public.anki_deck_id(p_user_id, v_note->>'deck', v_create);
    v_key := public.anki_norm(v_front);

    if not v_allow then
      -- 重複: 同じノートタイプで、表が同じ
      select n.id, public.anki_plain(n.fields->>'Front') as f into v_match
      from public.anki_notes n
      where n.user_id = p_user_id and n.deleted_at is null and n.note_type = v_type and n.check_key = v_key
      limit 1;
      if v_match.id is not null then
        status := 'duplicate'; matched_note_id := v_match.id; matched_front := v_match.f; similarity := 1;
        return next;
        continue;
      end if;
      -- 似ている: 表か裏が、しきい値以上似ている
      select s.note_id, s.front, s.similarity into v_match
      from public.anki_find_similar(p_user_id, v_front, null, 1) s
      where s.similarity >= v_threshold;
      if v_match.note_id is null then
        select s.note_id, s.front, s.similarity into v_match
        from public.anki_find_similar(p_user_id, v_back, null, 1) s
        where s.similarity >= v_threshold;
      end if;
      if v_match.note_id is not null then
        status := 'similar'; matched_note_id := v_match.note_id; matched_front := v_match.front; similarity := v_match.similarity;
        return next;
        continue;
      end if;
    end if;

    insert into public.anki_notes (user_id, note_type, fields, tags, sort_field, check_key)
    values (p_user_id, v_type, jsonb_build_object('Front', v_front, 'Back', v_back),
            coalesce((select array_agg(distinct t) from jsonb_array_elements_text(v_note->'tags') t), '{}'),
            public.anki_plain(v_front), v_key)
    returning id into v_nid;

    v_pos := coalesce((v_note->>'position')::integer,
                      (select coalesce(max(new_position), 0) + 1 from public.anki_cards where user_id = p_user_id));
    v_cids := '{}';
    for v_ord in 0 .. case when v_type = 'Basic (and reversed card)' then 1 else 0 end loop
      insert into public.anki_cards (user_id, note_id, ord, deck_id, stage, new_position, version, state_changed_at)
      values (p_user_id, v_nid, v_ord, v_deck, 'new', v_pos, 1, now())
      returning id into v_cid;
      v_cids := v_cids || v_cid;
    end loop;
    if v_note ? 'keywords' then
      perform public.anki_set_keywords(p_user_id, v_cids[1], v_note->'keywords');
    end if;
    perform public.anki_log(p_user_id, 'anki_add_notes', v_note, null, jsonb_build_object('note_id', v_nid, 'card_ids', v_cids));
    status := 'added'; note_id := v_nid; card_ids := v_cids;
    return next;
  end loop;
end;
$$;

-- 中身とタグを直す(渡したフィールドだけ変える)
create or replace function public.anki_update_note(p_user_id uuid, p_note_id uuid, p_fields jsonb default null,
                                                   p_tags_add text[] default '{}', p_tags_remove text[] default '{}')
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_old public.anki_notes;
  v_new public.anki_notes;
  k     text;
begin
  perform public.anki_check_user(p_user_id);
  select * into v_old from public.anki_notes where id = p_note_id and user_id = p_user_id and deleted_at is null;
  if v_old.id is null then
    raise exception 'ノートが見つかりません: %', p_note_id;
  end if;
  if p_fields is not null then
    for k in select jsonb_object_keys(p_fields) loop
      if not v_old.fields ? k then
        raise exception 'フィールド「%」はありません(あるのは %)', k, (select string_agg(x, '・') from jsonb_object_keys(v_old.fields) x);
      end if;
    end loop;
  end if;
  update public.anki_notes n set
    fields = n.fields || coalesce(p_fields, '{}'),
    tags = coalesce((select array_agg(distinct t order by t) from unnest(n.tags || coalesce(p_tags_add, '{}')) t
                     where t <> all (coalesce(p_tags_remove, '{}'))), '{}'),
    sort_field = public.anki_plain((n.fields || coalesce(p_fields, '{}'))->>'Front'),
    check_key = public.anki_norm((n.fields || coalesce(p_fields, '{}'))->>'Front')
  where n.id = p_note_id
  returning * into v_new;
  update public.anki_cards set updated_at = now() where note_id = p_note_id;
  perform public.anki_log(p_user_id, 'anki_update_note',
                          jsonb_build_object('note_id', p_note_id, 'fields', p_fields, 'tags_add', p_tags_add, 'tags_remove', p_tags_remove),
                          jsonb_build_object('fields', v_old.fields, 'tags', v_old.tags),
                          jsonb_build_object('fields', v_new.fields, 'tags', v_new.tags));
  return jsonb_build_object('note_id', v_new.id, 'fields', v_new.fields, 'tags', v_new.tags);
end;
$$;

-- 間違いメモを、裏の最後に足す(タグ「間違いメモ」も付ける)
create or replace function public.anki_append_memo(p_user_id uuid, p_note_id uuid, p_memo text)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_back text;
begin
  if coalesce(btrim(p_memo), '') = '' then
    raise exception 'メモが空です';
  end if;
  select fields->>'Back' into v_back from public.anki_notes where id = p_note_id and user_id = p_user_id and deleted_at is null;
  if v_back is null then
    raise exception 'ノートが見つかりません: %', p_note_id;
  end if;
  return public.anki_update_note(p_user_id, p_note_id,
                                 jsonb_build_object('Back', v_back || '<hr><b>【間違いメモ】</b>' || p_memo),
                                 array['間違いメモ'], '{}');
end;
$$;

-- 一時停止・解除
create or replace function public.anki_set_suspended(p_user_id uuid, p_card_ids uuid[], p_suspended boolean)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_count integer;
begin
  perform public.anki_check_user(p_user_id);
  update public.anki_cards
  set suspended = p_suspended, version = version + 1, state_changed_at = now()
  where user_id = p_user_id and id = any (p_card_ids) and suspended is distinct from p_suspended;
  get diagnostics v_count = row_count;
  perform public.anki_log(p_user_id, 'anki_set_suspended', jsonb_build_object('card_ids', p_card_ids, 'suspended', p_suspended), null,
                          jsonb_build_object('changed', v_count));
  return v_count;
end;
$$;

-- 出題日を変える(Anki の「期日を設定」と同じ書き方)
--   "0" = 今日、"1" = 明日、"3-7" = 3〜7 日後のどこか、最後に "!" を付けると間隔もその日数にする
create or replace function public.anki_set_due(p_user_id uuid, p_card_ids uuid[], p_spec text, p_origin text default 'claude')
returns table (card_id uuid, due_day date, interval_days integer)
language plpgsql
set search_path = ''
as $$
declare
  m       text[];
  v_lo    integer;
  v_hi    integer;
  v_bang  boolean;
  v_today date := public.anki_day(now());
  v_card  public.anki_cards;
  v_days  integer;
  v_after public.anki_cards;
begin
  perform public.anki_check_user(p_user_id);
  m := regexp_match(btrim(coalesce(p_spec, '')), '^([0-9]+)(-([0-9]+))?(!?)$');
  if m is null then
    raise exception 'p_spec の書き方がちがいます: %(例 ''0'' = 今日、''1'' = 明日、''3-7'' = 3〜7 日後、''7!'' = 間隔も 7 日に)', p_spec;
  end if;
  v_lo := m[1]::integer;
  v_hi := coalesce(m[3]::integer, v_lo);
  v_bang := m[4] = '!';
  if v_hi < v_lo then
    raise exception '範囲は小さい数から書いてください(例 3-7)';
  end if;
  for v_card in select * from public.anki_cards c where c.user_id = p_user_id and c.id = any (p_card_ids) loop
    v_days := v_lo + floor(random() * (v_hi - v_lo + 1))::integer;
    update public.anki_cards c set
      stage = 'review',
      due_day = v_today + v_days,
      due_at = null,
      learning_step = 0,
      interval_days = case when v_bang then greatest(v_days, 1) else greatest(c.interval_days, 1) end,
      version = c.version + 1,
      state_changed_at = now()
    where c.id = v_card.id
    returning * into v_after;
    insert into public.anki_reviews (id, user_id, card_id, anki_card_id, deck_id, reviewed_at, anki_day, rating, kind,
                                     before, after, origin, note)
    values (gen_random_uuid(), p_user_id, v_card.id, v_card.anki_id, v_card.deck_id, now(), v_today, 0, 'manual',
            public.anki_card_state(v_card), public.anki_card_state(v_after), p_origin, '出題日を ' || p_spec || ' に変更');
    card_id := v_card.id; due_day := v_after.due_day; interval_days := v_after.interval_days;
    return next;
  end loop;
  perform public.anki_log(p_user_id, 'anki_set_due', jsonb_build_object('card_ids', p_card_ids, 'spec', p_spec), null, null);
end;
$$;

-- 17:00 にチャットで出した 1 問の結果を残す。「間違い」「△」なら翌日に出す
--   p_result: '正解' / '△' / '間違い'
create or replace function public.anki_record_quiz(p_user_id uuid, p_card_id uuid, p_answer_text text, p_result text,
                                                   p_note text default null)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_card public.anki_cards;
  v_rating integer;
  v_id uuid := gen_random_uuid();
begin
  perform public.anki_check_user(p_user_id);
  v_rating := case p_result when '正解' then 3 when '△' then 2 when '間違い' then 1 else null end;
  if v_rating is null then
    raise exception 'p_result は「正解」「△」「間違い」のどれかにしてください';
  end if;
  select * into v_card from public.anki_cards where id = p_card_id and user_id = p_user_id;
  if v_card.id is null then
    raise exception 'カードが見つかりません: %', p_card_id;
  end if;
  insert into public.anki_reviews (id, user_id, card_id, anki_card_id, deck_id, reviewed_at, anki_day, typed_text, rating,
                                   kind, before, origin, note)
  values (v_id, p_user_id, v_card.id, v_card.anki_id, v_card.deck_id, now(), public.anki_day(now()), p_answer_text,
          v_rating, 'manual', public.anki_card_state(v_card), 'claude_quiz', coalesce(p_note, p_result));
  if v_rating < 3 then
    perform public.anki_set_due(p_user_id, array[p_card_id], '1', 'claude_quiz');
  end if;
  perform public.anki_log(p_user_id, 'anki_record_quiz',
                          jsonb_build_object('card_id', p_card_id, 'result', p_result, 'answer', p_answer_text), null, null);
  return jsonb_build_object('review_id', v_id, 'result', p_result, 'tomorrow', v_rating < 3);
end;
$$;

-- チャットの Claude 用の関数は、管理者(コネクタ・SQL Editor)専用。アプリからは呼べない
do $$
declare
  f text;
begin
  foreach f in array array[
    'anki_search_condition(text)', 'anki_search(uuid, text, integer)', 'anki_decks(uuid)',
    'anki_forecast(uuid, date, integer)', 'anki_card_detail(uuid, uuid)', 'anki_reviews_between(uuid, date, date)',
    'anki_daily_report(uuid, date)', 'anki_weak_keywords(uuid, integer, integer)',
    'anki_stale_cards(uuid, integer, integer, boolean)', 'anki_leeches(uuid)',
    'anki_find_similar(uuid, text, text, integer)', 'anki_log(uuid, text, jsonb, jsonb, jsonb)',
    'anki_deck_id(uuid, text, boolean)', 'anki_set_keywords(uuid, uuid, jsonb)', 'anki_set_keywords_bulk(uuid, jsonb)',
    'anki_add_notes(uuid, jsonb, jsonb)', 'anki_update_note(uuid, uuid, jsonb, text[], text[])',
    'anki_append_memo(uuid, uuid, text)', 'anki_set_suspended(uuid, uuid[], boolean)',
    'anki_set_due(uuid, uuid[], text, text)', 'anki_record_quiz(uuid, uuid, text, text, text)',
    'anki_check_user(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 7. 移行スクリプト(scripts/anki_migrate/)が使う関数(ログインした本人のデータにだけ書く)
-- ---------------------------------------------------------------------
-- p_kind: 'presets' / 'decks' / 'notes' / 'cards' / 'reviews'。p_rows: その行の配列。
-- 何回実行しても同じ結果になる:
--   ・プリセットとデッキは、Anki の値で上書きする
--   ・ノートは、1 回目だけ入れる(あとでチャットの Claude が直した中身を消さないため)
--   ・カードは、アプリや Claude がまださわっていない(version = 0)ものだけ、Anki の状態で上書きする
--   ・答えた記録は、1 回目だけ入れる
create or replace function public.anki_import(p_kind text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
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

-- 移したあとの照らし合わせ用: デッキ(p_prefix とその子)の数をまとめて返す
create or replace function public.anki_import_summary(p_prefix text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with dk as (
    select * from public.anki_decks
    where user_id = auth.uid() and (name = p_prefix or name like p_prefix || '::%')
  ), cs as (
    select c.* from public.anki_cards c join dk on dk.id = c.deck_id
  )
  select jsonb_build_object(
    'decks', (select count(*) from dk),
    'notes', (select count(distinct note_id) from cs),
    'cards', (select count(*) from cs),
    'reviews', (select count(*) from public.anki_reviews r join cs on cs.id = r.card_id where r.origin = 'anki'),
    'orphan_reviews', (select count(*) from public.anki_reviews r where r.user_id = auth.uid() and r.card_id is null and r.origin = 'anki'),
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

revoke all on function public.anki_import(text, jsonb) from public, anon;
grant execute on function public.anki_import(text, jsonb) to authenticated;
revoke all on function public.anki_import_summary(text) from public, anon;
grant execute on function public.anki_import_summary(text) to authenticated;
