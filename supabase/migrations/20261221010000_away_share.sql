-- 離脱(予定のタイマーなしでアプリを閉じていた時間)を、端末どうしで共有する(12/21)
--
-- 1. away_state: いちばん新しい離脱(1人 1 行)。
--    アプリを閉じた端末が since(閉じた時刻)を書き、ended_at を空にする。
--    次にどれかの端末でアプリを開いたら、その端末が [since, 開いた時刻] を study_sessions に
--    「離脱」として書いて(id は since から決めるので、二重にはならない)、ended_at に終わりの時刻を書く。
--    (iPhone で閉じて iPad で戻ったときも、iPad で離脱が終わる。iPhone はあとで開いたとき、
--     ended_at が入っているのを見て、自分では書かない)
-- 2. 離脱の記録(科目「離脱」)を、勉強時間に数えないようにする(is_exam_study・app_is_study)。
--    関数の中身は、勉強ではない科目のならびに '離脱' を足しただけで、ほかは同じ。
--
-- 今あるテーブルの形は変えない(新しいテーブルを足すだけ)。

create table if not exists public.away_state (
  user_id    uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  since      timestamptz not null,
  device     text,
  ended_at   timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.away_state enable row level security;

drop policy if exists "away_state: 自分の行だけ" on public.away_state;
create policy "away_state: 自分の行だけ" on public.away_state
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.away_state to authenticated;

CREATE OR REPLACE FUNCTION public.is_exam_study(p_subject text, p_title text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when coalesce(trim(p_subject), '') in ('学校', '授業', '生活', '食事', '休憩', '睡眠', '移動', '自由', '風呂', '家事', '離脱') then false
    when coalesce(p_title, '') !~* '(anki|勉強|復習|暗記|問題|答練|演習)'
         and (coalesce(p_title, '') ~ '(授業|プログラミング)'
              or trim(coalesce(p_title, '')) = '学校'
              or trim(coalesce(p_title, '')) ~ '^学校[(（・]') then false
    when trim(p_subject) in ('鑑定理論', '行政法規', '民法', '経済', '会計') then true
    when coalesce(p_title, '') ~* '(anki|勉強|復習|暗記|問題|答練|演習)' then true
    when coalesce(p_title, '') ~ '(食事|朝食|昼食|夕食|夜食|朝ごはん|昼ごはん|夜ごはん|ご飯|ごはん|弁当|風呂|入浴|シャワー|睡眠|就寝|寝る|起床|昼寝|仮眠|休憩|移動|通学|登校|下校|帰宅|身支度|支度|自由時間|家事)' then false
    else true
  end;
$function$;

CREATE OR REPLACE FUNCTION public.app_is_study(p_subject text, p_title text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when coalesce(trim(p_subject), '') in ('生活', '食事', '休憩', '睡眠', '移動', '自由', '風呂', '家事', '離脱') then false
    when coalesce(p_title, '') !~ '(Anki|anki|ANKI|勉強|復習|暗記|問題|答練|演習)'
         and (coalesce(p_title, '') ~ '(授業|プログラミング)'
              or trim(coalesce(p_title, '')) = '学校'
              or trim(coalesce(p_title, '')) ~ '^学校[(（・]') then false
    when trim(coalesce(p_subject, '')) in ('鑑定理論', '行政法規', '民法', '経済', '会計', '学校') then true
    when coalesce(p_title, '') ~ '(Anki|anki|ANKI|勉強|復習|暗記|問題|答練|演習)' then true
    when coalesce(p_title, '') ~ '(食事|朝食|昼食|夕食|夜食|朝ごはん|昼ごはん|夜ごはん|ご飯|ごはん|弁当|風呂|入浴|シャワー|睡眠|就寝|寝る|起床|昼寝|仮眠|休憩|移動|通学|登校|下校|帰宅|身支度|支度|自由時間|家事)' then false
    else true
  end;
$function$;
