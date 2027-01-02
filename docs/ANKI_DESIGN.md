# MyStudyApp の中の Anki — 設計書(案)

> 2026-12-09 作成。**まだ案です。** ユーザーの OK をもらってから作り始めます(依頼書 11 章の 2 番目の段階)。
> 依頼書: 「Claude Code へのお願い: MyStudyApp の中に『Anki』を作る」

---

## 1. Mac の Anki を調べてわかったこと(2026-12-09 19:00 ごろ)

Mac の Anki(版 **26.9.4**)を、AnkiConnect と `collection.anki2` の**コピー**で読みました(本物には何も書いていません)。
対象はプロファイル「ユーザー 1」です。

### 1.1 全体の数

| もの | 数 | メモ |
|---|---|---|
| ノート | 873 | |
| カード | 877 | 新規 413 / 学習中・再学習 7 / 復習 457(一時停止をふくむ) |
| 復習の記録(revlog) | 11,372 行 | 2026-06-05 〜 2026-12-09。うち **1,604 行は、もう消したカードの記録** |
| デッキ | 76 | カードが入っているのは 50 くらい |
| 一時停止 | 37 枚 | 埋めた(bury) 0 枚、旗 0 枚 |
| タグ | 50 種類 | `rank::A` 348、`rank::B` 152、`rank::C` 76、`分割` 131、`間違いメモ` 96、`leech` 63 など |
| 数式(MathJax)を使うノート | 80 | ほぼ経済 |
| 写真を使うノート | 3 | 3 枚とも同じ図(`keizai_mini07_fig.png` 73KB、経済)。**鑑定評価基準は写真なし** |
| メディアのフォルダ | 35 ファイル・55MB | **使われているのは上の 1 ファイルだけ**(残りはどのカードからも使われていない) |

### 1.2 移す予定のデッキ

| デッキ | ノート=カード | revlog |
|---|---|---|
| `鑑定評価基準`(子デッキ全部) | **576** | 8,135 |
| `論点`・`論点::経済` | 37 | 178 |
| `経済`・`経済::答練直し` | 235(カード 239) | 1,244 |
| `民法::論証例 AA,Aランク`(子をふくむ) | 25 | 211 |

### 1.3 依頼書の 3 章と違ったところ(大事)

| 項目 | 依頼書(11/14 時点) | **今の Anki** | 影響 |
|---|---|---|---|
| 目標の想起率 | 0.96 | **0.94**(2 つのプリセットとも) | FSRS の計算はこの値を使う |
| FSRS のパラメータ | 最適化した 21 個 | **空っぽ**(最適化していない。Anki の**既定の値**で計算している) | アプリも Anki 26.9.4 の既定の値(FSRS-6)を使う。`decay` 0.154 はその既定の値と合う |
| 回答時間の上限 | 60 秒 | **20 秒** | 復習 7,939 回のうち **3,800 回(48%)が 20 秒で切られている**。アプリでは切らずに記録する |
| リーチ | 8 回で | **5 回**で、タグを付けるだけ(一時停止はしない) | 同じにする |
| 新規/日 | 20 | `Default` 9999、`鑑定評価基準(ランク順)` 10 | 同じにする |
| デッキだけの新規の上限 | — | `鑑定評価基準` 5、`民法` 2、`経済` 1、`経済::答練直し` 5、`論点` 5 | 同じにする |
| 新規の集め方 | — | ランク順のプリセットは「位置の小さい順」 | 同じにする |
| 学習ステップ | 1 分・10 分、再学習 10 分 | 同じ | |
| 負荷の分散(load balancer) | — | **オン** | 同じにする |
| FSRS の短い間隔(ステップ中も FSRS で計算) | — | **オフ** | ステップは Anki の決まった間隔(1 分・10 分)で出す |
| 親デッキの上限をすべてかける | — | オフ | Anki の v3 と同じ |
| 1 日の区切り | 4:00 | 4:00(`rollover = 4`)、日本時間 | 同じ |
| ノートタイプ | 6 種類 | 9 種類あるが、**使っているのは 2 つだけ**: `Basic+++`(869 件)と `Basic (and reversed card)`(4 件・8 枚)。穴埋め・画像隠し・打ちこみ型は **0 件** | 4 章の「やる順番」に反映 |
| `マスター問題集論点` の 8 枚 | 写真の答え・一時停止 | **今はデッキごと無い** | 移すものは無い |

