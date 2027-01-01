# Piru

Piruは、使用した量、時刻付きのメモ、体内レベルの推定曲線を1本のタイムラインにまとめて表示します。オフラインで使える物質リファレンスでは、項目ごとに出典を確認でき、どの出典を優先するかも選べます。

<a href="https://kagerou.glass/get/piru/ios?from=readme"><img src=".github/download-iphone.svg" alt="App StoreでiPhone版Piruを入手" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/mac?from=readme"><img src=".github/download-mac.svg" alt="Mac版Piruをダウンロード" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/android?from=readme"><img src=".github/download-android.svg" alt="Android版Piruをダウンロード" width="270" height="60"></a>
<a href="https://discord.gg/hbpMZhPSdx"><img src=".github/discord.svg" alt="Discordに参加" width="270" height="60"></a>
<a href="https://kagerou.glass/refill/?from=piru-readme"><img src=".github/support.svg" alt="Piruを支援" width="270" height="60"></a>

> Piruは医療上の助言ではありません。モデルが示す値は推定値です。

<img src=".github/piru-journal.png" alt="タイムラインに並んだ使用記録" width="290"> <img src=".github/piru-session.png" alt="使用記録とメモを含むセッション" width="290">

## 主な特長

- 使用記録とセッションのメモを、体内レベルの推定値と同じタイムラインで見比べられます。
- PsychonautWiki Journal、DrugsPRO、psylogs.substance.wikiのほか、これらの形式で書き出せるアプリから記録を読み込めます。
- [dose.wiki](https://dose.wiki/about)と公式に連携しており、その物質データをアプリ内で利用できます。
- 物質の項目ごとに出典を確認し、優先順位を選べます。
- 記録はデバイス内に保存されます。書き出しと暗号化バックアップにも対応しています。
- 自分のデバイス間での同期や、ほかの人との共有ができます。通信はエンドツーエンドで暗号化され、アカウントは不要です。

<details>
<summary>すべての機能</summary>

- 使用量、錠剤の含有量、毎日のルーティン、リマインダー。
- 気分、強さ、効果を添えられる、時刻付きのセッションメモ。
- オフラインの物質リファレンス、出典の比較、カスタム物質。
- 相互作用の確認、体内レベルの推定曲線、効果の推定。
- 服薬カレンダー、残量の管理、使用履歴。
- 自分のデバイス間の同期と、選んだ相手との共有。データは[オープンソースのリレー](https://github.com/kageroumado/piru-relay)を経由しますが、リレーが記録の内容を読むことはできません。Piruのリレーを使うことも、自分で運用するリレーを設定で選ぶこともできます。
- アプリロック、デコイ記録、1台のデバイスでの複数プロフィール。
- 記録の書き出し、セッションレポート、暗号化バックアップ。
- iPhoneでは、許可した場合にAppleヘルスケアの心拍数と血圧を利用できます。
- Apple Watchでの記録、Digital Crownによる量の入力、コンプリケーション。
- ショートカットとSiriのアクション、`piru://`リンク。
- 英語、簡体字中国語、繁体字中国語、スペイン語、日本語、韓国語、フランス語、ブラジルポルトガル語、ロシア語、トルコ語。
- iPhone、iPad、Android、Mac用アプリ。[Android版の対応範囲](android/README.md#scope)（英語）。

</details>

## 自動化

Piruは、「記録」「記録を開始」「セッションのメモを追加」「残量を補充」「すべての残量を補充」「画面を開く」「Piruをバックアップ」「記録を切り替え」のアクションをショートカットアプリとSiriに追加します。

このうち2つは、何を使用したかがすでに分かっている自動化に向いています。「**記録**」は使用記録を直接保存し、そのIDを返します。「**記録を開始**」は内容を入力した状態でクイック記録を開き、「記録」ボタンをタップするまで何も保存しません。どちらも物質の指定が必要です（*Concerta*のような商品名は、製品名として記録に残ります）。量、単位、摂取経路、時刻、食事、メモ、タグも必要に応じて指定できます。

同じ内容の事前入力は、どのアプリからでもURLで行えます。この場合は必ず、保存前に確認する画面が開きます。

```
piru://quicklog?substance=Concerta&amount=27&unit=mg&route=oral&time=2026-10-18T09:30:00Z&meal=empty&notes=late&tags=work
```

`time`はISO 8601形式またはエポック秒、`meal`は`empty`（空腹時）、`light`（軽食）、`full`（しっかりした食事）のいずれかです。

## 補足

- iOS/watchOS/macOS 26以降、64ビットARMのAndroid 9以降に対応しています。Mac版はAppleシリコンとIntelの両方で動作します。Apple Watch版はiPhoneアプリに付属しています。
- Android版の更新：このリポジトリを[Obtainium](https://github.com/ImranR98/Obtainium)に追加し、リリースを`android-`で絞り込んでください。
- [Webサイト](https://piruapp.com/) · [不具合の報告](BUG-REPORTS.md) · [開発に参加](CONTRIBUTING.md) · [セキュリティ](SECURITY.md) · [同期リレー](https://github.com/kageroumado/piru-relay) · [English](README.md) · [简体中文](README.zh-Hans.md)

<details>
<summary>クレジットとデータの出典</summary>

Piruの名前とカプセルのマスコットは、原作者の[pharmacykitty](https://github.com/pharmacykitty)によるものです。現在は[kageroumado](https://github.com/kageroumado)がプロジェクトを引き継いでいます。

ライブラリは、次の情報源と、アプリ内で引用している査読済みの文献をもとにしています。

- [substance.wiki](https://substance.wiki)と、そのオントロジー[SubFxOnEx](https://github.com/Di-lemma/SubFxOnEx)（LGPL-2.1）
- [PsychonautWiki](https://psychonautwiki.org)（CC BY-SA 4.0）
- [FreeOD Wiki](https://freeodwiki.org)（CC BY-SA 4.0）
- [dose.wiki](https://dose.wiki)（CC0 1.0）
- [TripSit](https://tripsit.me)
- [DailyMed](https://dailymed.nlm.nih.gov)
- [PubChem](https://pubchem.ncbi.nlm.nih.gov)
- [Wikidata](https://www.wikidata.org)

</details>
