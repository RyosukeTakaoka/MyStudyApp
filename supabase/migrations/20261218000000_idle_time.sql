-- =====================================================================
-- 「やっていない時間」を減らす仕組み(12/18)
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ。2回実行しても大丈夫です)
--         ※ アプリを TestFlight に上げる「前」に実行してください
--
-- 入っているもの:
--   1. 新しいテーブル anki_lookup_marks(Anki の「あとで調べる」のしるし)と、つけ外しする関数
--   2. study_sessions に列 pause_reason を足す(勉強のタイマーを止めた理由。列の追加だけ)
--   3. 読むだけの関数 idle_report(勉強の予定ごとに、タイマーが動いていた分・離れていた分)
--
-- 守っていること:
--   ・今あるテーブルの形は変えない・消さない(study_sessions は列を 1 つ足すだけ)
--   ・答えの記録(anki_reviews)は書きかえない・消さない(idle_report が読むだけ)
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Anki の「あとで調べる」
--    勉強中に答えを見て「あとで調べたい」と思ったカードにつけるしるし。
--    答えのボタン(もう一度・良い など)や FSRS には何もしない。しるしだけ
-- ---------------------------------------------------------------------

create table if not exists public.anki_lookup_marks (
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  card_id     uuid not null references public.anki_cards (id) on delete cascade,
  created_at  timestamptz not null default now(),   -- しるしをつけた時刻
  primary key (user_id, card_id)
);

comment on table public.anki_lookup_marks is
  'Anki の勉強中に、ユーザーが「あとで調べる」としるしをつけたカード。アプリが anki_set_lookup_marks で書く。Claude は読むだけ';

revoke all on public.anki_lookup_marks from anon, authenticated;
grant select on public.anki_lookup_marks to authenticated;
alter table public.anki_lookup_marks enable row level security;
drop policy if exists "anki_lookup_marks: 自分の行だけ読む" on public.anki_lookup_marks;
create policy "anki_lookup_marks: 自分の行だけ読む" on public.anki_lookup_marks
  for select to authenticated using ((select auth.uid()) = user_id);

-- しるしをつける・外す(まとめて)。p_marks: [{"card_id": "…", "on": true, "at": "2026-12-18T01:23:45Z"}, …]
-- 同じものを何回送っても同じ結果になる(電波がないあいだにためた分を、あとでまとめて送っても大丈夫)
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
      insert into public.anki_lookup_marks (user_id, card_id, created_at)
      values (v_user, v_card, v_at)
      on conflict do nothing;
    else
      delete from public.anki_lookup_marks l
      where l.user_id = v_user and l.card_id = v_card;
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.anki_set_lookup_marks(jsonb) from public, anon;
grant execute on function public.anki_set_lookup_marks(jsonb) to authenticated;


-- ---------------------------------------------------------------------
-- 2. 勉強のタイマーを止めた理由(study_sessions.pause_reason)
--    アプリで「一時停止」「記録して終了」を押したあと、1タップで選ぶ(選ばなくてもよい = null)
-- ---------------------------------------------------------------------

alter table public.study_sessions add column if not exists pause_reason text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'study_sessions_pause_reason_check' and conrelid = 'public.study_sessions'::regclass
  ) then
    alter table public.study_sessions add constraint study_sessions_pause_reason_check
      check (pause_reason is null or pause_reason in ('調べ物', 'トイレ・水', '休憩', '別の勉強へ', 'なんとなく'));
  end if;
end;
$$;

comment on column public.study_sessions.pause_reason is
  '勉強のタイマーを止めた理由(調べ物 / トイレ・水 / 休憩 / 別の勉強へ / なんとなく)。選ばなかったら null。アプリが書く';


-- ---------------------------------------------------------------------
-- 3. idle_report(読むだけ)
--    その日の「勉強の予定」1つごとに、予定の分・タイマーが動いていた分・3分以上の空白(回数と合計)・
--    Anki で 3分以上アプリの外にいた答えの合計を返す。
--    勉強の予定 = kind 'block'・開始と終了の時刻あり・睡眠の行でない・科目が「生活」でない・
--                 アプリの StudyKind で勉強・題名に ごはん/食事/休憩 などが無い(アプリの IdleRules と同じ)
--    タイマーの記録も、アプリと同じ決まりで「勉強」の区間だけを数える(Anki タブの記録もふくむ)
--    今日の分は、今の時刻までで数える。まだ始まっていない予定は出さない
-- ---------------------------------------------------------------------