### 1.4 ボタンの押し方と時間(全部の revlog)

| 段階 | もう一度 | 難しい | 正解 | 簡単 | 平均の時間 |
|---|---|---|---|---|---|
| 学習 | 62 | 260 | 1,443 | 75 | 6.2 秒 |
| 復習 | 1,038 | **5,400(68%)** | 1,478 | 23 | 11.9 秒(20 秒で切られている) |
| 再学習 | 36 | 44 | 1,002 | 28 | 7.8 秒 |

- 復習では「難しい」がいちばん多い(68%)。自動で「正解」にすると、**今までより間隔が早くのびます**(依頼書 5.1 のメモのとおり)
- `Basic+++` には、すでに**自作の「打ちこんで見比べる」しくみ**(JavaScript。抜けた文字を黄色、余分な文字を赤の波線)が入っている。
  アプリではこの JavaScript は動かさず、同じことを Swift で行う(5 章)

---

## 2. ユーザーに決めてほしいこと

| # | 決めること | おすすめ |
|---|---|---|
| ① | **作る順番**(全部を作るには何週間もかかる) | 4 章の「第 1 弾」を冬休み(12/18〜)までに。残りは第 2 弾 |
| ② | 穴埋め(Cloze)・画像隠し(Image Occlusion) | **今は作らない**(使っているカードが 0 枚)。表とテーブルは対応できる形にしておき、カードができたら作る |
| ③ | 消したカードの記録 1,604 行 | **移す**(カードは無いが「答えた記録」として残す。統計の日ごとの時間が Anki と同じになる) |
| ④ | 使われていないメディア 34 ファイル(55MB) | **移さない**(使われている 1 ファイルだけ移す) |
| ⑤ | 自動判定で全部そろったときのボタン | 依頼書どおり「正解」。「いつもの 1.5 倍以上かかったら『難しい』をすすめる」はオフで作る |

---

## 3. 全体の作り

```
Mac の Anki ──(移行スクリプト scripts/anki_migrate/)──▶ Supabase
                                                       ├ anki_ のテーブル(13 個)・関数
                                                       └ Storage: anki-media(非公開)
                                                             ▲            ▲
          iPhone / iPad「Anki」タブ ──────────────────────────┘            │
          ・カード・状態は端末に全部持つ(877 枚なので軽い)              チャットの Claude
          ・FSRS も判定も端末で計算(電車でもできる)                     (SQL の関数だけ)
          ・答えた記録は端末にためて、つながったら送る
```

- **アプリはサーバーにカードの状態を「書きこむ」のではなく、「答えた記録」を送る。**
  サーバーの関数 `anki_apply_review` が記録を受け取り、`version` を見てカードの状態を更新する(2 台で同時に答えても、古い状態で上書きしない。9 章)
- チャットの Claude が変えたもの(足す・直す・出題日)は `updated_at` で、アプリが次に開いたときに取りこむ
- **アプリは、前に読んだときから `updated_at` が新しくなった行だけを読む**(2027-01-02 から。`AnkiSync.swift`。Supabase の無料の通信量 5GB/月 をこえたため)。
  行の数がサーバーとちがうとき・アプリの版が変わったとき・7 日に 1 回は、全部読み直す。手で全部読み直すときは、Anki タブ右上「…」→「カードを全部読み直す」

---

## 4. 作る順番(おすすめ)

### 第 1 弾(冬休み 12/18 までに)— 鑑定評価基準をアプリで回せるところまで

1. データベース(5 章のテーブル・RLS・Storage・関数のうち ★ のもの)
2. 移行スクリプト(`--dry-run` → 鑑定評価基準だけ本番 → 照合レポートが全部一致)
3. アプリ「Anki」タブ: デッキ一覧(今日の新規・学習中・復習の枚数)、学習画面(打ちこみ → キーワード判定 → 4 つのボタン)、
   FSRS・学習ステップ・上限・出す順番・負荷の分散・リーチ・元に戻す、表示(HTML・MathJax)、オフライン
4. チャットの Claude の関数: 読む(デッキ・見通し・検索・毎朝の分析・抜けたキーワード・17:00 の 1 問)と、
   書く(足す〔重複チェック〕・直す・間違いメモ・キーワード・一時停止・出題日・17:00 の結果)
