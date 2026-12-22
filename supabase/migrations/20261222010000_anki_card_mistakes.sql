-- =====================================================================
-- Anki の「よくある間違い」(同じ間違いをしたら、答え合わせで紫のマーカーを引く)
--
-- ・キーワード(anki_card_keywords)と同じ要領で、チャットの Claude がカードごとに決めておく
-- ・種類は 2 つ
--     wrong   = 書きまちがえる言葉。打った答えに入っていたら、その部分が紫になる(例「判断」→ 正しくは「意思決定」)
--     missing = いつも抜ける言葉。打った答えに無ければ、正しい答えのその部分が紫になる(例「利害関係者の」)
-- ・採点(キーワードの自動判定・ボタン)は変わらない。色と説明を出すだけ
-- ・今あるテーブルは変えない。新しいテーブル anki_card_mistakes を 1 つ足すだけ
-- ・何回実行してもよい
-- =====================================================================

create table if not exists public.anki_card_mistakes (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id    uuid not null references public.anki_cards (id) on delete cascade,
  kind       text not null,
  text       text not null,                  -- wrong: まちがいの言葉 / missing: 抜ける言葉(答えに書いてあるとおり)
  aliases    text[] not null default '{}',   -- wrong: ほかのまちがい方 / missing: 書いてあれば OK な言いかえ
  correct    text,                           -- 正しい言葉(wrong だけ)
  note       text,                           -- ひとことの説明(覚え方など)
  sort_order integer not null default 0,
  source     text not null default 'claude',
  updated_at timestamptz not null default now(),
  constraint anki_card_mistakes_kind_check check (kind in ('wrong', 'missing')),
  constraint anki_card_mistakes_text_check check (length(text) between 1 and 200)
);
create index if not exists anki_card_mistakes_card_idx on public.anki_card_mistakes (card_id);
create index if not exists anki_card_mistakes_user_idx on public.anki_card_mistakes (user_id);

comment on table public.anki_card_mistakes is
  'Anki のカードごとの「よくある間違い」。書くのは anki_set_mistakes だけ。アプリは読んで、同じ間違いに紫のマーカーを引く';

revoke all on public.anki_card_mistakes from anon, authenticated;
grant select on public.anki_card_mistakes to authenticated;
alter table public.anki_card_mistakes enable row level security;
drop policy if exists "anki_card_mistakes: 自分の行だけ読む" on public.anki_card_mistakes;
create policy "anki_card_mistakes: 自分の行だけ読む" on public.anki_card_mistakes
  for select to authenticated using ((select auth.uid()) = user_id);

-- 裏の「答え」の部分(線のあとに 📝 か【間違いメモ】があれば、線より上だけ)。アプリの splitMemo と同じ
create or replace function public.anki_answer_part(p_back text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when strpos(lower(coalesce(p_back, '')), '<hr') > 0
         and substr(p_back, strpos(lower(p_back), '<hr')) ~ '(📝|【間違いメモ】)'
    then left(p_back, strpos(lower(p_back), '<hr') - 1)
    else coalesce(p_back, '')
  end;
$$;

-- よくある間違いを入れる・入れかえる(そのカードの分は全部入れかわる。[] で全部消す)。入れた数を返す
-- p_mistakes の例:
--   [{"wrong":"判断","correct":"意思決定","note":"意思決定 = 決めること"},
--    {"wrong":"不利益な","aliases":["悪影響"],"correct":"不利な"},
--    {"missing":"利害関係者の"}]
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

  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'text', text, 'aliases', aliases, 'correct', correct, 'note', note)
                            order by sort_order), '[]')
  into v_before from public.anki_card_mistakes where card_id = p_card_id;

  delete from public.anki_card_mistakes where card_id = p_card_id;
  insert into public.anki_card_mistakes (user_id, card_id, kind, text, aliases, correct, note, sort_order)
  select p_user_id, p_card_id,
         case when x ? 'wrong' then 'wrong' else 'missing' end,
         btrim(coalesce(x->>'wrong', x->>'missing')),
         coalesce((select array_agg(btrim(a)) from jsonb_array_elements_text(x->'aliases') a), '{}'),
         case when x ? 'wrong' then nullif(btrim(x->>'correct'), '') end,
         nullif(btrim(x->>'note'), ''),
         (ord * 10)::integer
  from jsonb_array_elements(p_mistakes) with ordinality as e(x, ord);
  get diagnostics v_count = row_count;

  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'text', text, 'aliases', aliases, 'correct', correct, 'note', note)
                            order by sort_order), '[]')
  into v_after from public.anki_card_mistakes where card_id = p_card_id;
  if v_before is distinct from v_after then
    insert into public.anki_change_log (user_id, actor, function, args, before, after)
    values (p_user_id, 'claude', 'anki_set_mistakes', jsonb_build_object('card_id', p_card_id), v_before, v_after);
  end if;
  return v_count;
