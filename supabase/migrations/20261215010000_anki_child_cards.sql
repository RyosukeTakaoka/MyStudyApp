-- =====================================================================
-- Anki: 「子カード」のしくみ(12/15 本人の希望)
--
-- 覚えられないカード A だけを、本人が小さいカード A1・A2… に分ける。
--   ① 同じカードで「もう一度」が 2 回続いたら、アプリが「子カードを作りますか?」と知らせる(自動では作らない)
--   ② 子を覚えているあいだ、親 A は休む(出題しない)。親の FSRS の記録(S・D・間隔など)は一切変えない
--   ③ 休んでいない子が全部「復習」になり、間隔が 2 日以上になったら、親が次の日に戻ってくる(出る日だけ変える)
--   ④ 親が戻ったら子は休む(子の記録は残す)
--   ⑤ 親でまた「もう一度」が 2 回続いたら、休んでいた子がその日のうちにもう一度出る。親はまた休む
--   ⑥ 12/12〜14 に分けた小さいカード(いまは一時停止)を「下書き」として、子に使える
-- 「2 回」「2 日」はプリセットの値(child_suggest_again_streak・child_graduate_interval_days)で変えられる。
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、このファイルの中身を全部貼り付けて「Run」。
--         2 回実行してもこわれません。
--
-- ・今あるデータは消さない・書きかえない(anki_reviews には一切さわらない)。列と関数を足すだけ。
--   例外: 足した列の最初の値を、今までの記録から入れる(again_streak = 最後に続いた「もう一度」の回数、
--         draft_parent_card_id・child_order = 12/12〜14 の split_card の記録から)
-- ・親と子の状態は、アプリが答えといっしょに送る(オフラインでも動く)。サーバーは受け取って、
--   anki_reviews は今までどおり 1 回の答え = 1 行、親・子の状態の変化は anki_change_log に残す
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 列を足す
-- ---------------------------------------------------------------------

alter table public.anki_cards
  -- この子カードの親(親が消えたら null)
  add column if not exists parent_card_id uuid references public.anki_cards (id) on delete set null,
  -- 子の順番(A1 = 1、A2 = 2 …)。下書きにも入れる
  add column if not exists child_order integer,
  -- 子カードの状態: 'active'(出題する)/ 'resting'(親に戻ったので休み)。子でないカードは null
  add column if not exists child_state text,
  -- 親カードが「子を覚えているあいだの休み」中か。ユーザーの一時停止(suspended)とは別
  -- (ユーザーが自分で止めたカードを、アプリが勝手に再開しないため)
  add column if not exists parent_paused boolean not null default false,
  -- 12/12〜14 に作った小さいカード(下書き)が、どの元のカードから分けたものか
  add column if not exists draft_parent_card_id uuid references public.anki_cards (id) on delete set null,
  -- 「もう一度」が何回続いているか(取り消し・手で日付を変えた行は数えない)。ほかのボタンで 0 にもどる
  add column if not exists again_streak integer not null default 0;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'anki_cards_child_state_check') then
    alter table public.anki_cards
      add constraint anki_cards_child_state_check check (child_state is null or child_state in ('active', 'resting'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'anki_cards_not_own_parent_check') then
    alter table public.anki_cards
      add constraint anki_cards_not_own_parent_check
      check (parent_card_id is distinct from id and draft_parent_card_id is distinct from id);
  end if;
end;
$$;

create index if not exists anki_cards_parent_idx on public.anki_cards (parent_card_id) where parent_card_id is not null;
create index if not exists anki_cards_draft_parent_idx on public.anki_cards (draft_parent_card_id) where draft_parent_card_id is not null;

alter table public.anki_presets
  -- 「もう一度」が何回続いたら子カードをすすめるか(子があれば、子をもう一度出す)
  add column if not exists child_suggest_again_streak integer not null default 2,
  -- 子が全部「復習」になり、間隔がこの日数以上になったら、親が次の日に戻る
  add column if not exists child_graduate_interval_days integer not null default 2;

-- ---------------------------------------------------------------------
-- 2. 最初の値を入れる
-- ---------------------------------------------------------------------

-- again_streak: 今までの答えのうち、最後に続いた「もう一度」の回数
--   取り消した答え・取り消しの行・手で日付を変えた行(manual / reschedule)は数えない
with valid as (
  select r.card_id, r.rating, r.reviewed_at
  from public.anki_reviews r
  where r.card_id is not null
    and r.kind not in ('undo', 'manual', 'reschedule')
    and r.rating > 0
    and not exists (select 1 from public.anki_reviews u where u.undoes_review_id = r.id)
), last_ok as (
  select v.card_id, max(v.reviewed_at) filter (where v.rating <> 1) as at
  from valid v
  group by v.card_id
), streaks as (
  select v.card_id, count(*)::integer as n
  from valid v
  join last_ok l on l.card_id = v.card_id
  where v.rating = 1 and (l.at is null or v.reviewed_at > l.at)
  group by v.card_id
)
update public.anki_cards c
set again_streak = s.n
from streaks s
where s.card_id = c.id and c.again_streak = 0 and s.n > 0;

-- 下書き: anki_change_log の split_card(12/12〜14 にチャットの Claude が分けた記録)から、
--   元のカード → 分けたカード(順番どおり)を読み、draft_parent_card_id と child_order を入れる。
--   reorder_copy(分けたのではなく 1 対 1 の写し)は下書きにしない。
--   同じカードが 2 回分けられていたら、新しい記録を使う
with parts as (
  select l.user_id, l.at, l.id as log_id,
         case when l.args->>'original_card_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then (l.args->>'original_card_id')::uuid end as parent_id,
         case when p.part_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then p.part_id::uuid end as part_id,
         p.ord::integer as ord
  from public.anki_change_log l
  cross join lateral jsonb_array_elements_text(
    case when jsonb_typeof(l.args->'part_card_ids') = 'array' then l.args->'part_card_ids' else '[]'::jsonb end
  ) with ordinality as p(part_id, ord)
  where l.function = 'split_card'
), latest as (
  select distinct on (part_id) user_id, parent_id, part_id, ord
  from parts
  where parent_id is not null and part_id is not null and parent_id <> part_id
  order by part_id, at desc, log_id desc
)
update public.anki_cards c
set draft_parent_card_id = s.parent_id,
    child_order = s.ord
from latest s
where c.id = s.part_id
  and c.user_id = s.user_id
  and c.parent_card_id is null
  and c.draft_parent_card_id is null
  and exists (select 1 from public.anki_cards p where p.id = s.parent_id and p.user_id = c.user_id);

-- ---------------------------------------------------------------------
-- 3. カードの状態(答えの before / after、anki_change_log)に、親・子の列もふくめる
-- ---------------------------------------------------------------------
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
    'learning_step', p_card.learning_step, 'new_position', p_card.new_position, 'buried_until', p_card.buried_until,
    'parent_paused', p_card.parent_paused, 'child_state', p_card.child_state, 'again_streak', p_card.again_streak);