5. FSRS の照合(Anki の S・D と比べる)と、判定のテスト
6. 説明書(`FOR_CLAUDE.md` 13 章)

### 第 2 弾(並行運用しながら)

ブラウザ(検索・まとめて操作)、カードの追加・編集画面(写真つき)、統計(ヒートマップ・よく抜けるキーワード)、
プリセットの設定画面、旗・埋める、カードの分割関数、並び替え・デッキの移動、ウィジェット、`論点`→`経済`→`民法` の移行

---

## 5. Supabase のテーブル

全部に RLS(`user_id = auth.uid()` の行だけ)と、今のテーブルと同じ GRANT を付けます。
**今あるテーブルは一切変えません。**

| テーブル | 主な列 |
|---|---|
| `anki_collections` | `id`, `user_id`, `name`(「鑑定士」), `anki_crt`, `rollover_hour`(4), `settings` jsonb(負荷の分散など、Anki の全体の設定をそのまま) |
| `anki_presets` | `id`, `collection_id`, `anki_id`, `name`, `new_per_day`, `reviews_per_day`, `learn_steps` int[](分), `relearn_steps`, `desired_retention`, `fsrs_params` float8[](空なら既定の値), `max_interval`, `leech_threshold`, `leech_action`, `bury_new_siblings` / `bury_review_siblings` / `bury_interday`, `new_gather_priority`, `new_sort_order`, `review_order`, `new_mix`, `max_answer_seconds`, `raw` jsonb(AnkiConnect の全部) |
| `anki_decks` | `id`, `collection_id`, `anki_id`, `name`(`::` 区切りの全部), `parent_id`, `preset_id`, `new_limit` / `review_limit`(このデッキだけ。null = プリセットどおり), `raw` |
| `anki_note_types` | `id`, `collection_id`, `anki_id`, `name`, `kind`(normal/cloze/image), `fields` text[], `templates` jsonb(`[{name, front, back}]`), `css` |
| `anki_notes` | `id`, `collection_id`, `anki_id`, `guid`, `note_type_id`, `fields` jsonb, `tags` text[], `sort_field`, `check_key`(重複チェック用: 先頭のフィールドを HTML なし・ならした文字), `created_at`, `updated_at`, `deleted_at` |
| `anki_cards` | `id`, `note_id`, `anki_id`, `ord`, `deck_id`, `stage`(new/learning/review/relearning), `suspended`, `buried_until`(Anki の日), `flag`, `new_position`, `due_at`(学習中の時刻), `due_day`(復習の日。日本時間の日付), `interval_days`, `stability`, `difficulty`, `desired_retention`, `decay`, `last_review_at`, `reps`, `lapses`, `learning_step`, `version`, `updated_at` |
| `anki_card_keywords` | `id`, `card_id`, `text`, `aliases` text[], `match`(normal/exact), `required`, `sort_order`, `source`, `updated_at` |
| `anki_keyword_history` | `id`, `card_id`, `changed_at`, `changed_by`(claude/app), `before` jsonb, `after` jsonb |
| `anki_reviews` | 7.2 の全部(下)。主キーは**端末で作る UUID**(同じものを 2 回送っても 1 行) |
| `anki_media` | `id`, `collection_id`, `name`, `storage_path`(`<user_id>/<名前>`), `bytes`, `sha1` |
| `anki_study_sessions` | `id`, `started_at`, `ended_at`, `cards`, `background_ms`, `device` |
| `anki_change_log` | `id`, `at`, `actor`(claude/migrate/app), `function`, `args` jsonb, `before` jsonb, `after` jsonb |

### `anki_reviews` の列(1 回答えるごとに 1 行。消さない・書きかえない)

- いつ: `reviewed_at`、`anki_day`(日本時間で 4:00 区切りの日付)
- どれ: `card_id`(消したカードの昔の記録は null)、`anki_card_id`、`deck_id`、`front_snapshot`、`back_snapshot`
- 答え: `typed_text`(全部)、`keyword_results` jsonb(`[{keyword, found, method, evidence}]`)、`missing_keywords` text[]、`used_ai`
- ボタン: `auto_rating`(1〜4、判定しなかったら null)、`rating`(確定したボタン。手で日付を変えたら 0)、`overridden`
- 時間(ミリ秒・**上限で切らない**): `ms_to_first_input`、`ms_to_check`、`ms_answer_shown`、`ms_total`、`ms_background`
- サボりの手がかり: `paste_count`、`typed_chars`、`final_chars`、`deleted_chars`
- 状態: `kind`(learn/review/relearn/filtered/manual/reschedule/undo)、`before` jsonb、`after` jsonb(段階・間隔・S・D・R・次の日)
- そのほか: `device`、`offline`、`app_version`、`origin`(app/anki/claude_quiz/claude)、`undoes_review_id`

