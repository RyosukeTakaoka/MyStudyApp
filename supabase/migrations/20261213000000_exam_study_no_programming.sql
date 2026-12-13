-- =====================================================================
-- 累計の勉強時間(3000時間の帯)から、学校の授業とプログラミングも外す
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ。2回実行しても大丈夫です)
--
-- 前は科目「学校」と生活だけを外していたので、科目「その他」の「プログラミング」は累計に入っていました。
-- これからは、題名に「授業」「プログラミング」がある区間と、「学校」「学校(答案返却)」のような
-- 学校そのものの区間も外します(アプリの StudyKind と同じ決まり)。
-- 題名に Anki・勉強・復習・暗記・問題・答練・演習 があれば、今までどおり入れます
-- (例「家→プログラミング:経済Anki」は移動中の Anki なので入れる)。
-- 記録そのもの(study_sessions)は変えません。
-- =====================================================================

create or replace function public.is_exam_study(p_subject text, p_title text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(trim(p_subject), '') in ('学校', '生活', '食事', '休憩', '睡眠', '移動', '自由', '風呂', '家事') then false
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