$$;

-- ---------------------------------------------------------------------
-- 4. アプリが答えといっしょに送る「親・子の状態の変化」を受け取る
-- ---------------------------------------------------------------------
-- p_changes: [{"card_id":"…","before":{…},"after":{…}}]
--   変えるのは「休み(parent_paused)・子の状態(child_state)・もう一度の回数(again_streak)・出る日時(due_at / due_day)」だけ。
--   FSRS の記録(stage・S・D・間隔・reps・lapses)は、ここでは決して変えない。
--   その答えより新しい変化がサーバーにあるカード(ほかの端末・Claude が先に変えた)は、上書きしない。
create or replace function public.anki_apply_family(p_user uuid, p_review_id uuid, p_at timestamptz, p_changes jsonb)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  ch      jsonb;
  v_after jsonb;
  v_card  public.anki_cards;
  v_new   public.anki_cards;
  v_count integer := 0;
begin
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    return 0;
  end if;
  for ch in select * from jsonb_array_elements(p_changes) loop
    v_after := ch->'after';
    continue when v_after is null or jsonb_typeof(v_after) <> 'object';
    select * into v_card from public.anki_cards c where c.id = (ch->>'card_id')::uuid and c.user_id = p_user;
    continue when v_card.id is null or p_at < v_card.state_changed_at;
    update public.anki_cards c set
      parent_paused = case when v_after ? 'parent_paused'
                           then coalesce((v_after->>'parent_paused')::boolean, c.parent_paused) else c.parent_paused end,
      child_state   = case when v_after ? 'child_state' and c.parent_card_id is not null
                           then coalesce(v_after->>'child_state', c.child_state) else c.child_state end,
      again_streak  = case when v_after ? 'again_streak'
                           then coalesce((v_after->>'again_streak')::integer, c.again_streak) else c.again_streak end,
      due_at        = case when v_after ? 'due_at' then (v_after->>'due_at')::timestamptz else c.due_at end,
      due_day       = case when v_after ? 'due_day' then (v_after->>'due_day')::date else c.due_day end,
      version       = c.version + 1,
      state_changed_at = p_at
    where c.id = v_card.id
    returning * into v_new;
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (p_user, 'app', 'child_family', jsonb_build_object('review_id', p_review_id, 'card_id', v_card.id),
            public.anki_card_state(v_card), public.anki_card_state(v_new));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- 答えた記録を送る関数(前の版に、親・子の列と "family" を足しただけ。ほかは同じ)