---

## 6. チャットの Claude が使う関数

今の `replace_plan` と同じく、**`select * from public.関数名('<user_id>', …)` で呼ぶだけ**。
引数のまちがいは日本語のエラーにする。書く関数は全部 `anki_change_log` に残す。テーブルには直接書かない(`FOR_CLAUDE.md` に書く)。

| 関数 | 弾 | すること |
|---|---|---|
| `anki_decks(user)` | ★1 | デッキの木と今日の枚数(上限ありと、上限なし) |
| `anki_forecast(user, from, days)` | ★1 | 日ごと・デッキごとの出る予定の枚数と予想時間(分) |
| `anki_search(user, query, limit)` | ★1 | Anki の検索の書き方(`deck:` `tag:` `is:` `prop:` `rated:` `added:` `"文字"` `-` `or`) |
| `anki_card_detail(user, card_id)` | ★1 | 1 枚の全部(中身・状態・キーワード・答えの履歴) |
| `anki_reviews_between(user, from, to)` | ★1 | 期間の答えの記録 |
| `anki_daily_report(user, anki_day)` | ★1 | 毎朝 3:59 の分析用(枚数・時間・正解率・抜けたキーワード・サボりの手がかり) |
| `anki_weak_keywords(user, days, limit)` | ★1 | よく抜けるキーワード |
| `anki_stale_cards(user, min_days, limit, random)` | ★1 | 長くあいたカード(17:00 の 1 問) |
| `anki_leeches(user)` | ★1 | リーチのカード |
| `anki_add_notes(user, notes, options)` | ★1 | カードを足す(重複・似ているは止める。下の決まり。`fields` に `解説` があれば一緒に入れる) |
| `anki_find_similar(user, text, deck, limit)` | ★1 | 足す前に被りを探す |
| `anki_update_note(user, note_id, fields, tags_add, tags_remove)` | ★1 | 中身・タグを直す(もとから無いフィールドは書けない。ただし `解説` だけは足せる・`""` で消せる。12/21) |
| `anki_append_memo(user, note_id, memo)` | ★1 | 間違いメモを「解説」に足す(12/30 から。裏には書かない) |
| `anki_set_keywords(user, card_id, keywords)` / `_bulk` | ★1 | キーワードを入れる |
| `anki_set_suspended(user, card_ids, bool)` | ★1 | 一時停止・解除 |
| `anki_set_due(user, card_ids, spec)` | ★1 | 出題日を変える(`0` `1` `3-7` `!`) |
| `anki_record_quiz(user, card_id, answer, result, note)` | ★1 | 17:00 の 1 問の結果。間違い・△は翌日に出す |
| `anki_set_steps(user, preset_name, learn_steps, relearn_steps)` | ★1 | 学習・再学習ステップ(分)を変える(12/11 追加。再学習を 1分 に) |
| `anki_set_again_after_first_pass(user, preset_name, on)` | ★1 | 「1 周目は Again を最後に」のオン・オフ(12/15 追加)。オンだと、その日の復習と新規を出し終えるまで学習中のカードを出さない |
| `anki_split_note(user, note_id, parts)` | 2 | 長いカードを分ける |
| `anki_reposition_new(user, card_ids, start, step, shift)` | 2 | 新規の並び替え |
| `anki_move_cards(user, card_ids, deck_name)` | 2 | デッキを移す |
| `anki_delete_notes(user, note_ids)` | 2 | 消した印だけ付ける |
| `anki_apply_review(...)` | ★1 | **アプリ専用**。答えた記録を受け取り、カードの状態を更新 |

**重複チェック**(ユーザーのいちばん大事なルール): 同じノートタイプで `check_key` が同じ → 止める。
表か裏が `pg_trgm` の `similarity` でしきい値(既定 0.5、引数で変えられる)以上 → 止めて、似ているカードを返す。
`options.allow_duplicate = true` のときだけ入れる。

---

## 7. 合否の判定(端末の中)

