-- 2026-12-21 Anki カードの「解説」欄
--
-- anki_notes.fields(jsonb)に、Front(表)・Back(裏)と並べて「解説」を入れられるようにします。
-- 解説は、出典・たとえ・考え方・参考の文・「※」の注意書きなど、答えそのものでないもの。
-- アプリは答えを見たあとに、答えの下の別の枠で出します。採点(キーワード・色)には使いません。
--
-- 変えるもの(テーブルの形は変えません。関数を作り直すだけです)
--   anki_update_note : 「解説」だけは、もとから無くても足せる。空文字を渡すと「解説」のキーを消す
--   anki_add_notes   : fields に「解説」があれば一緒に入れる
-- 変えないもの
--   anki_children_add : もとから表と裏しか入れない(子カードのノートには解説を入れない。
--                       アプリは、子カードに自分の解説が無いときは親の解説を出す)
--   anki_card_detail  : fields をそのまま返すので、そのまま
--   anki_search_condition : fields::text を見るので、解説の言葉でも見つかる。「解説:*言葉*」の形も使える
--
-- 中身は 20261209000000_anki.sql の同じ関数(本番と同じことを 12/21 に確かめた)に、上の直しを足したものです。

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
      -- 「解説」だけは、もとから無くても足せる(ほかのフィールドは今までどおり、あるものだけ)
      if k <> '解説' and not v_old.fields ? k then
        raise exception 'フィールド「%」はありません(あるのは %)', k, (select string_agg(x, '・') from jsonb_object_keys(v_old.fields) x);
      end if;
    end loop;
  end if;
  update public.anki_notes n set
    -- 「解説」に空文字を渡したら、解説のキーを消す
    fields = case when coalesce(p_fields->>'解説', 'x') = ''
                  then (n.fields || p_fields) - '解説'
                  else n.fields || coalesce(p_fields, '{}') end,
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
    values (p_user_id, v_type,
            -- 「解説」があれば一緒に入れる(空なら入れない)
            jsonb_build_object('Front', v_front, 'Back', v_back)
              || case when coalesce(v_note#>>'{fields,解説}', '') <> ''
                      then jsonb_build_object('解説', v_note#>>'{fields,解説}') else '{}'::jsonb end,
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