--   r->'family': その答えで変わった、ほかのカード(親・子)の状態。上の anki_apply_family で受け取る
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
        -- 親・子(前の版のアプリは送らないので、そのときは今のまま)
        parent_paused  = case when v_after ? 'parent_paused'
                              then coalesce((v_after->>'parent_paused')::boolean, c.parent_paused) else c.parent_paused end,
        child_state    = case when v_after ? 'child_state' and c.parent_card_id is not null
                              then coalesce(v_after->>'child_state', c.child_state) else c.child_state end,
        again_streak   = case when v_after ? 'again_streak'
                              then coalesce((v_after->>'again_streak')::integer, c.again_streak) else c.again_streak end,
        version        = c.version + 1,
        state_changed_at = v_at
      where c.id = v_card.id;
      v_app := true;
    end if;

    -- この答えで変わった、ほかのカード(親・子)
    if v_ins and r ? 'family' then
      perform public.anki_apply_family(v_user, v_id, v_at, r->'family');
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
-- 5. 子カードを作る・下書きを子にする(中身。アプリ用と Claude 用の両方から使う)
-- ---------------------------------------------------------------------

-- 親カードを確かめて返す(子カードは親になれない。孫は作らない)
create or replace function public.anki_child_parent(p_user_id uuid, p_parent_card_id uuid)
returns public.anki_cards
language plpgsql
stable
set search_path = ''
as $$
declare
  v_card public.anki_cards;
begin
  select c.* into v_card
  from public.anki_cards c
  join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
  where c.id = p_parent_card_id and c.user_id = p_user_id;
  if v_card.id is null then
    raise exception '親のカードが見つかりません: %', p_parent_card_id;
  end if;
  if v_card.parent_card_id is not null then
    raise exception 'このカードは子カードです。子カードをさらに分けることはできません(親のカード: %)', v_card.parent_card_id;
  end if;
  return v_card;
end;
$$;

-- 子カードを作る
--   p_parts: [{"back":"…(HTML)","front":"…(なくてよい)","keywords":[…](なくてよい),
--              "card_id":"…","note_id":"…","child_order":1(この 3 つはアプリが作る。なくてよい)}]
--   ・front が無ければ「親の表(1/3)」
--   ・keywords が無ければ、親のキーワードのうち、その子の裏に入っているものを写す
--   ・デッキは親と同じ、タグは親のタグ + 「子カード」(rank タグも引きつぐ)
--   ・作った子は「新規」で、新規の上限に数えない(作った日から出る)
--   ・親は休む(parent_paused)。親の FSRS の記録は変えない
--   ・card_id がもうあるものは作らない(アプリが同じものを 2 回送っても 1 回分)
create or replace function public.anki_children_add(p_user_id uuid, p_parent_card_id uuid, p_parts jsonb,
                                                    p_actor text, p_at timestamptz)
returns table (card_id uuid, note_id uuid, child_order integer, status text)
language plpgsql
set search_path = ''
as $$
declare
  v_parent  public.anki_cards;
  v_pnote   public.anki_notes;
  v_new     public.anki_cards;
  v_part    jsonb;
  v_i       integer;
  v_total   integer;
  v_max     integer;
  v_order   integer;
  v_cid     uuid;
  v_nid     uuid;
  v_front   text;
  v_back    text;
  v_kw      jsonb;
  v_norm    text;
  v_made    uuid[] := '{}';
  v_tags    text[];