1. **ならす**: NFKC(全角/半角)・空白と記号を消す・カタカナ → ひらがな・英字を小文字に
2. **そのまま含むか**
3. **読みで比べる**: `CFStringTokenizer` で読み(ローマ字 → ひらがな)に直して比べる(`exact` のキーワードはしない)
4. **書き方だけのちがい**(`AnkiSpelling.swift`): 「関連付けて/関連づけて」「取壊し/取り壊し」「更地/さら地」のように、
   同じ言葉の漢字・かな・送りがなだけがちがうものは ○(`exact` のキーワードはしない)。意味がちがう言葉(承継/継承など)・助詞・「等」の抜けは入れない。
   足したいときは `AnkiSpelling.groups` に 1 行足す
5. **言いかえ**(`aliases`)を 1〜4 で
6. **Apple Intelligence**(iOS 26 以上・オンのとき): 見つからなかったものだけまとめて 1 回。3 秒で打ち切り。使えないときは「AI 未確認」の印
7. 見つかった方法(`exact` / `spelling` / `reading` / `alias` / `ai` / `override`)を記録

- 必須のキーワードが 1 つでも抜けた → 「もう一度」。全部あった → 「正解」(難しい・簡単に変えられる)
- キーワードがまだ無いカードは判定せず、Anki と同じく 4 つのボタンを自分で押す
- 赤のキーワードを長押し →「これは合っている」(`override`)
- テスト: かなと漢字、句読点、全角半角、音声入力の変換ちがい、`exact` の数字、言いかえ

---

## 8. FSRS(Swift)

- **FSRS-6**(21 個のパラメータ)を Swift で書く。手本は `fsrs-rs`(Anki の中身)と `py-fsrs`。
  `swift-fsrs` は FSRS-6 と Anki の細かいところ(ステップ・負荷の分散)に合わない可能性が高いので、**自分で書いてテストで確かめる**
- パラメータはプリセットの値。空なら **Anki 26.9.4 の既定の値**(FSRS-6 の既定。`decay` 0.1542)
- Anki と同じにする: 学習・再学習ステップ(短い間隔の FSRS はオフ)、ゆらぎ(fuzz)、最大間隔、**負荷の分散**、4:00 の区切り、難しい/正解/簡単の最低の差
- **照合**: 移した revlog を最初から FSRS にかけ、Anki が今持っている S・D(464 枚)とくらべる。結果を照合レポートに入れる

---

## 9. オフラインと 2 台

- カード・状態・キーワードは SwiftData に持つ。答えた記録は端末のファイルにためて、つながったら送る(今の `ItemEditQueue` と同じ考え方)
- 2 台で同じカードをオフラインで答えたとき: 記録は両方残す。サーバーの `anki_apply_review` が**答えた時刻の順に FSRS をやり直して**状態を決める
  (そのため、FSRS の計算は SQL にも同じものを書く。Swift と SQL で同じ答えになるかをテストする)

---

## 10. 移行スクリプト(`scripts/anki_migrate/`、Mac で実行)

- Python 3(標準ライブラリだけ)。AnkiConnect と、`collection.anki2` の**コピー**を読む
- 書きこみは、**アプリと同じ「ユーザーでログイン」して RLS を通す**(秘密の鍵は使わない・リポジトリに入れない)。
  メール・パスワードは実行のときに聞く(ファイルに保存しない)
- Anki の id で upsert するので、何回実行しても同じ結果。`--deck "鑑定評価基準"`、`--dry-run`
- 照合レポート: デッキごとのノート・カード・revlog、段階ごとの枚数、**今日から 30 日分の出題予定**、一時停止・埋めた・旗、メディア、FSRS の照合

---

## 11. やらないこと

- 今あるテーブルを変える・消す
- Mac の Anki の本物に書きこむ・カードを消す・一時停止する
- 秘密の鍵をリポジトリに入れる
- `anki_reviews` を消す・書きかえる(取り消しは「取り消し」の行を足す)

---

## 12. 子カード(2026-12-15 追加)

長いカードを、答えの一部ずつの **子カード** に分けて覚え、覚えたら **親カード** に戻るしくみ。
マイグレーション: `supabase/migrations/20261215010000_anki_child_cards.sql`(今あるテーブルには **列を足すだけ**)

### 12.1 決まり

