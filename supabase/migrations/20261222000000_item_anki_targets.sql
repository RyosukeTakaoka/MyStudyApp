-- Anki の予定に「種類(デッキ)と枚数」をつける(アプリは、その枚数に答え終わったら予定を自動で完了にする)
--
-- ・items.anki_targets に、[{"deck":"論点","count":30}] の形で入れる
--     deck  = デッキの名前(子デッキもふくむ)。null なら全部のデッキ
--     count = 枚数。無い(null)なら「残りが 0 になるまで」
--   [] は「枚数では完了にしない」
-- ・何も入れなければ、題名から読み取る(「TAC:論点Anki ① 30枚」→ 論点 30枚)
-- ・replace_plan の予定に "anki" を書けば、題名より優先する
-- 何回実行しても大丈夫です。今ある列・データは消しません。

alter table public.items add column if not exists anki_targets jsonb;
comment on column public.items.anki_targets is
  'Anki の予定の種類と枚数 [{"deck":"論点","count":30}]。count が無ければ残り0まで。deck が null なら全部。空の配列なら枚数では完了にしない';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'items_anki_targets_array' and conrelid = 'public.items'::regclass) then
    alter table public.items add constraint items_anki_targets_array
      check (anki_targets is null or jsonb_typeof(anki_targets) = 'array');
  end if;
end $$;

-- 短い呼び名を、デッキの名前にする(「基準」→「鑑定評価基準」)
create or replace function public.anki_target_deck(p_name text)
returns text language sql immutable set search_path to '' as $$
  select case trim(coalesce(p_name, ''))
    when '' then null
    when '全部' then null
    when '基準' then '鑑定評価基準'
    else trim(p_name)
  end;
$$;

-- 題名から種類と枚数を読み取る。はっきりしないとき(ほかのことも書いてあるなど)は [] を返す
create or replace function public.anki_targets_from_title(p_title text)
returns jsonb language plpgsql immutable set search_path to '' as $$
declare
  -- 全角の数字とかっこは、半角にそろえてから読む
  v_title text := replace(translate(coalesce(p_title, ''), E'\uFF10\uFF11\uFF12\uFF13\uFF14\uFF15\uFF16\uFF17\uFF18\uFF19\uFF08\uFF09', '0123456789()'), E'\n', ' ');
  v_text  text := '';
  v_depth integer := 0;
  v_char  text;
  v_seg   text;
  v_match text[];
  v_found boolean := false;
  v_out   jsonb := '[]'::jsonb;
begin
  -- 「なければ○○」は、ほかのことが残る予定
  if v_title !~* 'anki' or v_title ~ 'なければ' then return '[]'::jsonb; end if;
  -- 音読・暗唱だけの予定(カードに答えない)
  if v_title ~ '(音読|暗唱)' and v_title !~ '(答|解く)' then return '[]'::jsonb; end if;

  -- 「→」で区切る(かっこの中の「→」は区切りにしない)
  for v_char in select c from regexp_split_to_table(v_title, '') as c loop
    if v_char = '(' then v_depth := v_depth + 1;
    elsif v_char = ')' then v_depth := greatest(v_depth - 1, 0);
    end if;
    v_text := v_text || case when v_char <> '→' then v_char when v_depth > 0 then '、' else E'\n' end;
  end loop;
  -- 「○○Anki」が続けて書いてあるときも、1つずつに分ける
  v_text := regexp_replace(v_text, '(基準|論点|会計|経済|民法|行政法規)[ ]*Anki', E'\n\\&', 'gi');

  foreach v_seg in array string_to_array(v_text, E'\n') loop
    v_match := regexp_match(v_seg, '^(基準|論点|会計|経済|民法|行政法規)[ ]*Anki(.*)$', 'i');
    if v_match is not null then
      if v_match[2] ~ '([^0-9]|^)0枚?まで' or v_match[2] ~ 'を0に' then
        v_out := v_out || jsonb_build_array(jsonb_build_object('deck', public.anki_target_deck(v_match[1])));
      elsif v_match[2] ~ '[1-9][0-9]{0,2} *枚' then
        v_out := v_out || jsonb_build_array(jsonb_build_object(
          'deck', public.anki_target_deck(v_match[1]),
          'count', (regexp_match(v_match[2], '([1-9][0-9]{0,2}) *枚'))[1]::integer));
      else
        return '[]'::jsonb;                    -- 枚数が書いていない
      end if;
      v_found := true;
    elsif v_seg ~* 'anki' and v_seg ~ '[^0-9]0枚?まで' then
      v_out := v_out || '[{"deck": null}]'::jsonb;   -- 「残ったAnkiを0まで」= 全部のデッキ
      v_found := true;
    elsif v_found and trim(v_seg) <> '' and v_seg !~ '^ *(音読|暗唱|回答|答え)' then
      return '[]'::jsonb;                      -- 「→ほかのこと」が残る予定
    end if;
  end loop;
  return v_out;