begin
  v_parent := public.anki_child_parent(p_user_id, p_parent_card_id);
  select * into v_pnote from public.anki_notes n where n.id = v_parent.note_id;
  if p_parts is null or jsonb_typeof(p_parts) <> 'array' or jsonb_array_length(p_parts) = 0 then
    raise exception 'p_parts は 1 つ以上の配列にしてください(例 ''[{"back":"…"},{"back":"…"}]'')';
  end if;
  if exists (select 1 from jsonb_array_elements(p_parts) p where coalesce(public.anki_plain(p->>'back'), '') = '') then
    raise exception '裏(back)が空の子カードがあります';
  end if;

  select coalesce(max(c.child_order), 0), count(*) into v_max, v_total
  from public.anki_cards c where c.parent_card_id = v_parent.id;
  v_total := v_total + jsonb_array_length(p_parts);
  v_tags := coalesce((select array_agg(distinct t order by t) from unnest(v_pnote.tags || array['子カード']) t
                      where t <> 'leech'), '{子カード}');

  for v_part, v_i in select e.p, e.i::integer from jsonb_array_elements(p_parts) with ordinality as e(p, i) loop
    v_cid := coalesce((v_part->>'card_id')::uuid, gen_random_uuid());
    v_nid := coalesce((v_part->>'note_id')::uuid, gen_random_uuid());
    v_order := coalesce((v_part->>'child_order')::integer, v_max + v_i);
    if exists (select 1 from public.anki_cards c where c.id = v_cid) then
      card_id := v_cid; note_id := null; child_order := v_order; status := 'exists';
      return next;
      continue;
    end if;
    v_back := v_part->>'back';
    v_front := coalesce(nullif(btrim(v_part->>'front'), ''),
                        coalesce(v_pnote.fields->>'Front', '') || '(' || v_order || '/' || v_total || ')');

    insert into public.anki_notes (id, user_id, note_type, fields, tags, sort_field, check_key)
    values (v_nid, p_user_id, 'Basic+++', jsonb_build_object('Front', v_front, 'Back', v_back), v_tags,
            public.anki_plain(v_front), public.anki_norm(v_front));
    insert into public.anki_cards (id, user_id, note_id, ord, deck_id, stage, new_position,
                                   parent_card_id, child_order, child_state, version, state_changed_at)
    values (v_cid, p_user_id, v_nid, 0, v_parent.deck_id, 'new', v_parent.new_position,
            v_parent.id, v_order, 'active', 1, p_at)
    returning * into v_new;

    -- キーワード: 渡されたもの。無ければ、親のキーワードのうちこの子の裏にあるもの
    if v_part ? 'keywords' then
      v_kw := public.anki_keywords_json(v_part->'keywords');
    else
      v_norm := public.anki_norm(v_back);
      select coalesce(jsonb_agg(jsonb_build_object('text', k.text, 'aliases', k.aliases, 'match', k.match,
                                                   'required', k.required) order by k.sort_order, k.text), '[]')
      into v_kw
      from public.anki_card_keywords k
      where k.card_id = v_parent.id
        and (position(public.anki_norm(k.text) in v_norm) > 0
             or exists (select 1 from unnest(k.aliases) a where public.anki_norm(a) <> '' and position(public.anki_norm(a) in v_norm) > 0));
    end if;
    if jsonb_array_length(v_kw) > 0 then
      insert into public.anki_card_keywords (user_id, card_id, text, aliases, match, required, sort_order, source)
      select p_user_id, v_cid, btrim(k->>'text'),
             coalesce((select array_agg(a) from jsonb_array_elements_text(k->'aliases') a), '{}'),
             coalesce(k->>'match', 'normal'), coalesce((k->>'required')::boolean, true), (o * 10)::integer, p_actor
      from jsonb_array_elements(v_kw) with ordinality as e(k, o)
      where coalesce(btrim(k->>'text'), '') <> '';
      insert into public.anki_keyword_history (user_id, card_id, changed_by, before, after)
      values (p_user_id, v_cid, p_actor, '[]', v_kw);
    end if;

    v_made := v_made || v_cid;
    card_id := v_cid; note_id := v_nid; child_order := v_order; status := 'added';
    return next;
  end loop;

  -- 親は休む(FSRS の記録は変えない)。「もう一度」の回数は 0 から数え直す
  if cardinality(v_made) > 0 then
    update public.anki_cards c set
      parent_paused = true,
      again_streak = 0,
      version = c.version + 1,
      state_changed_at = greatest(c.state_changed_at, p_at)
    where c.id = v_parent.id;
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (p_user_id, p_actor, 'anki_make_children',
            jsonb_build_object('parent_card_id', v_parent.id, 'parts', p_parts),
            public.anki_card_state(v_parent),
            jsonb_build_object('parent_paused', true, 'child_card_ids', to_jsonb(v_made)));
  end if;
end;
$$;