| | いつ | 何が起きるか |
|---|---|---|
| ① | 親で「もう一度」が **2 回続いた**(ちょうど 2 回目のときだけ) | 「子カードを作りますか?」とすすめる。**自動では作らない** |
| ② | 子を作った・下書きを子にした | 親は休み(`parent_paused`)。**親の FSRS は変えない** |
| ③ | 一時停止していない子が全部 `review` で、間隔が **2 日以上** | 親が **次の日** に戻る(親は `due` だけ変わる) |
| ④ | 親が戻った | 子は休み(`child_state = 'resting'`) |
| ⑤ | 戻った親でまた「もう一度」が 2 回続いた | 休みの子が **その日だけ** もう一度出る(`due` を今日・今に)。親は **次の日** に出る(12.6) |
| ⑥ | 子の作り方 | 親の答えをなぞって選ぶ / 前に分けた下書きを使う |

「2 回」「2 日」は `anki_presets.child_suggest_again_streak` / `child_graduate_interval_days`(初期 2)。

### 12.2 列

- `anki_cards`: `parent_card_id`・`child_order`・`child_state`(null / `active` / `resting`)・`parent_paused`・
  `draft_parent_card_id`・`again_streak`
- `again_streak` をカードの状態に持つのは、取り消し(undo)で前の値に自然に戻せるようにするため。
  マイグレーションでは、今までの答えの最後から続く「もう一度」の数で埋める(取り消した答え・手で変えた行は数えない)
- 下書き: `anki_change_log` の `function = 'split_card'`(`args.original_card_id` と、順番どおりの `args.part_card_ids`)から
  `draft_parent_card_id`・`child_order` を埋める。同じ元カードは新しい記録を使う。`reorder_copy` は使わない

### 12.3 だれが決めるか(オフラインでも動くように)

- 親が休む・戻る、子が休む・戻る、の判定は **アプリ**(`AnkiFamily.afterAnswer`)がする。オフラインでもすぐ画面に出るように
- アプリは答えを送るとき(`anki_submit_reviews`)に、`family: [{card_id, before, after}]` を付ける
- サーバー(`anki_apply_family`)は、その中の **`parent_paused`・`child_state`・`again_streak`・`due_at`・`due_day` だけ** を書く。
  stability・difficulty・間隔・reps・lapses・stage は、送られてきても無視する(親の FSRS を守るため)
- その答えより新しい変更がもうカードにあるとき(`state_changed_at` がそれより後)は、古い変更として飛ばす
- 取り消しは、`family` の前と後を入れかえて送る
- 子を作る(`anki_app_make_children`)・下書きを使う(`anki_app_use_drafts`)は、アプリが作った id で送るので、
  何回送っても同じ結果(2 回目は `exists` / 0 枚)。送る順番は、答えと時刻の順にまぜる

### 12.4 出題と数

- 休みの親・休みの子は出さない(`anki_decks`・`anki_forecast`・`is:due`・アプリの出題・「今日覚える」すべて)
- 子の新規はデッキの新規の上限に数えない(先に出す。子どうしは親・`child_order` の順)。子の答えも「今日の新規の数」に数えない

### 12.5 やらないこと(この機能で)

- `anki_reviews` を消す・書きかえる
- 子のために親の FSRS の記録を変える
- ユーザーが自分で一時停止したカードを自動で再開する(下書きを子にするのはユーザーの操作なので、そのときだけ再開)
- 子カードを自動で作る
- 孫(子の子)。子カードには「子カードに分ける」を出さない

### 12.6 2 回目からは「その日だけ全部もう 1 回」(2026-12-28 変更)

前は、⑤ で子を戻しても前の間隔(2 日以上)が残っていたので、1 枚正解しただけで ③ がそろい、残りの子を出さないまま親に戻っていた。
本人の決定: 「2 回目はその日だけ全部もう 1 回やって、次に出てくる日はまた親」。①〜④(1 回目)は変えない。

- ⑤ のとき、親は `parent_paused` にせず、`due` を次の日(4:00)にする。子は `active`・`due` は今日
- 子は 1 枚ずつ、答えて `review` になったら(今日はもう出ない)`resting`。間隔は見ない。「もう一度」・くせ直しの途中は、言えるまで今日また出る
- その日に子が残っても、次の日は親だけ。アプリは「親が休みでなく、親の `due` が来ている」子を出さない(`AnkiFamily.canShow`)。
  残った子は、親に答えたときに `resting` にする
