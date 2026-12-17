-- =====================================================================
-- Anki の勉強画面で、答えを見たときに「気をつけよう」と思ったところにつけるハイライト(黄色)
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ)
--
-- ・今あるテーブルは変えません。新しいテーブル anki_answer_highlights を 1 つ足すだけです
-- ・ハイライトはカードの文(ノート)の「答えの中の文字」につくので、次にそのカードが出たときも残ります
-- ・iPhone と iPad で同じハイライトが見えます
-- ・アプリは読むだけ。つける・外すのは関数 anki_set_answer_highlights だけ(ほかの Anki のテーブルと同じ決まり)
-- ・形は anki_cloze_marks(穴抜きの ★)と同じです
-- =====================================================================

create table if not exists public.anki_answer_highlights (
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  note_id     uuid not null references public.anki_notes (id) on delete cascade,
  word        text not null,                  -- ハイライトした文字(例「調査が実施される場合」)
  occurrence  integer not null default 0,     -- 答えの中で、その文字の何回目か(0 = 1回目)
  created_at  timestamptz not null default now(),
  primary key (user_id, note_id, word, occurrence),
  check (occurrence >= 0),
  check (length(word) between 1 and 500)
);

comment on table public.anki_answer_highlights is
  'Anki の答えで、ユーザーが気をつけようと思ったところ(ハイライト)。アプリが anki_set_answer_highlights で書く。Claude は読むだけ';

revoke all on public.anki_answer_highlights from anon, authenticated;
grant select on public.anki_answer_highlights to authenticated;
alter table public.anki_answer_highlights enable row level security;
drop policy if exists "anki_answer_highlights: 自分の行だけ読む" on public.anki_answer_highlights;
create policy "anki_answer_highlights: 自分の行だけ読む" on public.anki_answer_highlights
  for select to authenticated using ((select auth.uid()) = user_id);

-- ハイライトをつける・外す(まとめて)。p_marks: [{"note_id": "…", "word": "…", "occurrence": 0, "on": true}, …]
-- 同じものを何回送っても同じ結果になる(電波がないあいだにためた分を、あとでまとめて送っても大丈夫)
create or replace function public.anki_set_answer_highlights(p_marks jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
  m       jsonb;
  v_note  uuid;
  v_count integer := 0;
begin
  if v_user is null then
    raise exception 'ログインしてください';
  end if;
  if jsonb_typeof(p_marks) <> 'array' then
    raise exception 'p_marks は配列にしてください';
  end if;
  for m in select * from jsonb_array_elements(p_marks) loop
    v_note := (m->>'note_id')::uuid;
    -- 自分のノートだけ
    if not exists (select 1 from public.anki_notes n where n.id = v_note and n.user_id = v_user) then
      continue;
    end if;
    if coalesce((m->>'on')::boolean, true) then
      insert into public.anki_answer_highlights (user_id, note_id, word, occurrence)
      values (v_user, v_note, left(m->>'word', 500), coalesce((m->>'occurrence')::integer, 0))
      on conflict do nothing;
    else
      delete from public.anki_answer_highlights h
      where h.user_id = v_user and h.note_id = v_note
        and h.word = left(m->>'word', 500) and h.occurrence = coalesce((m->>'occurrence')::integer, 0);
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.anki_set_answer_highlights(jsonb) from public, anon;
grant execute on function public.anki_set_answer_highlights(jsonb) to authenticated;