-- アプリの StudyKind.isStudy と同じ決まり(科目「学校」は勉強。is_exam_study とはそこがちがう)
create or replace function public.app_is_study(p_subject text, p_title text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(trim(p_subject), '') in ('生活', '食事', '休憩', '睡眠', '移動', '自由', '風呂', '家事') then false
    when coalesce(p_title, '') !~ '(Anki|anki|ANKI|勉強|復習|暗記|問題|答練|演習)'
         and (coalesce(p_title, '') ~ '(授業|プログラミング)'
              or trim(coalesce(p_title, '')) = '学校'
              or trim(coalesce(p_title, '')) ~ '^学校[(（・]') then false
    when trim(coalesce(p_subject, '')) in ('鑑定理論', '行政法規', '民法', '経済', '会計', '学校') then true
    when coalesce(p_title, '') ~ '(Anki|anki|ANKI|勉強|復習|暗記|問題|答練|演習)' then true
    when coalesce(p_title, '') ~ '(食事|朝食|昼食|夕食|夜食|朝ごはん|昼ごはん|夜ごはん|ご飯|ごはん|弁当|風呂|入浴|シャワー|睡眠|就寝|寝る|起床|昼寝|仮眠|休憩|移動|通学|登校|下校|帰宅|身支度|支度|自由時間|家事)' then false
    else true
  end;
$$;

revoke all on function public.app_is_study(text, text) from public, anon;
grant execute on function public.app_is_study(text, text) to authenticated;

create or replace function public.idle_report(p_user_id uuid, p_date date)
returns table (
  item_id              uuid,
  start_time           time,
  end_time             time,
  title                text,
  subject              text,
  done                 boolean,
  planned_minutes      numeric,   -- 予定の分(今日は今の時刻まで)
  timer_minutes        numeric,   -- そのうち、勉強のタイマーが動いていた分(重なりは1回だけ)
  gap_count            integer,   -- 3分以上の空白の回数(予定の始まり・終わりのすきまもふくむ)
  gap_minutes          numeric,   -- 3分以上の空白の合計
  anki_away_minutes    numeric    -- この予定の時間に答えた Anki で、3分以上アプリの外にいた分(ms_background)の合計
)
language plpgsql
stable
set search_path = ''
as $$
declare
  b        record;
  s        record;
  w_start  timestamptz;
  w_end    timestamptz;
  v_cursor timestamptz;
  v_active interval;
  v_gap    interval;
  v_gaps   interval;
  v_count  integer;
  v_min    constant interval := interval '3 minutes';
begin
  for b in
    select i.id, i.start_time, i.end_time, i.title, i.subject, i.done
    from public.items i
    where i.user_id = p_user_id
      and i.date = p_date
      and i.kind = 'block'
      and i.source is distinct from 'sleep'
      and i.start_time is not null and i.end_time is not null and i.end_time > i.start_time
      and coalesce(trim(i.subject), '') <> '生活'
      and public.app_is_study(i.subject, i.title)
      and i.title !~ '(昼ごはん|晩ごはん|朝ごはん|夕ごはん|夜ごはん|ごはん|昼食|夕食|朝食|食事|休憩)'
    order by i.start_time, i.sort_order
  loop
    w_start := (p_date + b.start_time) at time zone 'Asia/Tokyo';
    w_end   := least((p_date + b.end_time) at time zone 'Asia/Tokyo', now());
    continue when w_end <= w_start;   -- まだ始まっていない

    v_cursor := w_start;
    v_active := interval '0';
    v_gaps   := interval '0';
    v_count  := 0;
    -- 勉強のタイマーの区間を、予定の時間に切りそろえて、早い順に見る
    for s in
      select greatest(ss.started_at, w_start) as a, least(ss.ended_at, w_end) as z
      from public.study_sessions ss
      where ss.user_id = p_user_id
        and ss.started_at < w_end and ss.ended_at > w_start
        and public.app_is_study(ss.subject, ss.title)
      order by 1
    loop
      continue when s.z <= v_cursor;   -- もう数えた区間の中に入っている
      if s.a > v_cursor then
        v_gap := s.a - v_cursor;
        if v_gap >= v_min then
          v_gaps := v_gaps + v_gap;
          v_count := v_count + 1;
        end if;
        v_active := v_active + (s.z - s.a);
      else
        v_active := v_active + (s.z - v_cursor);
      end if;
      v_cursor := s.z;
    end loop;
    -- 最後の区間のあと、予定の終わり(今日は今の時刻)までのすきま
    v_gap := w_end - v_cursor;
    if v_gap >= v_min then
      v_gaps := v_gaps + v_gap;
      v_count := v_count + 1;
    end if;

    item_id           := b.id;
    start_time        := b.start_time;
    end_time          := b.end_time;
    title             := b.title;
    subject           := b.subject;
    done              := b.done;
    planned_minutes   := round((extract(epoch from (w_end - w_start)) / 60)::numeric, 1);
    timer_minutes     := round((extract(epoch from v_active) / 60)::numeric, 1);
    gap_count         := v_count;
    gap_minutes       := round((extract(epoch from v_gaps) / 60)::numeric, 1);
    select round(coalesce(sum(r.ms_background), 0) / 60000.0, 1) into anki_away_minutes
    from public.anki_reviews r
    where r.user_id = p_user_id
      and r.reviewed_at >= w_start and r.reviewed_at < w_end
      and r.ms_background >= 180000;
    return next;
  end loop;
end;
$$;

comment on function public.idle_report(uuid, date) is
  '勉強の予定ごとの「予定の分・タイマーが動いていた分・3分以上の空白・Anki で外にいた分」。読むだけ(Claude の分析用)';

-- Claude が SQL で読むための関数(アプリからは呼ばない)
revoke all on function public.idle_report(uuid, date) from public, anon, authenticated;
