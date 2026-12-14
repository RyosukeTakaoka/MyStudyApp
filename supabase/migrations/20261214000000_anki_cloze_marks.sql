-- =====================================================================
-- Anki「今日覚えるカード」の穴抜きで、自分が苦手だと思った穴につける ★(苦手マーク)
--
-- 使い方: Supabase の SQL Editor で「+」を押して新しいタブを開き、
--         このファイルの中身を全部貼り付けて「Run」(1回だけ)
--
-- ・今あるテーブルは変えません。新しいテーブル anki_cloze_marks を 1 つ足すだけです
-- ・★ はカードの文(ノート)の「言葉」につくので、日がかわっても、次にそのカードが出たときも残ります
-- ・iPhone と iPad で同じ ★ が見えます
-- ・アプリは読むだけ。つける・外すのは関数 anki_set_cloze_marks だけ(ほかの Anki のテーブルと同じ決まり)
-- =====================================================================

create table if not exists public.anki_cloze_marks (
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  note_id     uuid not null references public.anki_notes (id) on delete cascade,
  word        text not null,                  -- 穴になった言葉(例「最有効使用」)
  occurrence  integer not null default 0,     -- 裏の答えの中で、その言葉の何回目か(0 = 1回目)
  created_at  timestamptz not null default now(),
  primary key (user_id, note_id, word, occurrence),
  check (occurrence >= 0),
  check (length(word) between 1 and 200)
);

comment on table public.anki_cloze_marks is
  'Anki の穴抜きで、ユーザーが苦手だと思った穴(★)。アプリが anki_set_cloze_marks で書く。Claude は読むだけ';

revoke all on public.anki_cloze_marks from anon, authenticated;
grant select on public.anki_cloze_marks to authenticated;
alter table public.anki_cloze_marks enable row level security;
drop policy if exists "anki_cloze_marks: 自分の行だけ読む" on public.anki_cloze_marks;
create policy "anki_cloze_marks: 自分の行だけ読む" on public.anki_cloze_marks
  for select to authenticated using ((select auth.uid()) = user_id);

-- ★ をつける・外す(まとめて)。p_marks: [{"note_id": "…", "word": "最有効使用", "occurrence": 0, "on": true}, …]
-- 同じものを何回送っても同じ結果になる(電波がないあいだにためた分を、あとでまとめて送っても大丈夫)
create or replace function public.anki_set_cloze_marks(p_marks jsonb)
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
      insert into public.anki_cloze_marks (user_id, note_id, word, occurrence)
      values (v_user, v_note, m->>'word', coalesce((m->>'occurrence')::integer, 0))
      on conflict do nothing;
    else
      delete from public.anki_cloze_marks c
      where c.user_id = v_user and c.note_id = v_note
        and c.word = m->>'word' and c.occurrence = coalesce((m->>'occurrence')::integer, 0);
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.anki_set_cloze_marks(jsonb) from public, anon;
grant execute on function public.anki_set_cloze_marks(jsonb) to authenticated;
