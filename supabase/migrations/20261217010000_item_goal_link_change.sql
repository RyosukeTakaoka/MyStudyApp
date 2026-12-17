-- =====================================================================
-- 予定と「週のやること」のつながりを、アプリで変えられるようにする(箱のつじつまを合わせる)
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ。2回実行しても大丈夫です)
--         20261123020000_goal_boxes_month_plans.sql のあとに実行してください。
--
-- 今まで: 予定のチェックを付けた・外したときだけ、つながっている週のやることの箱を埋める・戻していた。
-- これから: チェック済みの予定の「つなぎ先」(week_goal_title・week_goal_boxes)や日付が変わったときも、
--           前のつなぎ先の箱を戻してから、新しいつなぎ先の箱を埋める。
--           (チェックを外すのと、つなぎ先を変えるのを同時に送ったときも、前のつなぎ先の箱を戻す)
--
-- テーブルの形は変えません。トリガーの関数と、トリガーが動く条件だけを入れかえます。
-- 箱を埋める・戻す決め方(その曜日の箱 → 小さい番号 / 選んだ箱だけ)は今までと同じです。
-- =====================================================================

create or replace function public.items_fill_week_goal()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  g        record;
  v_pass   integer;
  v_fill   boolean;
  v_date   date;
  v_title  text;
  v_wanted integer[];
  v_dow    integer;
  v_monday date;
  v_day    text;
  v_box    integer;
  v_boxes  integer[];
begin
  -- 1回目: 前のつなぎ先の箱を戻す(前はチェック済みで、チェックかつなぎ先か日付が変わったとき)
  -- 2回目: 新しいつなぎ先の箱を埋める(今チェック済みで、チェックかつなぎ先か日付が変わったとき)
  for v_pass in 1..2 loop
    if v_pass = 1 then
      continue when not old.done or old.week_goal_title is null;
      v_fill   := false;
      v_date   := old.date;
      v_title  := old.week_goal_title;
      v_wanted := old.week_goal_boxes;
    else
      continue when not new.done or new.week_goal_title is null;
      v_fill   := true;
      v_date   := new.date;
      v_title  := new.week_goal_title;
      v_wanted := new.week_goal_boxes;
    end if;

    v_dow    := extract(isodow from v_date)::integer;                -- 1 = 月 … 7 = 日
    v_monday := v_date - (v_dow - 1);
    v_day    := (array['月','火','水','木','金','土','日'])[v_dow];

    select * into g from public.week_goals
    where user_id = new.user_id and week_start = v_monday and title = v_title
    order by sort_order limit 1;
    continue when not found;

    -- 予定に「どの箱か」(week_goal_boxes)が決めてあれば、その箱だけを埋める・戻す。
    -- 数は箱に出る番号(問題番号の始まり box_start があれば問題番号。例 178)。範囲の外の数は無視する
    if coalesce(cardinality(v_wanted), 0) > 0 then
      select coalesce(array_agg(distinct n - coalesce(g.box_start, 1) + 1), '{}') into v_boxes
      from unnest(v_wanted) as n
      where n - coalesce(g.box_start, 1) + 1 between 1 and g.target_count;
      continue when cardinality(v_boxes) = 0;
      if v_fill then
        update public.week_goals
        set done_boxes = (select array_agg(distinct b) from unnest(done_boxes || v_boxes) as b)
        where id = g.id;
      else
        update public.week_goals
        set done_boxes = coalesce((select array_agg(b) from unnest(done_boxes) as b where not (b = any (v_boxes))), '{}')
        where id = g.id;
      end if;
      continue;
    end if;

    v_box := null;
    if v_fill then
      -- まだの箱のうち、その日の曜日の箱(名前が同じ、または7つで名前の無い箱の同じ曜日)を先に、無ければ小さい番号から
      select b into v_box
      from generate_series(1, g.target_count) as b
      where not (b = any (g.done_boxes))
      order by case
                 when b <= cardinality(g.box_labels) and g.box_labels[b] = v_day then 0
                 when g.target_count = 7 and b = v_dow
                      and (b > cardinality(g.box_labels) or coalesce(g.box_labels[b], '') = '') then 0
                 else 1
               end, b
      limit 1;
      if v_box is not null then
        update public.week_goals set done_boxes = array_append(done_boxes, v_box) where id = g.id;
      end if;
    else
      -- 戻すときは、その日の曜日の箱を先に、無ければいちばん大きい番号の箱を1つ戻す
      select b into v_box
      from unnest(g.done_boxes) as b
      order by case
                 when b <= cardinality(g.box_labels) and g.box_labels[b] = v_day then 0
                 when g.target_count = 7 and b = v_dow
                      and (b > cardinality(g.box_labels) or coalesce(g.box_labels[b], '') = '') then 0
                 else 1
               end, b desc
      limit 1;
      if v_box is not null then
        update public.week_goals set done_boxes = array_remove(done_boxes, v_box) where id = g.id;
      end if;
    end if;
  end loop;
  return null;
end;
$$;

-- チェックが変わったとき、またはチェック済みの予定のつなぎ先・日付が変わったときに動く
drop trigger if exists items_fill_week_goal on public.items;
create trigger items_fill_week_goal
  after update of done, week_goal_title, week_goal_boxes, date on public.items
  for each row
  when (
    (old.done or new.done)
    and (old.done is distinct from new.done
         or old.week_goal_title is distinct from new.week_goal_title
         or old.week_goal_boxes is distinct from new.week_goal_boxes
         or old.date is distinct from new.date)
  )
  execute function public.items_fill_week_goal();
