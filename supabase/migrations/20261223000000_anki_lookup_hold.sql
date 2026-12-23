-- =====================================================================
-- 「あとで調べる」を押したカードは、説明が入るまで出さない(12/23 本人の希望)
--
-- ・しるし(anki_lookup_marks)に、説明が入った時刻の列 explained_at を足す
--     空      = 説明待ち。アプリはこのカードを出さない・残りの枚数に数えない
--     入っている = 説明が入った。今までどおり出る(しるしは残る)
-- ・Claude は、解説を書いたあとに anki_lookup_explained を呼ぶ(呼ぶまでカードは出ない)
-- ・覚え具合(FSRS)・出る日は変えない。止まっているあいだに期日がすぎたら、戻った日に出る
-- ・答えの記録は変えない。列を 1 つ足すだけ。何回実行してもよい
-- =====================================================================

alter table public.anki_lookup_marks add column if not exists explained_at timestamptz;

comment on table public.anki_lookup_marks is
  'Anki の勉強中に、ユーザーが「あとで調べる」としるしをつけたカード。つけ外しはアプリ(anki_set_lookup_marks)、explained_at は Claude(anki_lookup_explained)';
comment on column public.anki_lookup_marks.explained_at is
  '説明が入った時刻。空のあいだは「説明待ち」で、アプリはこのカードを出さない';

-- しるしをつける・外す。説明が入ったあとにもう一度押したら、また「説明待ち」にもどる
-- (同じものを何回送っても同じ結果になる。説明が入る前に押した分があとから届いても、説明待ちにはもどさない)
create or replace function public.anki_set_lookup_marks(p_marks jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
  m       jsonb;
  v_card  uuid;
  v_at    timestamptz;
  v_count integer := 0;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if jsonb_typeof(p_marks) <> 'array' then
    raise exception 'p_marks は配列にしてください';
  end if;
  for m in select * from jsonb_array_elements(p_marks) loop
    v_card := (m->>'card_id')::uuid;
    -- 自分のカードだけ
    if not exists (select 1 from public.anki_cards c where c.id = v_card and c.user_id = v_user) then
      continue;
    end if;
    if coalesce((m->>'on')::boolean, true) then
      v_at := least(coalesce((m->>'at')::timestamptz, now()), now());
      insert into public.anki_lookup_marks as l (user_id, card_id, created_at)
      values (v_user, v_card, v_at)
      on conflict (user_id, card_id) do update
        set created_at = excluded.created_at, explained_at = null
        where l.explained_at < excluded.created_at;
    else
      delete from public.anki_lookup_marks l
      where l.user_id = v_user and l.card_id = v_card;
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- 説明が入ったカードを、また出るようにする。解説を書いた「あと」に呼ぶ。変わった枚数を返す
-- (解説が空のカードは止める。しるしが無いカード・もう説明が入っているカードは何もしない)
create or replace function public.anki_lookup_explained(p_user_id uuid, p_card_ids uuid[])
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_empty text;
  v_count integer;
begin
  perform public.anki_check_user(p_user_id);
  -- 子カードは、自分の解説が空なら親の解説がアプリに出る
  select string_agg(c.id::text, ', ') into v_empty
  from public.anki_cards c
  join public.anki_notes n on n.id = c.note_id
  left join public.anki_cards pc on pc.id = c.parent_card_id
  left join public.anki_notes pn on pn.id = pc.note_id
  where c.user_id = p_user_id and c.id = any (p_card_ids)
    and coalesce(btrim(n.fields->>'解説'), '') = '' and coalesce(btrim(pn.fields->>'解説'), '') = '';
  if v_empty is not null then
    raise exception '解説が空のカードがあります。先に anki_update_note で解説を入れてください: %', v_empty;
  end if;
  update public.anki_lookup_marks l set explained_at = now()
  where l.user_id = p_user_id and l.card_id = any (p_card_ids) and l.explained_at is null;
  get diagnostics v_count = row_count;
  perform public.anki_log(p_user_id, 'anki_lookup_explained', jsonb_build_object('card_ids', p_card_ids), null,
                          jsonb_build_object('changed', v_count));
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------
-- 読む関数を合わせる(アプリの枚数と同じになるように、説明待ちのカードを数えない)
-- ---------------------------------------------------------------------

-- 検索: is:lookup(説明待ち)を足す。is:due は説明待ちを入れない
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
                                 || ' and not c.parent_paused and c.child_state is distinct from ''resting'''
                                 || ' and not exists (select 1 from public.anki_lookup_marks l where l.card_id = c.id and l.explained_at is null)', today)
          when 'suspended' then 'c.suspended'
          when 'buried' then format('(c.buried_until is not null and c.buried_until >= %s)', today)
          when 'child' then 'c.parent_card_id is not null'
          when 'parent' then 'exists (select 1 from public.anki_cards ch where ch.parent_card_id = c.id)'
          when 'paused' then 'c.parent_paused'
          when 'resting' then 'c.child_state = ''resting'''
          when 'lookup' then 'exists (select 1 from public.anki_lookup_marks l where l.card_id = c.id and l.explained_at is null)'
          when 'draft' then '(c.draft_parent_card_id is not null and c.parent_card_id is null)'
          else null end;
        if cond is null then
          raise exception 'is:% は使えません(new / learn / review / due / suspended / buried / child / parent / paused / resting / draft / lookup)', v;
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
    select c.*, d2.name as dname,
           (not c.suspended and not c.parent_paused and c.child_state is distinct from 'resting'
            and not exists (select 1 from public.anki_lookup_marks l where l.card_id = c.id and l.explained_at is null)) as avail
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

-- 日ごとの枚数と予想時間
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
      and not exists (select 1 from public.anki_lookup_marks l where l.card_id = c.id and l.explained_at is null)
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

-- 毎朝の分析。left_due に説明待ちを入れない。lookup_waiting(説明待ちのカード)を足す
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
          and not exists (select 1 from public.anki_lookup_marks l where l.card_id = c.id and l.explained_at is null)
        group by c.deck_id) s join public.anki_decks d on d.id = s.deck_id), '[]'),
    -- 「あとで調べる」を押して、まだ説明が入っていないカード(今の時点。古い順)
    'lookup_waiting', coalesce((select jsonb_agg(jsonb_build_object(
        'card_id', c.id, 'note_id', n.id, 'deck', d.name, 'front', left(public.anki_plain(n.fields->>'Front'), 120),
        'marked_at', l.created_at) order by l.created_at)
        from public.anki_lookup_marks l
        join public.anki_cards c on c.id = l.card_id
        join public.anki_notes n on n.id = c.note_id and n.deleted_at is null
        join public.anki_decks d on d.id = c.deck_id
        where l.user_id = p_user_id and l.explained_at is null), '[]'))
  into v;
  return v;
end;
$$;

-- 権限: Claude 用の関数は、管理者(コネクタ・SQL Editor)専用。アプリからは呼べない
do $$
declare
  f text;
begin
  foreach f in array array[
    'anki_lookup_explained(uuid, uuid[])', 'anki_search_condition(text)', 'anki_decks(uuid)',
    'anki_forecast(uuid, date, integer)', 'anki_daily_report(uuid, date)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end;
$$;
revoke all on function public.anki_set_lookup_marks(jsonb) from public, anon;
grant execute on function public.anki_set_lookup_marks(jsonb) to authenticated;