end;
$$;

-- "anki" に書いた中身を確かめて、そろえる(replace_plan 用。まちがいは、その場で知らせる)
create or replace function public.anki_targets_checked(p_user_id uuid, p_targets jsonb)
returns jsonb language plpgsql stable set search_path to '' as $$
declare
  v_item  jsonb;
  v_deck  text;
  v_count integer;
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
    v_out := v_out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('count', v_count))
                                        || jsonb_build_object('deck', v_deck));
  end loop;
  return v_out;
end;
$$;

-- 予定を足した・題名を変えたとき、種類と枚数を題名から入れる
-- (アプリや replace_plan で決めたものは変えない。ここではエラーを出さない = 同期を止めない)
create or replace function public.items_fill_anki_targets()
returns trigger language plpgsql set search_path to '' as $$
begin
  if new.anki_targets is null then
    new.anki_targets := public.anki_targets_from_title(new.title);
  elsif tg_op = 'UPDATE' then
    -- 題名から入れたままなら、題名を変えたときに枚数もついていく(16枚 → 20枚)
    if new.title is distinct from old.title
       and new.anki_targets is not distinct from old.anki_targets
       and old.anki_targets = public.anki_targets_from_title(old.title) then
      new.anki_targets := public.anki_targets_from_title(new.title);
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists items_fill_anki_targets on public.items;
create trigger items_fill_anki_targets
  before insert or update of title, anki_targets on public.items
  for each row execute function public.items_fill_anki_targets();

-- 予定の入れ直し: "anki" を書けるようにする(ほかは今までと同じ)
create or replace function public.replace_plan(p_user_id uuid, p_date date, p_goal text, p_items jsonb)
returns table(deleted_count integer, inserted_count integer)
language plpgsql set search_path to '' as $$
declare
  v_today    date := (now() at time zone 'Asia/Tokyo')::date;
  v_deleted  integer;
  v_inserted integer;
begin
  if p_date < v_today then
    raise exception '過去の日付(%)は入れ直せません。今日(%)以降の日付を指定してください。', p_date, v_today;
  end if;
  if not exists (select 1 from auth.users where id = p_user_id) then
    raise exception 'user_id が見つかりません: %', p_user_id;
  end if;

  if p_goal is not null then
    insert into public.days (user_id, date, goal)
    values (p_user_id, p_date, p_goal)
    on conflict (user_id, date) do update set goal = excluded.goal;
  end if;

  delete from public.items
  where user_id = p_user_id and date = p_date and source = 'claude' and done = false;
  get diagnostics v_deleted = row_count;

  insert into public.items (user_id, date, kind, start_time, end_time, title, subject, sort_order, note, steps, cautions, week_goal_title, week_goal_boxes, anki_targets)
  select p_user_id, p_date, x.kind, x.start_time, x.end_time, x.title,
         coalesce(nullif(x.subject, ''), 'その他'), coalesce(x.sort_order, 0), x.note,
         coalesce(x.steps, '[]'::jsonb), coalesce(x.cautions, '[]'::jsonb),
         nullif(trim(coalesce(x.goal, '')), ''),  -- つながる週のやることの題名
         coalesce(x.goal_boxes, '{}'),            -- その予定が埋める箱(箱に出る番号。例 {178} や {176,177})
         public.anki_targets_checked(p_user_id, x.anki)  -- Anki の種類と枚数(省略すると題名から)
  from jsonb_to_recordset(coalesce(p_items, '[]'::jsonb))
       as x(kind text, start_time time, end_time time, title text, subject text,
            sort_order integer, note text, steps jsonb, cautions jsonb, goal text, goal_boxes integer[], anki jsonb);
  get diagnostics v_inserted = row_count;

  return query select v_deleted, v_inserted;
end;
$$;

-- トリガーはアプリの人(authenticated)としても動くので、題名を読む関数は使えるようにする
revoke all on function public.anki_target_deck(text) from public, anon;
revoke all on function public.anki_targets_from_title(text) from public, anon;
revoke all on function public.anki_targets_checked(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.replace_plan(uuid, date, text, jsonb) from public, anon, authenticated;
grant execute on function public.anki_target_deck(text) to authenticated, service_role;
grant execute on function public.anki_targets_from_title(text) to authenticated, service_role;
grant execute on function public.anki_targets_checked(uuid, jsonb) to service_role;
grant execute on function public.replace_plan(uuid, date, text, jsonb) to service_role;

-- もう入っている、今日からあとの予定にも入れる
update public.items
set anki_targets = public.anki_targets_from_title(title)
where anki_targets is null and done = false
  and date >= (now() at time zone 'Asia/Tokyo')::date;
