-- =====================================================================
-- Anki: 本人がアプリの中で「問題文(表)」と「よくある間違い」を直せるようにする(12/28 本人の希望)
--
-- ・anki_app_edit_fronts  … カードの表を直す。変わるのは表だけ(裏・解説・キーワード・覚え具合・出る日はそのまま)
-- ・anki_app_set_mistakes … よくある間違い(まちがいの言葉 → 正しい言葉、いつも抜ける言葉)を足す・直す・消す
-- ・どちらも、ログインした本人のカードだけ。電波がなくて同じものが 2 回届いても、結果は同じ
-- ・anki_set_mistakes(チャットの Claude 用)は、本人がアプリで入れた分(source = 'app')を消さないように直す
-- ・テーブルの形は変えない。何回実行してもよい
-- =====================================================================

-- 表を直す。p_edits の例: [{"note_id":"…","front":"<div>…</div>"}]。直した数を返す
-- (消えたノート・ほかの人のノート・空の表は、とばす。エラーにすると、アプリの送る列がそこで止まってしまうため)
create or replace function public.anki_app_edit_fronts(p_edits jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
  m       jsonb;
  v_old   public.anki_notes;
  v_front text;
  v_count integer := 0;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if p_edits is null or jsonb_typeof(p_edits) <> 'array' then
    raise exception 'p_edits は配列にしてください';
  end if;
  for m in select * from jsonb_array_elements(p_edits) loop
    v_front := m->>'front';
    select * into v_old from public.anki_notes
    where id = (m->>'note_id')::uuid and user_id = v_user and deleted_at is null and fields ? 'Front'
    for update;
    if not found or public.anki_plain(v_front) = '' or v_old.fields->>'Front' = v_front then
      continue;
    end if;
    update public.anki_notes n set
      fields = n.fields || jsonb_build_object('Front', v_front),
      sort_field = public.anki_plain(v_front),
      check_key = public.anki_norm(v_front)
    where n.id = v_old.id;
    update public.anki_cards set updated_at = now() where note_id = v_old.id;
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (v_user, 'app', 'anki_app_edit_fronts', jsonb_build_object('note_id', v_old.id, 'at', m->'at'),
            jsonb_build_object('fields', jsonb_build_object('Front', v_old.fields->>'Front')),
            jsonb_build_object('fields', jsonb_build_object('Front', v_front)));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- そのカードの「よくある間違い」を、記録(anki_change_log)用の形にする
create or replace function public.anki_mistakes_json(p_card_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'text', text, 'aliases', aliases, 'correct', correct,
                                               'note', note, 'source', source) order by sort_order, kind, text), '[]')
  from public.anki_card_mistakes where card_id = p_card_id;
$$;