- 時間のデッキ(「基準Anki 8枚」など)では、もう一度出した子は枚数に数えず、枚数がそろっても全部出す。残っているあいだは予定を完了にしない
- 見分け方: **親が休みでないのに `active` の子がいる = ⑤ の途中**。新しい列はいらない(SQL の実行もいらない)
- 次の日、親に答えるまでは、残った子が `is:due` や `anki_decks` の数に入る(アプリには出ない)

---

## 13. 「今日覚えるカード」の数式・表と「今日終わったカードを除く」(2026-12-16 追加)

### 13.1 数式・表

- ふだんは軽さのため、表・裏を文字(`AnkiHTML.plain`)にして SwiftUI の `Text` で出す
- **表** に数式・`<table>`・`<img>` があるとき(`AnkiMath.needsWebView`)だけ、`AnkiCardHTML`(WebView)で HTML のまま出す
- **裏** に数式があるときだけ、WebView(KaTeX)で出す。全文も穴抜きも同じ 1 つの WebView
  - 穴の候補(言葉・式)を全部 `<a class="cz" href="ankicloze://カードのid/穴の番号">` で包んだ HTML を 1 回だけ作る(`AnkiClozeHTML.body`)
  - どれを穴にするか・開けたか・★ は、JavaScript の `czApply(全文か, 穴, 開けた穴, ★)` で見た目だけ変える。
    **穴を押しても・★ をつけても・穴の量や全文/穴抜きを変えても、ページは読みこみ直さない**(ちらつかない)
  - 最初の見た目もページの中で先に決めるので、読みこみ途中に答えが見えない
  - 穴を押すと `AnkiHTMLView` の Coordinator が ankicloze:// を Safari に飛ばさずに画面へ知らせ、文字の穴と同じ `toggleBlank` を使う
- 穴の作り方(`AnkiCloze.pieces`): 数式(`\( … \)` など)は **まるごと 1 つの言葉**。式の中の数字は穴にしない。
  数式のないカードの穴は今までと同じ(番号・★ もそのまま)
- ★ のボタンには、式を短く読みやすくした文字(`AnkiMath.short`。例: `α_1=f_A(β_1)`)を出す
- 表(テーブル)は枠線つき・画面の幅に収まらなければ横にスクロール。文字の大きさはまわりの `.body` にそろえる
- 子カードを作る画面・子カードの一覧も、数式・表があるときだけ WebView にした
- 採点(`AnkiDiff` / `AnkiJudge` / `AnkiOnDevice`)の `plain()` は変えていない

### 13.2 今日終わったカードを除く

- 「今日覚えるカード」は、今日もう答えたカードも残す(Anki を進めてもリストが変わらない)
- しぼり込みの「Anki の進み」→「今日終わったカードを除く」をオンにすると、**今日(4:00 区切り)に答えて、今日のうちにはもう出ないカード** を外す(`AnkiQueue.finishedToday`)
  - 学習中・再学習中で、今日の終わり(次の日の 4:00)までにまた出るカード(1 分後・10 分後)は、まだ終わっていないので残す
  - 取り消した答えは数えない
- オン・オフは `@AppStorage("anki.today.hideFinished")` に覚える(初めはオフ)。画面を開くたびに数え直す
- 画面の「覚えた」チェックとは別のもの(こちらは今まで通り)

---

## 14. 答えのハイライト(2026-12-17 追加)

- 勉強画面で答えを見たとき、**気をつけようと思ったところを指でなぞって選び、黄色のハイライト** をつけられる。
  次にそのカードが出て答えを見たときも残っているので、「また同じ間違いをしていないか」を確かめられる(新しいカードは作らない)
- つけ方: 答えの文字を選ぶ →(1) 下に出る「選んだところをハイライト」、または (2) 選んだときのメニューの「ハイライト」
- 消し方: 下のハイライトの一覧の ✕、または同じところを選んで「選んだところのハイライトを消す」
- 保存: `anki_answer_highlights`(形は ★ の `anki_cloze_marks` と同じ: ノート・文字・その文字の何回目か)。書くのは `anki_set_answer_highlights` だけ。
  端末にすぐ保存して、電波があるときに送る(★ と同じしくみ)。iPhone と iPad で同じものが見える
- 文字の数え方: 答えの部分(メモの線より上)の文字を、数式(KaTeX)の中を除いてつなげたもの。選ぶときも描くときも同じ JavaScript で数える
- ハイライトは、打った答えの色(緑・赤)の上にも重なる(赤・緑の下線で、もとの色もわかる)
- 数式の中はハイライトしない