-- 下書き(12/12〜14 に分けた小さいカード)を子にする。子にした枚数を返す
--   ・下書きの一時停止をとき、子(active)にして、今日出るようにする(FSRS の記録はそのまま)
--   ・親は休む
create or replace function public.anki_drafts_attach(p_user_id uuid, p_parent_card_id uuid, p_actor text, p_at timestamptz)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_parent public.anki_cards;
  v_today  date := public.anki_day(p_at);
  v_ids    uuid[];
begin
  v_parent := public.anki_child_parent(p_user_id, p_parent_card_id);
  with done as (
    update public.anki_cards c set
      suspended = false,
      parent_card_id = v_parent.id,
      child_state = 'active',
      due_day = case when c.stage = 'review' then least(coalesce(c.due_day, v_today), v_today) else c.due_day end,
      due_at = case when c.stage in ('learning', 'relearning') then least(coalesce(c.due_at, p_at), p_at) else c.due_at end,
      buried_until = null,
      version = c.version + 1,
      state_changed_at = greatest(c.state_changed_at, p_at)
    where c.user_id = p_user_id and c.draft_parent_card_id = v_parent.id and c.parent_card_id is null
      and exists (select 1 from public.anki_notes n where n.id = c.note_id and n.deleted_at is null)
    returning c.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  if cardinality(v_ids) > 0 then
    update public.anki_cards c set
      parent_paused = true,
      again_streak = 0,
      version = c.version + 1,
      state_changed_at = greatest(c.state_changed_at, p_at)
    where c.id = v_parent.id;
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (p_user_id, p_actor, 'anki_use_drafts_as_children', jsonb_build_object('parent_card_id', v_parent.id),
            public.anki_card_state(v_parent),
            jsonb_build_object('parent_paused', true, 'child_card_ids', to_jsonb(v_ids)));
  end if;
  return cardinality(v_ids);
end;
$$;

-- ---------------------------------------------------------------------
-- 6. アプリ(ログインした本人)が呼ぶ関数
-- ---------------------------------------------------------------------

-- 子カードを作る(アプリの「子カードに分ける」)。p_at = 端末で作った時刻(電波がなくて、あとで送ることがあるため)
create or replace function public.anki_app_make_children(p_parent_card_id uuid, p_parts jsonb, p_at timestamptz default null)
returns table (card_id uuid, note_id uuid, child_order integer, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  return query select * from public.anki_children_add(v_user, p_parent_card_id, p_parts, 'app', least(coalesce(p_at, now()), now()));
end;
$$;

-- 下書きを子にする(アプリの「前に分けたカードを子として使う」)
create or replace function public.anki_app_use_drafts(p_parent_card_id uuid, p_at timestamptz default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  return public.anki_drafts_attach(v_user, p_parent_card_id, 'app', least(coalesce(p_at, now()), now()));
end;
$$;

revoke all on function public.anki_app_make_children(uuid, jsonb, timestamptz) from public, anon;
grant execute on function public.anki_app_make_children(uuid, jsonb, timestamptz) to authenticated;
revoke all on function public.anki_app_use_drafts(uuid, timestamptz) from public, anon;
grant execute on function public.anki_app_use_drafts(uuid, timestamptz) to authenticated;

-- ---------------------------------------------------------------------
-- 7. チャットの Claude が呼ぶ関数
-- ---------------------------------------------------------------------

-- 子カードを作る
--   select * from anki_make_children('ユーザーのid', '親のカードのid',
--     '[{"back":"…"}, {"front":"…(なくてよい)","back":"…","keywords":["…"]}]');
create or replace function public.anki_make_children(p_user_id uuid, p_parent_card_id uuid, p_parts jsonb)
returns table (card_id uuid, note_id uuid, child_order integer, status text)
language plpgsql
set search_path = ''
as $$
begin
  perform public.anki_check_user(p_user_id);
  return query select * from public.anki_children_add(p_user_id, p_parent_card_id, p_parts, 'claude', now());
end;
$$;

-- 下書きを子にする
--   select anki_use_drafts_as_children('ユーザーのid', '親のカードのid');
create or replace function public.anki_use_drafts_as_children(p_user_id uuid, p_parent_card_id uuid)
returns integer
language plpgsql
set search_path = ''
as $$
begin
  perform public.anki_check_user(p_user_id);
  return public.anki_drafts_attach(p_user_id, p_parent_card_id, 'claude', now());
end;
$$;

-- 親と子の状態を読む。p_parent_card_id が null なら、子のある親を全部
--   learned = 「覚えた」子(復習になり、間隔がプリセットの日数以上)
create or replace function public.anki_children(p_user_id uuid, p_parent_card_id uuid default null)
returns table (parent_card_id uuid, deck text, parent_front text, parent_stage text, parent_paused boolean,
               parent_suspended boolean, parent_due date, parent_again_streak integer,
               children integer, active integer, resting integer, learned integer, suspended integer,
               drafts integer, graduate_interval_days integer, child_list jsonb)
language plpgsql
stable
set search_path = ''
as $$
begin
  perform public.anki_check_user(p_user_id);
  return query
  with parents as (
    select p.*
    from public.anki_cards p
    where p.user_id = p_user_id
      and (case when p_parent_card_id is null
                then exists (select 1 from public.anki_cards ch where ch.parent_card_id = p.id)
                else p.id = p_parent_card_id end)
  )
  select p.id, d.name, public.anki_plain(n.fields->>'Front'), p.stage, p.parent_paused, p.suspended,
         coalesce(p.due_day, public.anki_day(p.due_at)), p.again_streak,
         (select count(*) from public.anki_cards ch where ch.parent_card_id = p.id)::integer,
         (select count(*) from public.anki_cards ch where ch.parent_card_id = p.id and ch.child_state = 'active')::integer,
         (select count(*) from public.anki_cards ch where ch.parent_card_id = p.id and ch.child_state = 'resting')::integer,
         (select count(*) from public.anki_cards ch where ch.parent_card_id = p.id and ch.stage = 'review'
            and ch.interval_days >= coalesce(pr.child_graduate_interval_days, 2))::integer,
         (select count(*) from public.anki_cards ch where ch.parent_card_id = p.id and ch.suspended)::integer,
         (select count(*) from public.anki_cards dr where dr.draft_parent_card_id = p.id and dr.parent_card_id is null)::integer,
         coalesce(pr.child_graduate_interval_days, 2),
         coalesce((select jsonb_agg(jsonb_build_object(
                     'card_id', ch.id, 'order', ch.child_order, 'state', ch.child_state, 'stage', ch.stage,
                     'interval_days', ch.interval_days, 'due', coalesce(ch.due_day, public.anki_day(ch.due_at)),
                     'suspended', ch.suspended, 'front', public.anki_plain(cn.fields->>'Front'))
                     order by ch.child_order nulls last, ch.created_at)
                   from public.anki_cards ch join public.anki_notes cn on cn.id = ch.note_id
                   where ch.parent_card_id = p.id), '[]'::jsonb)
  from parents p
  join public.anki_notes n on n.id = p.note_id
  join public.anki_decks d on d.id = p.deck_id
  left join public.anki_presets pr on pr.id = d.preset_id
  order by d.name, p.new_position nulls last;
end;
$$;

-- 1 日の新規の枚数を変える(これまで Claude が直接 update していたものを関数に)
--   select * from anki_set_new_per_day('ユーザーのid', '鑑定評価基準（ランク順）', 12);
create or replace function public.anki_set_new_per_day(p_user_id uuid, p_preset_name text, p_new_per_day integer)
returns table (preset_id uuid, name text, new_per_day integer)
language plpgsql
set search_path = ''
as $$
declare
  v_preset public.anki_presets;
  v_after  public.anki_presets;
begin
  perform public.anki_check_user(p_user_id);
  if p_new_per_day is null or p_new_per_day < 0 or p_new_per_day > 9999 then
    raise exception 'p_new_per_day は 0〜9999 の数にしてください: %', p_new_per_day;
  end if;
  select * into v_preset from public.anki_presets p where p.user_id = p_user_id and p.name = p_preset_name;
  if not found then
    raise exception 'プリセットが見つかりません: %(anki_presets の name を確かめてください)', p_preset_name;
  end if;
  update public.anki_presets p set new_per_day = p_new_per_day where p.id = v_preset.id returning * into v_after;
  perform public.anki_log(p_user_id, 'anki_set_new_per_day',
    jsonb_build_object('preset', v_preset.name, 'new_per_day', p_new_per_day),
    jsonb_build_object('new_per_day', v_preset.new_per_day),
    jsonb_build_object('new_per_day', v_after.new_per_day));
  return query select v_after.id, v_after.name, v_after.new_per_day;
end;
$$;

-- 子カードの「2 回」「2 日」を変える。null の方は変えない
--   select * from anki_set_child_rules('ユーザーのid', '鑑定評価基準（ランク順）', 3, null);
create or replace function public.anki_set_child_rules(p_user_id uuid, p_preset_name text,
                                                       p_again_streak integer default null,
                                                       p_graduate_interval_days integer default null)
returns table (preset_id uuid, name text, child_suggest_again_streak integer, child_graduate_interval_days integer)
language plpgsql
set search_path = ''
as $$
declare
  v_preset public.anki_presets;
  v_after  public.anki_presets;
begin
  perform public.anki_check_user(p_user_id);
  if p_again_streak is null and p_graduate_interval_days is null then
    raise exception '変える値がありません(p_again_streak か p_graduate_interval_days を入れてください)';
  end if;
  if p_again_streak is not null and (p_again_streak < 1 or p_again_streak > 20) then
    raise exception 'p_again_streak は 1〜20 にしてください: %', p_again_streak;
  end if;
  if p_graduate_interval_days is not null and (p_graduate_interval_days < 1 or p_graduate_interval_days > 365) then
    raise exception 'p_graduate_interval_days は 1〜365 にしてください: %', p_graduate_interval_days;
  end if;
  select * into v_preset from public.anki_presets p where p.user_id = p_user_id and p.name = p_preset_name;
  if not found then
    raise exception 'プリセットが見つかりません: %', p_preset_name;
  end if;
  update public.anki_presets p set
    child_suggest_again_streak = coalesce(p_again_streak, p.child_suggest_again_streak),
    child_graduate_interval_days = coalesce(p_graduate_interval_days, p.child_graduate_interval_days)
  where p.id = v_preset.id
  returning * into v_after;
  perform public.anki_log(p_user_id, 'anki_set_child_rules',
    jsonb_build_object('preset', v_preset.name, 'again_streak', p_again_streak, 'graduate_interval_days', p_graduate_interval_days),
    jsonb_build_object('child_suggest_again_streak', v_preset.child_suggest_again_streak,
                       'child_graduate_interval_days', v_preset.child_graduate_interval_days),
    jsonb_build_object('child_suggest_again_streak', v_after.child_suggest_again_streak,
                       'child_graduate_interval_days', v_after.child_graduate_interval_days));
  return query select v_after.id, v_after.name, v_after.child_suggest_again_streak, v_after.child_graduate_interval_days;
end;
$$;

-- ---------------------------------------------------------------------
-- 8. 読む関数を、休み中の親・子に合わせる
-- ---------------------------------------------------------------------

-- 検索: is:child(子カード)・is:parent(子のある親)・is:paused(子を覚えているあいだ休んでいる親)・
--       is:resting(親に戻ったので休んでいる子)・is:draft(まだ子にしていない下書き)を足す。
--       is:due は、休み中の親・子を入れない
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
          when 'due' then format('((c.stage = ''review'' and c.due_day <= %s) or (c.stage in (''learning'', ''relearning'') and c.due_at <= now()))'
                                 || ' and not c.parent_paused and c.child_state is distinct from ''resting''', today)
          when 'suspended' then 'c.suspended'
          when 'buried' then format('(c.buried_until is not null and c.buried_until >= %s)', today)
          when 'child' then 'c.parent_card_id is not null'
          when 'parent' then 'exists (select 1 from public.anki_cards ch where ch.parent_card_id = c.id)'
          when 'paused' then 'c.parent_paused'
          when 'resting' then 'c.child_state = ''resting'''
          when 'draft' then '(c.draft_parent_card_id is not null and c.parent_card_id is null)'
          else null end;
        if cond is null then
          raise exception 'is:% は使えません(new / learn / review / due / suspended / buried / child / parent / paused / resting / draft)', v;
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

-- デッキの木と、今日の枚数。休み中の親・休み中の子は「今日の数」に入れない。
-- 子カードの新規は上限に数えない(new_today に上乗せ)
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
    select c.*, d2.name as dname,
           (not c.suspended and not c.parent_paused and c.child_state is distinct from 'resting') as avail
    from public.anki_cards c
    join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
    join public.anki_decks d2 on d2.id = c.deck_id
    where c.user_id = p_user_id
  ), introduced as (
    -- 今日はじめて出した新規(子カードは上限に数えないので、のぞく)
    select d2.name as dname, count(*) as n
    from public.anki_reviews r join public.anki_decks d2 on d2.id = r.deck_id
    where r.user_id = p_user_id and r.anki_day = public.anki_day(now()) and r.before->>'stage' = 'new'
      and not exists (select 1 from public.anki_cards c where c.id = r.card_id and c.parent_card_id is not null)
    group by d2.name
  )
  select dk.name,
         array_length(string_to_array(dk.name, '::'), 1) - 1,
         dk.preset_name,
         count(cs.id)::integer,
         count(cs.id) filter (where cs.suspended)::integer,
         count(cs.id) filter (where cs.stage = 'new' and cs.avail)::integer,
         (least(count(cs.id) filter (where cs.stage = 'new' and cs.avail and cs.parent_card_id is null),
                greatest(dk.nlimit - coalesce((select sum(i.n) from introduced i
                                                where i.dname = dk.name or i.dname like dk.name || '::%'), 0), 0))
          + count(cs.id) filter (where cs.stage = 'new' and cs.avail and cs.parent_card_id is not null))::integer,
         count(cs.id) filter (where cs.stage in ('learning', 'relearning') and cs.avail and cs.due_at <= now() + interval '20 minutes')::integer,
         count(cs.id) filter (where cs.stage = 'review' and cs.avail and cs.due_day <= public.anki_day(now())
                                and (cs.buried_until is null or cs.buried_until < public.anki_day(now())))::integer,
         dk.nlimit,
         coalesce((select sum(i.n) from introduced i where i.dname = dk.name or i.dname like dk.name || '::%'), 0)::integer
  from dk
  left join cs on cs.dname = dk.name or cs.dname like dk.name || '::%'
  group by dk.name, dk.preset_name, dk.nlimit
  order by dk.name;
$$;

-- 日ごと・デッキ(いちばん上の名前)ごとの、出る予定の枚数と予想時間(分)。
-- 休み中の親・休み中の子は入れない。子カードの新規は上限に数えず、今日の分に入れる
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
    where c.user_id = p_user_id and not c.suspended and not c.parent_paused and c.child_state is distinct from 'resting'
  ), tops as (
    select distinct top from cs
  ), limits as (
    select t.top,
           coalesce((select coalesce(d.new_limit, p.new_per_day) from public.anki_decks d
                     left join public.anki_presets p on p.id = d.preset_id
                     where d.user_id = p_user_id and d.name = t.top), 20) as nlimit,
           (select count(*) from cs where cs.top = t.top and cs.stage = 'new' and cs.parent_card_id is null) as new_total,
           (select count(*) from cs where cs.top = t.top and cs.stage = 'new' and cs.parent_card_id is not null) as child_new
    from tops t
  ), speed as (
    -- そのデッキの最近 30 日の「1 回にかかった秒」(無ければ 15 秒)
    select split_part(d.name, '::', 1) as top, avg(r.ms_total) / 1000.0 as sec
    from public.anki_reviews r join public.anki_decks d on d.id = r.deck_id
    where r.user_id = p_user_id and r.anki_day > public.anki_day(now()) - 30 and r.rating > 0 and r.ms_total is not null
    group by 1
  ), counted as (
    select dy.day, l.top,
           (select count(*) from cs where cs.top = l.top and cs.stage = 'review'
              and (cs.due_day = dy.day or (dy.g = 0 and cs.due_day < dy.day)))::integer as rv,
           (case when dy.g = 0 then (select count(*) from cs where cs.top = l.top and cs.stage in ('learning', 'relearning')) else 0 end)::integer as lr,
           (greatest(least(l.nlimit, l.new_total - l.nlimit * dy.g), 0)
            + case when dy.g = 0 then l.child_new else 0 end)::integer as nw
    from days dy cross join limits l
  )
  select c.day, c.top, c.rv, c.lr, c.nw,
         round((c.rv + c.lr + c.nw * 3)   -- 新規は 1 枚で 3 回くらい出る
               * coalesce((select s.sec from speed s where s.top = c.top), 15) / 60.0)::integer
  from counted c
  order by c.day, c.top;
$$;

-- ---------------------------------------------------------------------
-- 9. 権限: Claude 用・中身の関数は、管理者(コネクタ・SQL Editor)専用。アプリからは呼べない
-- ---------------------------------------------------------------------
do $$
declare
  f text;
begin
  foreach f in array array[
    'anki_search_condition(text)', 'anki_decks(uuid)', 'anki_forecast(uuid, date, integer)',
    'anki_apply_family(uuid, uuid, timestamptz, jsonb)',
    'anki_child_parent(uuid, uuid)',
    'anki_children_add(uuid, uuid, jsonb, text, timestamptz)',
    'anki_drafts_attach(uuid, uuid, text, timestamptz)',
    'anki_make_children(uuid, uuid, jsonb)', 'anki_use_drafts_as_children(uuid, uuid)',
    'anki_children(uuid, uuid)', 'anki_set_new_per_day(uuid, text, integer)',
    'anki_set_child_rules(uuid, text, integer, integer)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end;
$$;
