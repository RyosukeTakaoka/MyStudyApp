-- =====================================================================
-- 科目「授業」(学校の授業そのもの)を足す(12/20)
--
-- サーバーの累計の勉強時間(3000時間の帯)からも、科目「授業」の時間を外す。
-- 変えたのは、関数の最初の in (...) に '授業' を足したところだけ
-- (ほかは 20261213000000_exam_study_no_programming.sql と同じ)。
-- ※ データベースへの反映は、チャットの Claude が先にしています(12/21 に反映ずみを確認)。
--   このファイルは記録として残すものです。もう一度流しても同じ結果になります。
-- 記録そのもの(study_sessions)は変えません。
-- =====================================================================

create or replace function public.is_exam_study(p_subject text, p_title text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(trim(p_subject), '') in ('学校', '授業', '生活', '食事', '休憩', '睡眠', '移動', '自由', '風呂', '家事') then false
    when coalesce(p_title, '') !~* '(anki|勉強|復習|暗記|問題|答練|演習)'
         and (coalesce(p_title, '') ~ '(授業|プログラミング)'
              or trim(coalesce(p_title, '')) = '学校'
              or trim(coalesce(p_title, '')) ~ '^学校[(（・]') then false
    when trim(p_subject) in ('鑑定理論', '行政法規', '民法', '経済', '会計') then true
    when coalesce(p_title, '') ~* '(anki|勉強|復習|暗記|問題|答練|演習)' then true
    when coalesce(p_title, '') ~ '(食事|朝食|昼食|夕食|夜食|朝ごはん|昼ごはん|夜ごはん|ご飯|ごはん|弁当|風呂|入浴|シャワー|睡眠|就寝|寝る|起床|昼寝|仮眠|休憩|移動|通学|登校|下校|帰宅|身支度|支度|自由時間|家事)' then false
    else true
  end;
$$;