end;
$$;

-- まとめて: [{"card_id":"…","mistakes":[…]}, …]。1 つでもまちがいがあれば、全部入らない。入れた数を返す
create or replace function public.anki_set_mistakes_bulk(p_user_id uuid, p_items jsonb)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_item  jsonb;
  v_total integer := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'p_items は配列にしてください(例 ''[{"card_id":"…","mistakes":[{"wrong":"…","correct":"…"}]}]'')';
  end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_total := v_total + public.anki_set_mistakes(p_user_id, (v_item->>'card_id')::uuid, v_item->'mistakes');
  end loop;
  return v_total;
end;
$$;

-- 決めてある「よくある間違い」を、最近 p_days 日の答えで何回したか(多い順)。
-- answers = そのカードに打って答えた回数、hits = そのうち同じ間違いをした回数、last_hit = 最後にした時刻
create or replace function public.anki_mistake_report(p_user_id uuid, p_days integer default 14, p_limit integer default 50)
returns table (card_id uuid, front text, kind text, mistake text, correct text, hits bigint, answers bigint, last_hit timestamptz)
language plpgsql
stable
set search_path = ''
as $$
begin
  perform public.anki_check_user(p_user_id);
  return query
  with typed as (
    select r.card_id as cid, r.reviewed_at as at, public.anki_norm(r.typed_text) as answer
    from public.anki_reviews r
    where r.user_id = p_user_id and r.reviewed_at > now() - make_interval(days => p_days)
      and r.kind <> 'undo' and coalesce(btrim(r.typed_text), '') <> ''
      and r.card_id in (select k.card_id from public.anki_card_mistakes k where k.user_id = p_user_id)
      and not exists (select 1 from public.anki_reviews u where u.undoes_review_id = r.id)
  ), judged as (
    select m.id, t.at,
           (exists (select 1 from unnest(array_prepend(m.text, m.aliases)) w
                    where strpos(t.answer, public.anki_norm(w)) > 0)) = (m.kind = 'wrong') as hit
    from public.anki_card_mistakes m join typed t on t.cid = m.card_id
    where m.user_id = p_user_id
  )
  select m.card_id, left(public.anki_plain(n.fields->>'Front'), 80), m.kind, m.text, m.correct,
         count(*) filter (where j.hit), count(*), max(j.at) filter (where j.hit)
  from judged j
  join public.anki_card_mistakes m on m.id = j.id
  join public.anki_cards c on c.id = m.card_id
  join public.anki_notes n on n.id = c.note_id
  group by m.id, m.card_id, n.fields, m.kind, m.text, m.correct
  order by 6 desc, 8 desc nulls last
  limit p_limit;
end;
$$;

revoke all on function public.anki_set_mistakes(uuid, uuid, jsonb) from public, anon, authenticated;
revoke all on function public.anki_set_mistakes_bulk(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.anki_mistake_report(uuid, integer, integer) from public, anon, authenticated;
grant execute on function public.anki_set_mistakes(uuid, uuid, jsonb) to service_role;
grant execute on function public.anki_set_mistakes_bulk(uuid, jsonb) to service_role;
grant execute on function public.anki_mistake_report(uuid, integer, integer) to service_role;
