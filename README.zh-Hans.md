# Piru

Piru 将剂量、带时间戳的备注和药物浓度估算曲线放在同一条时间轴上。离线物质资料库逐项标明数据来源，并允许你调整来源的优先顺序。

<a href="https://kagerou.glass/get/piru/ios?from=readme"><img src=".github/download-iphone.zh-Hans.svg" alt="在 App Store 上获取 iPhone 版 Piru" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/mac?from=readme"><img src=".github/download-mac.zh-Hans.svg" alt="下载 Mac 版 Piru" width="270" height="60"></a>
<a href="https://kagerou.glass/get/piru/android?from=readme"><img src=".github/download-android.zh-Hans.svg" alt="下载 Android 版 Piru" width="270" height="60"></a>
<a href="https://discord.gg/hbpMZhPSdx"><img src=".github/discord.zh-Hans.svg" alt="加入 Discord" width="270" height="60"></a>
<a href="https://kagerou.glass/refill/?from=piru-readme"><img src=".github/support.zh-Hans.svg" alt="支持 Piru" width="270" height="60"></a>

> Piru 不是医疗建议。模型结果只是估算。

<img src=".github/piru-journal-zh.png" alt="日记时间轴上的剂量记录" width="290"> <img src=".github/piru-session-zh.png" alt="一个场次及其剂量与备注" width="290">

## 特色

- 在同一条时间轴上对照剂量、场次备注和药物浓度估算曲线。
- 从 PsychonautWiki Journal、DrugsPRO、psylogs.substance.wiki 及使用相同导出格式的其他应用导入日记。
- 与 [dose.wiki](https://dose.wiki/about) 正式合作，在应用内提供其物质数据。
- 查看物质数据的来源，并调整来源的优先顺序。
- 日记保存在你的设备上，可导出记录和加密备份。
- 在你的设备之间同步，或与他人共享，全程端到端加密，无需账号。

<details>
<summary>完整功能</summary>

- 剂量、片剂规格、日常服药安排和提醒。
- 带时间戳、心情、强度和效应的场次备注。
- 离线物质资料、来源对照和自定义物质。
- 相互作用检查、药物浓度估算曲线和效应估算。
- 服药日历、库存和使用记录。
- 在你的设备之间同步，并与你选择的人共享；数据经由无法读取日记的[开源中继服务器](https://github.com/kageroumado/piru-relay)传递。可以用我们的，也可以自己运行一台，并在设置中选择它。
- 应用锁、伪装日记，以及同一设备上的多份个人资料。
- 记录导出、场次报告和加密备份。
- iPhone 版经授权从 Apple 健康添加心率和血压。
- Apple Watch 剂量记录、数码表冠输入和表盘复杂功能。
- “快捷指令”与 Siri 操作，以及 `piru://` 链接。
- 英语、简体中文、繁体中文、西班牙语、韩语、法语、巴西葡萄牙语、俄语和土耳其语。
- iPhone、iPad、Android 和 Mac 应用；[Android 功能范围](android/README.md#scope)。

</details>

## 自动化

Piru 在“快捷指令”和 Siri 中提供八个操作：记录剂量、开始记录剂量、添加场次备注、补充库存、补充全部库存、打开页面、备份 Piru 和切换日记。

其中两个适合已经知道服用了什么的自动化。**记录剂量**直接存入日记，并返回这条记录的 ID。**开始记录剂量**会打开快捷记录并填好剂量，在你轻点“记录”之前不会保存。两者都需要一种物质（*Concerta* 这样的品牌名会作为制剂保留在这条记录上），还可以附带剂量、单位、给药途径、时间、进食情况、备注和标签。

同样的预填内容也可以通过 URL 从任何 app 发起，并且总是先让你确认：

```
piru://quicklog?substance=Concerta&amount=27&unit=mg&route=oral&time=2026-10-18T09:30:00Z&meal=empty&notes=late&tags=work
```

`time` 为 ISO 8601 或 epoch 秒；`meal` 为 `empty`、`light` 或 `full`。

## 其他信息

- iOS/watchOS/macOS 26+；Android 9+ 及 64 位 ARM。Mac 支持 Apple 芯片和 Intel；Apple Watch 版随 iPhone 版提供。
- Android 更新：将本仓库添加到 [Obtainium](https://github.com/ImranR98/Obtainium)，并按 `android-` 筛选发布版本。
- [网站](https://piruapp.com/) · [错误报告](BUG-REPORTS.md) · [参与开发](CONTRIBUTING.md) · [安全](SECURITY.md) · [同步中继](https://github.com/kageroumado/piru-relay) · [English](README.md)。

<details>
<summary>致谢与数据来源</summary>

Piru 的名字和胶囊吉祥物来自原作者 [pharmacykitty](https://github.com/pharmacykitty)，由 [kageroumado](https://github.com/kageroumado) 继续维护。

资料库使用了 [substance.wiki](https://substance.wiki) 及其
[SubFxOnEx](https://github.com/Di-lemma/SubFxOnEx) 本体（LGPL-2.1）、
[PsychonautWiki](https://psychonautwiki.org)（CC BY-SA 4.0）、[FreeOD Wiki](https://freeodwiki.org)
（CC BY-SA 4.0）、[dose.wiki](https://dose.wiki)（CC0 1.0）、[TripSit](https://tripsit.me)、
[DailyMed](https://dailymed.nlm.nih.gov)、[PubChem](https://pubchem.ncbi.nlm.nih.gov)、
[Wikidata](https://www.wikidata.org)，以及 app 中引用的同行评审文献。

</details>
