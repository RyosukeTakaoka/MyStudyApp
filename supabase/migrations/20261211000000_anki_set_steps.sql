-- =====================================================================
-- Anki: 学習ステップ・再学習ステップ(「もう一度」を押したあと何分後に出すか)を変える関数
--
-- 12/11 本人の依頼「鑑定評価基準で間違えたら、もう一度を 1 分にしてほしい」
--   それまで: 学習ステップ 1分・10分、再学習ステップ 10分
--   このあと: 再学習ステップを 1分 にする(このファイルは関数を作るだけ。値は Claude が関数を呼んで変える)
--
-- Claude は anki_* テーブルに直接書かない決まりなので、プリセットもこの関数で変える。
-- 変えた前と後は anki_change_log に残る。アプリは次に Anki タブを開いたとき(読みこみ直したとき)に新しい値を使う。
-- =====================================================================

-- p_preset_name: プリセットの名前(例 '鑑定評価基準（ランク順）')。null なら、そのユーザーのプリセットが 1 つだけのときにそれを使う
-- p_learn_steps / p_relearn_steps: 分の配列(例 '{1}' や '{1,10}')。null なら変えない。'{}' は「ステップなし」
create or replace function public.anki_set_steps(
  p_user_id uuid,
  p_preset_name text,
  p_learn_steps double precision[] default null,
  p_relearn_steps double precision[] default null
)
returns table (preset_id uuid, name text, learn_steps double precision[], relearn_steps double precision[])
language plpgsql
set search_path = ''
as $$
declare
  v_preset public.anki_presets;
  v_count  integer;
  v_after  public.anki_presets;
begin
  perform public.anki_check_user(p_user_id);

  if p_learn_steps is null and p_relearn_steps is null then
    raise exception '変えるステップがありません(p_learn_steps か p_relearn_steps のどちらかを入れてください)';
  end if;
  if exists (select 1 from unnest(coalesce(p_learn_steps, '{}') || coalesce(p_relearn_steps, '{}')) as x
             where x is null or x <= 0 or x > 60 * 24 * 7) then
    raise exception 'ステップは 0 より大きく 7 日(10080 分)以下の分で書いてください: % / %', p_learn_steps, p_relearn_steps;
  end if;

  if p_preset_name is null then
    select count(*) into v_count from public.anki_presets p where p.user_id = p_user_id;
    if v_count <> 1 then
      raise exception 'プリセットが % 個あります。p_preset_name で名前を指定してください', v_count;
    end if;
    select * into v_preset from public.anki_presets p where p.user_id = p_user_id;
  else
    select * into v_preset from public.anki_presets p where p.user_id = p_user_id and p.name = p_preset_name;
    if not found then
      raise exception 'プリセットが見つかりません: %', p_preset_name;
    end if;
  end if;

  update public.anki_presets p
  set learn_steps = coalesce(p_learn_steps, p.learn_steps),
      relearn_steps = coalesce(p_relearn_steps, p.relearn_steps)
  where p.id = v_preset.id
  returning * into v_after;

  perform public.anki_log(p_user_id, 'anki_set_steps',
    jsonb_build_object('preset', v_preset.name, 'learn_steps', p_learn_steps, 'relearn_steps', p_relearn_steps),
    jsonb_build_object('learn_steps', v_preset.learn_steps, 'relearn_steps', v_preset.relearn_steps),
    jsonb_build_object('learn_steps', v_after.learn_steps, 'relearn_steps', v_after.relearn_steps));

  return query select v_after.id, v_after.name, v_after.learn_steps, v_after.relearn_steps;
end;
$$;

-- Claude(SQL)専用。アプリ・ブラウザからは呼べない(ほかの Claude 用の関数と同じ)
revoke all on function public.anki_set_steps(uuid, text, double precision[], double precision[]) from public, anon, authenticated;
