-- =====================================================================
-- Anki: 「1 周目は Again を最後に」(プリセットごとのオン・オフ)
--
-- 12/15 本人の希望「1 周目だけ特例で終わらせる」「2 周目以降のやり直しは 10 分でいい」
--   オンのとき: その日の復習と新規をすべて 1 回ずつ出し終えるまで、学習中のカード(「もう一度」を押したカードなど)は出さない。
--               1 周目が終わったら、「もう一度」を押した順にまとめて出る。そのあとは再学習ステップ(10 分)どおり
--   オフのとき: これまでどおり(時刻が来た学習中のカードを先に出す)
--
-- 値は Claude が anki_set_again_after_first_pass を呼んで変える(anki_* テーブルに直接書かない決まり)。
-- 変えた前と後は anki_change_log に残る。アプリは次に Anki タブを読みこみ直したときに新しい値を使う。
-- =====================================================================

alter table public.anki_presets
  add column if not exists again_after_first_pass boolean not null default false;

create or replace function public.anki_set_again_after_first_pass(
  p_user_id uuid,
  p_preset_name text,
  p_on boolean
)
returns table (preset_id uuid, name text, again_after_first_pass boolean)
language plpgsql
set search_path = ''
as $$
declare
  v_preset public.anki_presets;
  v_after  public.anki_presets;
begin
  perform public.anki_check_user(p_user_id);

  if p_on is null then
    raise exception 'p_on に true か false を入れてください';
  end if;

  select * into v_preset from public.anki_presets p where p.user_id = p_user_id and p.name = p_preset_name;
  if not found then
    raise exception 'プリセットが見つかりません: %', p_preset_name;
  end if;

  update public.anki_presets p
  set again_after_first_pass = p_on
  where p.id = v_preset.id
  returning * into v_after;

  perform public.anki_log(p_user_id, 'anki_set_again_after_first_pass',
    jsonb_build_object('preset', v_preset.name, 'on', p_on),
    jsonb_build_object('again_after_first_pass', v_preset.again_after_first_pass),
    jsonb_build_object('again_after_first_pass', v_after.again_after_first_pass));

  return query select v_after.id, v_after.name, v_after.again_after_first_pass;
end;
$$;

-- Claude(SQL)専用。アプリ・ブラウザからは呼べない(ほかの Claude 用の関数と同じ)
revoke all on function public.anki_set_again_after_first_pass(uuid, text, boolean) from public, anon, authenticated;