---

## 15. カードの「解説」(2026-12-21 追加)

- `anki_notes.fields`(jsonb)に、`Front`(表)・`Back`(裏)と並べて **`解説`**(HTML)を入れる。テーブルの形は変えない
- 中身: 出典(答練名・問題番号・ページ・「※問題文は解答例から復元」)、たとえ・考え方・式の作り方・参考の文・問題や採点基準の画像・「※」の注意書き。
  **答えそのものでないものは全部ここ**。表・裏には書かない。表に配点も書かない(ヒントになる)
- 12/21 に 323 枚へ入れ済み(表・裏から出典などを移したもの)
- アプリ: `AnkiNote.explanation`(`fields["解説"]`)。`AnkiStore.explanation(for:)` は、子カードで自分の解説が空なら親カードのノートの解説を返す
- 表示: 共通の部品 `AnkiExplanationView`(見出し「解説」・薄い背景の角丸の枠・中身は `AnkiCardHTML` なので数式・太字・`<br>`・画像が使える。空なら何も出さない)
  - 勉強画面: 答えを見たあとだけ、答えのすぐ下・ハイライトの操作の上
  - 今日覚えるカード: 裏の下(この画面は裏がいつも見えているので、全文・穴抜きのどちらでも出る)
  - あとで調べる: 「答えを見る」で開いたとき、答えの下
    (「あとで調べる」を押したカードは、説明が入るまで `AnkiQueue` が出さない・数えない。説明が入った = `anki_lookup_marks.explained_at`。`20261223000000_anki_lookup_hold.sql`)
  - 子カードを作る画面・子カードの一覧には出さない
- **解説は、採点(`AnkiJudge` / `AnkiOnDevice` / キーワード)・打った答えの色分け(`AnkiDiff`)・ハイライト・穴抜き・子カードに分ける、のどれにも使わない**(どれも `note.back` だけを見る)
- 関数(`20261221000000_anki_explanation.sql`): `anki_update_note` は `解説` だけ無くても足せる・空文字で消す。`anki_add_notes` は `解説` も入れる。
  `anki_children_add` は前から表と裏だけを入れる(子のノートに解説は入れない)。`anki_card_detail` は `fields` をそのまま返す
- 検索: ふつうの言葉は `fields::text` を見るので解説の中も見つかる。`解説:*言葉*` で解説だけを探せる(`*` が無いと「ぴったり同じ」)
- 📝・【間違いメモ】も「解説」に入れる(12/30 本人の希望。`20261230060000_anki_memo_to_explanation.sql`)。裏の線の下に残っているものは、アプリが「解説」の枠に出す

---

## 16. 本人がアプリで直す(問題文・よくある間違い。2026-12-28 追加)

- **問題文を直す**(`AnkiFrontEditorView`): 勉強画面の問題文の右上・「今日覚えるカード」の「直す」・子カードの一覧から開く。親・子・ふつうのカードのどれも直せる
  - 表(HTML)を WebView の中でそのまま打ちかえる(`AnkiFrontEditorPage`)。条文などの枠・太字・表は残る
  - 直しているあいだだけ `<details>` を `div` にする(見出しを押すと閉じてしまうため)。改行は `<br>`、貼り付けは文字だけ、数式は `\( \)` のまま
  - 何も変えていなければ保存しない。覚え具合・出る日・裏・解説・キーワードは変わらない
- **まちがいを登録**(`AnkiMistakeEditorView`): 答えを見たあとに開く。「まちがえた言葉 → 正しい言葉」か「いつも抜ける言葉」を入れる
  - 登録した分は `anki_card_mistakes`(`source = 'app'`)。紫のマーカー・くせ直しは、Claude が入れた分と同じように働く
  - 登録すると「今またした」しるしがつくので、そのまま「もう一度」を押せば、くせ直しが始まる
- 直していた時間は、カードにかけた時間(3 分の目安・`ms_total`)に入れない
- 端末ですぐ変えて、あとで送る(`pendingFronts`・`pendingMistakes`)。書くのは `anki_app_edit_fronts`・`anki_app_set_mistakes` だけ
- 同じカードを Claude と本人が直したときは、あとから届いたほうになる(前の中身は `anki_change_log` に残る)
