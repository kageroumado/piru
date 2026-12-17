# Japanese localization

`ja_translations.py` maps the English catalog keys to Japanese. Match each entry's
context. Use short labels for tabs and buttons, and 丁寧体 (です・ます) for
instructions, explanations, and warnings.

| English | Japanese |
| --- | --- |
| Journal | 記録 |
| Library | 薬剤ライブラリ |
| Tools | ツール |
| Insights | 分析 |
| Quick Log | クイック記録 |
| My Meds | 服用中の薬 |
| Dose (amount) | 投与量 |
| Dose (recorded event) | 服用・摂取の記録 |
| Route of administration | 投与経路 |
| Onset | 効果発現 |
| Peak | 効果のピーク |
| Pharmacokinetics | 薬物動態 |
| Elimination half-life | 消失半減期 |
| Bioavailability | バイオアベイラビリティ |
| Volume of distribution | 分布容積 |
| Receptor occupancy | 受容体占有率 |
| Mechanism of action | 作用機序 |
| Active metabolite | 活性代謝物 |
| Tolerance | 耐性 |
| Contraindications | 禁忌 |
| Body load | 推定体内残存量 |
| Drug interactions | 薬物相互作用 |
| Log (verb), logged | 記録する, 記録済み |
| Dose tiers: Threshold / Light / Common / Strong / Heavy | しきい値 / 弱め / 標準 / 強め / 非常に強い |
| Piru | Piru (never ピルー) |

- Use 服用 for taking medicine by mouth, 投与 for a clinical administration route
  or a quantity independent of route, and 摂取 where the context covers alcohol,
  food, or nonmedical substances.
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
- `ja_moa_translations.py` keys mechanism translations by the complete source
  string. Review each translation against the source, including the strength
  of the evidence. Update the key if the source text changes. A source with
  no matching translation displays its original text.
- "Log" is always recording (記録), never signing in (ログイン).
- Instructions, warnings and self-care steps take です・ます: 〜てください, 〜ましょう.
  Never なさい, a bare command (待て, 〜するな) or a bare て-form; Piru assumes
  competence and never talks down.
- Short keys have no context. Before translating a one-word key, find where the app
  shows it (`rg '"Light"' Piru Shared`): "Light" is a dose tier, not illumination.
- Run `python3 translate_catalog.py` to regenerate the Apple string catalogs.
