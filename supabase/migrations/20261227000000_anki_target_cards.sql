-- 時間のデッキ: Anki の予定に「出すカード」と「デッキの名前」を書けるようにする
--
-- 12/27 本人の依頼「時間で何の Anki か決まっているものは、その日だけの子デッキのようにして、
--   何時から何時という感じのデッキ名にしてほしい」
--
-- ・items.anki_targets の 1 つ分に、"cards"(カードの id。出す順)と "name"(デッキの名前)を足せる
--     [{"deck":"鑑定評価基準","count":2,"name":"価格時点","cards":["…","…"]}]
-- ・カードは元のデッキから動かさない(anki_* のテーブルは何も変えない)
-- ・変えるのは、replace_plan が "anki" の中身を確かめる関数だけ。"cards" の無い書き方は、今までと同じ結果になる
-- 何回実行しても大丈夫です。

create or replace function public.anki_targets_checked(p_user_id uuid, p_targets jsonb)
returns jsonb language plpgsql stable set search_path to '' as $$
declare
  v_item  jsonb;
  v_deck  text;
  v_count integer;
  v_cards jsonb;
  v_found integer;
  v_roots text[];
  v_out   jsonb := '[]'::jsonb;
begin
  if p_targets is null or jsonb_typeof(p_targets) = 'null' then return null; end if;
  if jsonb_typeof(p_targets) <> 'array' then
    raise exception 'anki は [{"deck":"論点","count":30}] の形で書いてください: %', p_targets;
  end if;
  for v_item in select * from jsonb_array_elements(p_targets) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'anki は [{"deck":"論点","count":30}] の形で書いてください: %', p_targets;
    end if;
    v_deck := public.anki_target_deck(v_item ->> 'deck');
    if v_deck is not null
       and not exists (select 1 from public.anki_decks d where d.user_id = p_user_id and d.name = v_deck) then
      raise exception 'anki のデッキが見つかりません: %(select name from anki_decks で確かめてください)', v_deck;
    end if;
    if coalesce(v_item ->> 'count', '0') !~ '^[0-9]{1,3}$' then
      raise exception 'anki の count は 1〜999 の数で書いてください(残り0までなら count を書かない): %', v_item;
    end if;
    v_count := nullif(coalesce(v_item ->> 'count', '0')::integer, 0);

    -- 出すカードが決まっているとき
    v_cards := nullif(v_item -> 'cards', 'null'::jsonb);
    if v_cards is not null then
      if jsonb_typeof(v_cards) <> 'array' or jsonb_array_length(v_cards) not between 1 and 200 then
        raise exception 'anki の cards は、カードの id を 1〜200 個ならべてください: %', v_item;
      end if;
      if exists (select 1 from jsonb_array_elements_text(v_cards) c
                 where c is null or c !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
        raise exception 'anki の cards に、カードの id でないものがあります: %', v_cards;
      end if;
      -- 同じカードは 1 つにして、書いた順のまま
      select jsonb_agg(x.id order by x.ord) into v_cards
      from (select lower(e.c) as id, min(e.ord) as ord
            from jsonb_array_elements_text(v_cards) with ordinality as e(c, ord) group by lower(e.c)) x;
      select count(*), array_agg(distinct split_part(d.name, '::', 1)) into v_found, v_roots
      from public.anki_cards k
      join public.anki_notes n on n.id = k.note_id and n.deleted_at is null
      join public.anki_decks d on d.id = k.deck_id
      where k.user_id = p_user_id
        and k.id in (select c::uuid from jsonb_array_elements_text(v_cards) c);
      if v_found <> jsonb_array_length(v_cards) then
        raise exception 'anki の cards に、見つからないカードがあります(% 枚のうち % 枚だけ見つかりました)', jsonb_array_length(v_cards), v_found;
      end if;
      v_count := v_found;
      if v_deck is null and cardinality(v_roots) = 1 then v_deck := v_roots[1]; end if;
    end if;

    v_out := v_out || jsonb_build_array(
      jsonb_strip_nulls(jsonb_build_object(
        'count', v_count,
        'name', nullif(trim(coalesce(v_item ->> 'name', '')), ''),
        'cards', v_cards))
      || jsonb_build_object('deck', v_deck));
  end loop;
  return v_out;
end;
$$;
revoke all on function public.anki_targets_checked(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.anki_targets_checked(uuid, jsonb) to service_role;

comment on column public.items.anki_targets is
  'Anki の予定の種類と枚数 [{"deck":"論点","count":30}]。count が無ければ残り0まで。deck が null なら全部。cards(カードの id。出す順)と name があれば、そのカードだけの時間のデッキになる。空の配列なら枚数では完了にしない';
