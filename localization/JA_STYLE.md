# Japanese localization

`ja_translations.py` maps the English catalog keys to Japanese. Match each entry's
context. Use short labels for tabs and buttons, and 丁寧体 (です・ます) for
instructions, explanations, and warnings.

Database text has its own tables, keyed by the complete English text:
`ja_overview_translations.py` (substance overviews), `ja_moa_translations.py`
(mechanisms of action), `ja_safety_translations.py` (the Mix With Care rows, off-target
warnings, myths, and water & heat) and `ja_reference_translations.py` (dose-band descriptions,
reported effects, dose and timing references, genetics, drug classes). An empty string is awaiting its translation and shows in English.
`ja_fill.py` adds the texts the database gained; `translate_catalog.py` writes the
finished ones to the app's catalogs.

## Register

Neutral, the way Apple's own Japanese Health app and the くすりのしおり patient leaflets
read: plain enough for anyone, never cute, never clinical. Three tests:

- **A pharmacist would say it to a customer.** Clinician words read as the doctor talking:
  投与, 薬剤, 薬物, 用法・用量, 内服. A pharmacy-bag word an 80-year-old knows is fine:
  服用, 副作用, 飲み合わせ, 飲み忘れ, 半減期 (glossed once where it is explained).
- **Nothing scolds or criminalizes.** Never 乱用, 違法薬物, 禁断症状, 中毒 for dependence,
  or a campaign phrase. MSD Japan's home edition avoids 依存 and 乱用 for this reason.
- **Nothing is chummy.** No exclamation marks, no 〜ちゃう, no カンタン, no plain-form
  questions to the user.

Every sentence takes です・ます, mechanism and reference text included. Actions take
〜してください; never 〜しましょう (it reads as a teacher's instruction), なさい, a bare
command or a bare て-form. A risk takes 〜ことがあります or 〜可能性があります. Buttons are short
verbs or nouns, as Apple's are: 追加, 削除, 記録, 保存, スキップ. Leave out あなた unless
yours and someone else's are being contrasted.

## Glossary

| English | Japanese | Never |
| --- | --- | --- |
| Substance (umbrella) | 物質 | 薬剤・物質, 薬物 |
| Medicine, med | 薬 | 薬剤, お薬 (pharmacy voice) |
| Medications (category) | 医薬品 | |
| Supplement | サプリメント | 補足 |
| Dose (amount) | 用量, 量 | 投与量, 服用量 |
| Dose (a logged entry) | 記録, or a count with 回 | 投与 |
| Use, take (any substance) | 使用 (使う in prose) | 投与, 乱用 |
| Take (a scheduled medicine) | 服用 (飲む in prose) | 内服 |
| Amount consumed (food, alcohol, caffeine) | 摂取 | |
| Log, logged | 記録する, 記録済み | ログイン |
| Route | 摂取経路 | 投与経路 |
| Oral | 経口 | |
| Onset | 効き始め | 効果発現 |
| Come-up | 上昇期 | 立ち上がり |
| Peak | ピーク | |
| Offset | 切れ始め | 消退 |
| Afterglow | 余韻 | 残効 |
| Duration | 持続時間 | 期間 |
| Half-life | 半減期 | |
| Effects (what is felt) | 効果 | 影響 |
| Action at a receptor | 作用 | |
| Side effects | 副作用 | |
| Interactions (tool, section) | 相互作用 | 薬物相互作用, やり取り |
| Taken together, combining | 併用; 飲み合わせ in prose about medicines | |
| Overdose | オーバードーズ (過剰摂取 in prose) | 過量摂取, OD |
| Tolerance, withdrawal | 耐性, 離脱症状 | 禁断症状 |
| Recreational | 嗜好用 (娯楽目的 in prose) | 非医療目的 |
| Stimulant, depressant | 精神刺激薬 (刺激薬 when short), 抑制薬 | 興奮剤, 抑制剤 |
| Psychedelic, dissociative | サイケデリック, 解離性麻酔薬 (解離薬 when short) | |
| Inventory, in stock, out, restock | 残量, 残りあり, 残りなし, 補充 | 在庫, インベントリ |
| Low stock | 残りわずか | 在庫少 |
| As needed | 必要な時 | 頓用 |
| Taken, skipped | 服用済み, スキップ | |
| Reminders | リマインダー | アラーム |
| Check-in | 体調チェック | チェックイン |
| Journal | 記録 | |
| History | 履歴 | 薬歴 |
| Library | ライブラリ | 薬剤ライブラリ |
| Tools, Insights | ツール, 分析 | |
| Quick Log | クイック記録 | |
| My Meds | 服用中の薬 | |
| Export | 書き出す | |
| Pharmacokinetics, mechanism of action | 薬物動態, 作用機序 | |
| Elimination half-life, bioavailability | 消失半減期, バイオアベイラビリティ | |
| Receptor occupancy, active metabolite | 受容体占有率, 活性代謝物 | |
| Body load | 推定体内残存量 | |
| Dose tiers: Threshold / Light / Common / Strong / Heavy | しきい値 / 弱め / 標準 / 強め / 非常に強い | 光, 重い |
| Piru | Piru | ピルー, ピル |

Sources for these choices (2026-12): Apple's Japanese iPhone User Guide on Health
medications, くすりのしおり, PMDA 患者向医薬品ガイド, the MSDマニュアル家庭版 chapters on
drugs and 物質使用症, the health ministry's overdose pages, and Japanese medication apps
(EPARKお薬手帳, お薬ノート, MyTherapy).

- Preserve the distinction between a model estimate (推定値), a measurement
  (実測値), an estimated amount remaining in the body (推定体内残存量), and a blood
  concentration (血中濃度). Carry across qualifiers and warnings, including the
  difference between “may” and “does.”
- Keep units, chemical notation, receptor identifiers, dose values, and links
  from the source. Keep placeholder types intact. If the order changes, give
  every argument a position, such as `%2$lld回中%1$lld回`. Japanese uses one form
  for all counts, so replace English grammar-agreement markup with a counter
  such as 回 or 件.
- Keep a substance's canonical identifier and put its Japanese display name in
  `data/curated/localized-names.json`. Check medicinal names against the [Japanese
  Accepted Names database](https://jpdb.nihs.go.jp/jan/) or a Japanese package
  insert. Keep salts, stereoisomers, and products distinct.
- `ja_name_translations.py` gives a title to a substance the published database has none
  for, or corrects its title, without a database rebuild. `ja_fill.py` lists the missing
  names; an empty one stays English.
- `ja_moa_translations.py` keys mechanism translations by the complete source
  string. Review each translation against the source, including the strength
  of the evidence. Update the key if the source text changes. A source with
  no matching translation displays its original text.
- Short keys have no context. Before translating a one-word key, find where the app
  shows it (`rg '"Light"' Piru Shared`): "Light" is a dose tier, not illumination.
- Run `python3 translate_catalog.py` to regenerate the Apple string catalogs.
