-- =====================================================================
-- Anki: カードを別のデッキへ移す関数・デッキだけの 1 日の上限を変える関数
--
-- 12/18 本人の依頼「分けて学習したいので、親デッキに直接カードを入れないでほしい。
--   今ある親デッキ直下のカードも全部なくしてほしい」
--   (例: 「論点」の数字が子デッキの合計と合わない = 「論点」直下にカードがある)
--
-- Claude は anki_* テーブルに直接書かない決まりなので、デッキの移動もこの関数で行う。
--   ・変えるのは「どのデッキに入っているか」(deck_id)だけ。覚え具合(stability・difficulty・間隔・reps・lapses)と
--     出る日(due_day・due_at)、段階(stage)、一時停止はそのまま
--   ・子カード(parent_card_id)と、前に分けた下書き(draft_parent_card_id)は、親といっしょに移す
--     (子カードは親と同じデッキにいる決まり)
--   ・子デッキがあるデッキ(= 親デッキ)へは移せない(親デッキに直接カードを置かないため)
--   ・version を +1 する(Mac の Anki からの移行をやり直しても、元のデッキに戻されないため)。
--     state_changed_at は変えない(電波がないあいだにアプリで答えた記録も、そのまま反映されるように)
--   ・前と後のデッキは anki_change_log に残る
-- =====================================================================

-- p_deck: 移す先のデッキの名前(例 '論点::マスター問題集')
-- p_create_deck: true なら、デッキが無いときに作る(プリセットは親デッキのものを使う)
create or replace function public.anki_move_cards(
  p_user_id uuid,
  p_card_ids uuid[],
  p_deck text,
  p_create_deck boolean default false
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_deck   uuid;
  v_ids    uuid[];
  v_before jsonb;
  v_count  integer;
begin
  perform public.anki_check_user(p_user_id);
  if p_card_ids is null or cardinality(p_card_ids) = 0 then
    raise exception '移すカードがありません(p_card_ids)';
  end if;
  if exists (select 1 from public.anki_decks d where d.user_id = p_user_id and starts_with(d.name, p_deck || '::')) then
    raise exception 'デッキ「%」には子デッキがあります。親デッキに直接カードを入れない決まりなので、子デッキを選んでください', p_deck;
  end if;
  v_deck := public.anki_deck_id(p_user_id, p_deck, coalesce(p_create_deck, false));

  -- 本人のカードか確かめる
  if exists (select 1 from unnest(p_card_ids) x
             where not exists (select 1 from public.anki_cards c where c.user_id = p_user_id and c.id = x)) then
    raise exception 'このユーザーのものでないカード、または無いカードが入っています';
  end if;

  -- 子カード・下書きもいっしょに
  select array_agg(distinct c.id) into v_ids
  from public.anki_cards c
  where c.user_id = p_user_id
    and (c.id = any (p_card_ids) or c.parent_card_id = any (p_card_ids) or c.draft_parent_card_id = any (p_card_ids));

  -- 子カードだけを親とちがうデッキへ移すのは止める
  if exists (select 1 from public.anki_cards c
             where c.id = any (v_ids) and c.parent_card_id is not null and not (c.parent_card_id = any (v_ids))
               and exists (select 1 from public.anki_cards p where p.id = c.parent_card_id and p.deck_id <> v_deck)) then
    raise exception '子カードだけを親とちがうデッキへは移せません。親のカードの id を入れてください(子はいっしょに移ります)';
  end if;

  select jsonb_object_agg(c.id, d.name) into v_before
  from public.anki_cards c join public.anki_decks d on d.id = c.deck_id
  where c.id = any (v_ids) and c.deck_id <> v_deck;

  update public.anki_cards c
  set deck_id = v_deck, version = c.version + 1, updated_at = now()
  where c.user_id = p_user_id and c.id = any (v_ids) and c.deck_id <> v_deck;
  get diagnostics v_count = row_count;

  perform public.anki_log(p_user_id, 'anki_move_cards',
    jsonb_build_object('card_ids', p_card_ids, 'deck', p_deck, 'create_deck', p_create_deck),
    jsonb_build_object('decks', coalesce(v_before, '{}'::jsonb)),
    jsonb_build_object('deck', p_deck, 'deck_id', v_deck, 'moved', v_count));
  return v_count;
end;
$$;

-- デッキだけの 1 日の上限を変える(新規・復習)。null = 変えない、-1 = 上限を消してプリセットどおりに戻す
--   新しく作った子デッキは上限が空(= プリセットどおり。Default は 9999)なので、
--   その子デッキだけを選んで勉強したときに新規が一度に出すぎないよう、親デッキと同じ上限を入れるときに使う
create or replace function public.anki_set_deck_limits(
  p_user_id uuid,
  p_deck text,
  p_new_limit integer default null,
  p_review_limit integer default null
)
returns table (deck text, new_limit integer, review_limit integer)
language plpgsql
set search_path = ''
as $$
declare
  v_before public.anki_decks;
  v_after  public.anki_decks;
begin
  perform public.anki_check_user(p_user_id);
  if p_new_limit is null and p_review_limit is null then
    raise exception '変える上限がありません(p_new_limit か p_review_limit を入れてください。-1 で上限を消す)';
  end if;
  if coalesce(p_new_limit, 0) < -1 or coalesce(p_new_limit, 0) > 9999
     or coalesce(p_review_limit, 0) < -1 or coalesce(p_review_limit, 0) > 9999 then
    raise exception '上限は 0〜9999 で書いてください(-1 = 上限を消す)';
  end if;
  select * into v_before from public.anki_decks d where d.user_id = p_user_id and d.name = p_deck;
  if not found then
    raise exception 'デッキ「%」がありません(anki_decks で一覧が見られます)', p_deck;
  end if;

  update public.anki_decks d
  set new_limit = case when p_new_limit is null then d.new_limit when p_new_limit = -1 then null else p_new_limit end,
      review_limit = case when p_review_limit is null then d.review_limit when p_review_limit = -1 then null else p_review_limit end,
      updated_at = now()
  where d.id = v_before.id
  returning * into v_after;

  perform public.anki_log(p_user_id, 'anki_set_deck_limits',
    jsonb_build_object('deck', p_deck, 'new_limit', p_new_limit, 'review_limit', p_review_limit),
    jsonb_build_object('new_limit', v_before.new_limit, 'review_limit', v_before.review_limit),
    jsonb_build_object('new_limit', v_after.new_limit, 'review_limit', v_after.review_limit));
  deck := v_after.name; new_limit := v_after.new_limit; review_limit := v_after.review_limit;
  return next;
end;
$$;

-- チャットの Claude 用(管理者 = コネクタ・SQL Editor 専用)。アプリからは呼べない
revoke all on function public.anki_move_cards(uuid, uuid[], text, boolean) from public, anon, authenticated;
revoke all on function public.anki_set_deck_limits(uuid, text, integer, integer) from public, anon, authenticated;
