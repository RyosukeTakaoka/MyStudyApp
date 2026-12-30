-- =====================================================================
-- Anki: 間違いメモを、裏(答え)ではなく「解説」に入れる(12/30 本人の希望「間違いメモは回答に入れない」)
--
-- ・anki_append_memo … 使い方(引数・返り値・タグ)は今までと同じ。書く場所だけ、裏の線の下 → 「解説」に変わる
--     - 「解説」の中の【間違いメモ】の枠に、新しいものを上にして足す。枠が無ければ【全体の地図】の前(地図も無ければ先頭)に作る
--     - 自分の解説が無い子カード(と、その下書き)は、親カードの解説に足す(アプリは、そのとき親の解説を出すため)
-- ・前からあったメモは、12/30 に anki_update_note で「解説」へ移した(162 枚。分けたカードの写し 33 枚は裏から外しただけ)
-- ・テーブルの形は変えない。何回実行してもよい
-- =====================================================================

create or replace function public.anki_append_memo(p_user_id uuid, p_note_id uuid, p_memo text)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  c_open  constant text := '<div data-memo="1" style="margin:0 0 1em"><b>【間違いメモ】</b><br>';
  c_map   constant text := '<b>【全体の地図】</b>';
  v_note  public.anki_notes;
  v_to    uuid := p_note_id;
  v_text  text;
  v_memo  text := btrim(p_memo);
  v_pos   integer;
  v_out   jsonb;
begin
  if coalesce(v_memo, '') = '' then
    raise exception 'メモが空です';
  end if;
  select * into v_note from public.anki_notes where id = p_note_id and user_id = p_user_id and deleted_at is null;
  if v_note.id is null then
    raise exception 'ノートが見つかりません: %', p_note_id;
  end if;
  v_text := coalesce(v_note.fields->>'解説', '');
  if v_text = '' then
    select n.id, coalesce(n.fields->>'解説', '') into v_to, v_text
    from public.anki_cards c
    join public.anki_cards p on p.id = coalesce(c.parent_card_id, c.draft_parent_card_id)
    join public.anki_notes n on n.id = p.note_id and n.deleted_at is null
    where c.note_id = p_note_id and c.user_id = p_user_id
    limit 1;
    if v_to is null then
      v_to := p_note_id;
      v_text := '';
    end if;
  end if;

  if strpos(v_memo, '📝') = 0 then
    v_memo := '📝' || v_memo;
  end if;
  v_pos := strpos(v_text, c_open);
  if v_pos > 0 then
    v_pos := v_pos + length(c_open);
    v_text := left(v_text, v_pos - 1) || v_memo || '<br>' || substr(v_text, v_pos);
  else
    v_pos := greatest(strpos(v_text, c_map), 1);
    v_text := left(v_text, v_pos - 1) || c_open || v_memo || '</div>' || substr(v_text, v_pos);
  end if;

  v_out := public.anki_update_note(p_user_id, v_to, jsonb_build_object('解説', v_text), array['間違いメモ'], '{}');
  if v_to <> p_note_id then
    v_out := public.anki_update_note(p_user_id, p_note_id, null, array['間違いメモ'], '{}');
  end if;
  return v_out;
end;
$$;