-- よくある間違いを足す・直す・消す。変えた数を返す。p_changes の例:
--   [{"on":true,"id":"…","card_id":"…","kind":"wrong","text":"保護要件","correct":"対抗要件","note":null},
--    {"on":true,"id":"…","card_id":"…","kind":"missing","text":"利害関係者の"},
--    {"on":false,"id":"…","card_id":"…"}]
-- id はアプリで作る(同じ id がもうあれば、直す)。Claude が入れた分を直すと、本人の分(source = 'app')になる
create or replace function public.anki_app_set_mistakes(p_changes jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user   uuid := auth.uid();
  m        jsonb;
  v_id     uuid;
  v_card   uuid;
  v_kind   text;
  v_text   text;
  v_before jsonb;
  v_after  jsonb;
  v_count  integer := 0;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'p_changes は配列にしてください';
  end if;
  for m in select * from jsonb_array_elements(p_changes) loop
    v_id := (m->>'id')::uuid;
    v_card := (m->>'card_id')::uuid;
    if v_id is null or not exists (select 1 from public.anki_cards c where c.id = v_card and c.user_id = v_user) then
      continue;
    end if;
    v_before := public.anki_mistakes_json(v_card);
    if coalesce((m->>'on')::boolean, true) then
      v_kind := m->>'kind';
      v_text := left(btrim(m->>'text'), 200);
      if v_kind is null or v_kind not in ('wrong', 'missing') or coalesce(public.anki_norm(v_text), '') = '' then
        continue;
      end if;
      insert into public.anki_card_mistakes as k (id, user_id, card_id, kind, text, correct, note, sort_order, source)
      values (v_id, v_user, v_card, v_kind, v_text,
              case when v_kind = 'wrong' then nullif(left(btrim(m->>'correct'), 200), '') end,
              nullif(btrim(m->>'note'), ''),
              coalesce((select max(x.sort_order) from public.anki_card_mistakes x where x.card_id = v_card), 0) + 10,
              'app')
      on conflict (id) do update set
        kind = excluded.kind, text = excluded.text, correct = excluded.correct, note = excluded.note,
        aliases = case when k.kind = excluded.kind then k.aliases else '{}' end,
        source = 'app', updated_at = now()
      where k.user_id = v_user and k.card_id = excluded.card_id
        and (k.kind, k.text, k.correct, k.note) is distinct from
            (excluded.kind, excluded.text, excluded.correct, excluded.note);
    else
      delete from public.anki_card_mistakes k where k.id = v_id and k.user_id = v_user and k.card_id = v_card;
    end if;
    v_after := public.anki_mistakes_json(v_card);
    if v_before is distinct from v_after then
      insert into public.anki_change_log (user_id, actor, function, args, before, after)
      values (v_user, 'app', 'anki_app_set_mistakes', jsonb_build_object('card_id', v_card, 'id', v_id), v_before, v_after);
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;

-- チャットの Claude 用(20261222010000_anki_card_mistakes.sql の作り直し)。変わったところは 2 つだけ:
--   ・入れかわるのは Claude が入れた分だけ。本人がアプリで入れた分(source = 'app')は残る
--   ・本人の分と同じ言葉は、二重に入れない
create or replace function public.anki_set_mistakes(p_user_id uuid, p_card_id uuid, p_mistakes jsonb)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_answer text;
  v_before jsonb;
  v_after  jsonb;
  v_count  integer;
  m        jsonb;
  w        text;
begin
  perform public.anki_check_user(p_user_id);
  select public.anki_norm(public.anki_answer_part(n.fields->>'Back')) into v_answer
  from public.anki_cards c join public.anki_notes n on n.id = c.note_id
  where c.id = p_card_id and c.user_id = p_user_id;
  if not found then
    raise exception 'カードが見つかりません: %', p_card_id;
  end if;
  if p_mistakes is null or jsonb_typeof(p_mistakes) <> 'array' then
    raise exception 'p_mistakes は配列にしてください(例 ''[{"wrong":"判断","correct":"意思決定"},{"missing":"利害関係者の"}]'')';
  end if;

  for m in select * from jsonb_array_elements(p_mistakes) loop
    if jsonb_typeof(m) <> 'object' or (m ? 'wrong') = (m ? 'missing') then
      raise exception '1 つずつ、"wrong"(まちがいの言葉)か "missing"(抜ける言葉)のどちらか 1 つを書いてください: %', m;
    end if;
    if m ? 'aliases' and jsonb_typeof(m->'aliases') <> 'array' then
      raise exception 'aliases は配列にしてください: %', m;
    end if;
    -- 言葉が空・記号だけだと、何も見つけられない
    for w in select coalesce(m->>'wrong', m->>'missing', '')
             union all select jsonb_array_elements_text(coalesce(m->'aliases', '[]')) loop
      if public.anki_norm(w) = '' or length(w) > 200 then
        raise exception '言葉が空か、長すぎます(200 文字まで): %', m;
      end if;
      -- 正しい答えに出てくる言葉を「まちがい」にすると、正しく書いても紫になってしまう
      if m ? 'wrong' and strpos(v_answer, public.anki_norm(w)) > 0 then
        raise exception '「%」は正しい答えにも出てくるので、まちがいの言葉にできません。前後の言葉もつけて、答えに無い形にしてください', w;
      end if;
    end loop;
    if m ? 'missing' and strpos(v_answer, public.anki_norm(m->>'missing')) = 0 then
      raise exception '「%」が正しい答えに見つかりません。答えに書いてあるとおりに書いてください', m->>'missing';
    end if;
  end loop;

  v_before := public.anki_mistakes_json(p_card_id);

  delete from public.anki_card_mistakes where card_id = p_card_id and source <> 'app';
  insert into public.anki_card_mistakes (user_id, card_id, kind, text, aliases, correct, note, sort_order)
  select p_user_id, p_card_id,
         case when x ? 'wrong' then 'wrong' else 'missing' end,
         btrim(coalesce(x->>'wrong', x->>'missing')),
         coalesce((select array_agg(btrim(a)) from jsonb_array_elements_text(x->'aliases') a), '{}'),
         case when x ? 'wrong' then nullif(btrim(x->>'correct'), '') end,
         nullif(btrim(x->>'note'), ''),
         (ord * 10)::integer
  from jsonb_array_elements(p_mistakes) with ordinality as e(x, ord)
  where not exists (
    select 1 from public.anki_card_mistakes k
    where k.card_id = p_card_id and k.source = 'app'
      and k.kind = case when x ? 'wrong' then 'wrong' else 'missing' end
      and public.anki_norm(k.text) = public.anki_norm(coalesce(x->>'wrong', x->>'missing')));
  get diagnostics v_count = row_count;

  v_after := public.anki_mistakes_json(p_card_id);
  if v_before is distinct from v_after then
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (p_user_id, 'claude', 'anki_set_mistakes', jsonb_build_object('card_id', p_card_id), v_before, v_after);
  end if;
  return v_count;
end;
$$;

revoke all on function public.anki_app_edit_fronts(jsonb) from public, anon;
grant execute on function public.anki_app_edit_fronts(jsonb) to authenticated;
revoke all on function public.anki_app_set_mistakes(jsonb) from public, anon;
grant execute on function public.anki_app_set_mistakes(jsonb) to authenticated;
revoke all on function public.anki_mistakes_json(uuid) from public, anon, authenticated;
grant execute on function public.anki_mistakes_json(uuid) to service_role;
revoke all on function public.anki_set_mistakes(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.anki_set_mistakes(uuid, uuid, jsonb) to service_role;
