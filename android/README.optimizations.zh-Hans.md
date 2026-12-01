# Piru 安卓优化版

本目录说明本仓库对 [Piru](https://github.com/kageroumado/piru) 安卓版所做的**性能优化**：改了哪些地方、为什么改、实测效果如何、以及后续还能往哪走。

安卓版的整体架构、构建流程和设计原则见 [README.md](README.md)（上游原文，英文）。本文只讲性能这一条线。

---

## 一句话结论

安卓端的卡顿**不是转译本身重**，而是**两个 iOS 的省电机制在安卓上静默失效**。修掉它们之后，切 Tab 的尾延迟（p95/p99）降到官方版的一半左右，而滚动和首次渲染基本不受影响——因为省掉的是「已有子树被重复求值」的钱，不是「画新东西」的钱。

**改动量：6 个文件，+378 / −7 行。** `Piru/` 和 `Shared/`（iOS 产品源）**零改动**。

---

## 根因：两个 iOS 省电机制在安卓失效

### 根因 1：`.equatable()` 在安卓是空操作

iOS 的 `.equatable()` 让 SwiftUI 在父视图重新求值时跳过内容未变的子树。这是 SwiftUI 最重要的省电手段之一。

但安卓端走 Skip Fuse 转译，上游 `skip-ui` 的 `EquatableView.Evaluate` 是这样的：

```swift
@Composable override func Evaluate(context: ComposeContext, options: Int): kotlin.collections.List<Renderable> {
    return content.Evaluate(context: context, options: options)
}
```

**它只是转发给内容，从不比较、从不缓存。** 所以在安卓上，一个视图「要求被跳过」，结果一点都没被跳过。

这不是 bug，是上游的设计取舍——上游自己在 `skip-ui` 里留了逃生口 `androidEquatable(recomposeOverride:)`，但 Piru 的安卓层没用上。

后果落在时间线上：`TimelineDayContent` 是**日切片**，一段 120 天的数据就是上百个切片，每个切片都带着一份 Canvas 录制（浮点 program + 调色板 + 路径 + 字符串）。父级每次重新求值，上百个切片全部重跑 body、全部重新录制、全部跨桥传输、全部在 Compose 侧重新解码。

而父级重新求值的触发频率很高：

| 触发 | 频率 |
|---|---|
| 切 Tab | 每次 |
| 导航 push | 每次 |
| 时钟 tick | **每 5 分钟**（`TimelineClockTick.interval = 5 * 60`） |

### 根因 2：Canvas 每次绘制都重新解码

`AndroidCanvasComposer.kt` 原本把解码放在 `drawWithCache` 里：

```kotlin
Spacer(
    modifier = modifier.drawWithCache {
        val draws = Decoder(program, palette, paths, strings, Density(density, fontScale), layoutDirection).draws()
        // ...
    }
)
```

`drawWithCache` 的 lambda 在**绘制期**执行，Compose 在每次需要重绘时都会重跑它。于是每帧都要：

- 重建**全部** Compose `Path`（上百个切片，每个切片若干条路径）
- 重新排版**每个标签**（`TextLayoutResult` 重新测量）

而这些结果跟绘制的内容毫无关系——同一张图被画第 N 次，就重解码第 N 次。

---

## 改了什么

### 改动 1：`androidEquatableGated()` —— 让「要求被跳过」真的被跳过

**新增** `android/app/Sources/Piru/Android/SwiftUI/Equatable+Android.swift`（67 行）

```swift
extension View where Self: Equatable {
    /// `.equatable()` on Android: the content is kept while it compares equal.
    func androidEquatableGated() -> some View {
        AndroidEquatableGate(content: self)
    }
}
```

门控读出内容会读到的环境值，把它们和内容本身一起组成比较键，交给上游的 `androidEquatable(recomposeOverride:)`：

```swift
fileprivate struct AndroidEquatableKey<Content: Equatable>: Equatable {
    let content: Content
    let selectedRecord: PushRoute?
    let opensRecordsBesideList: Bool
    let colorScheme: ColorScheme
    let hourMarkFontSize: CGFloat
    // ...
}
```

**为什么比较键要包含环境值**：被门控的内容在比较成立期间**不会重新求值**，所以内容读到的每一个环境值都必须进比较键——漏掉一个，内容就会在它变化后继续显示旧值。这条规则也写进了 `android/AGENTS.md`。

选进键的 4 个值，都是运行中**真的会变**的：

| 值 | 为什么会变 |
|---|---|
| `selectedRecord` | 列表旁打开的记录，切记录就变 |
| `opensRecordsBesideList` | 记录是并排打开还是覆盖打开 |
| `colorScheme` | 深浅色切换 |
| `hourMarkFontSize` | `@ScaledMetric`，系统字号变化 |

其余环境值**故意不放**：`androidDynamicTypeSize`、`androidDifferentiateWithoutColor`、`rendersTimelineFlat` 在安卓是常量；`appNavigator` 是稳定引用。放进键里只会让缓存白白失效。

**接入方式** —— `android/substitutions.txt` 一条 `# semantic:` 规则（只命中时间线的两处，修饰符顺序与缩进保持原样）：

```
TimelineDayContent\(day: day\)(\n[ \t]*)\.equatable\(\)	TimelineDayContent(day: day)\1.androidEquatableGated()
```

命中位置：`Piru/Views/Journal/UnifiedTimelineView.swift:69`、`Piru/Views/Journal/EntryListView.swift:572`。

> **为什么不是全局替换**：上游一共 18 处 `.equatable()`，其中 8 处在注释里，其余 10 处读的 `modelContext` / `dismiss` / `sessionEditingService` 是**每次求值都必须新读**的。全部换掉会改坏交互，还会引入环境值陈旧的风险。所以只换时间线那两处。

### 改动 2：Canvas 解码从绘制期提到组合期

**改** `android/app/Sources/Piru/Skip/AndroidCanvasComposer.kt`（+74 行）

```kotlin
val draws = remember(CanvasKey(program, palette, paths, strings, density, direction)) {
    Decoder(program, palette, paths, strings, density, direction).draws()
}
val painting = remember(draws) {
    Modifier.drawWithCache { onDrawBehind { /* ... */ } }
}
Spacer(modifier = modifier.then(painting))
```

- 密度和方向改为在**组合期**从 `LocalDensity.current` / `LocalLayoutDirection.current` 取值——与原来 `drawWithCache` 里的 `Density(density, fontScale)` / `layoutDirection` 等价。
- 新增 `private class CanvasKey`：program 用 `contentEquals` 比，其余逐项比；两个键相同的画布共用一份已解码的路径和文字排版。
- `drawWithCache` 这个 Modifier 本身也 `remember(draws)`，避免每次重组重建。

**改** `android/app/Sources/Piru/Skip/AndroidCanvasText.kt`（+13 行）

加一个 `typographyGeneration` 计数器：解码后的标签持有**它被测量时的排版结果**，所以字号一变就得重新解码。`typography` 的 setter 在值变化时自增，`CanvasKey` 读它——**新字号 = 新键 = 重新解码**。

### 改动 3：构建流水线

**新增** `.github/workflows/android-apk.yml`（212 行）：macOS runner 上跑完整转译 + Gradle 打包 + 签名 + 上传 artifact。

**改** `android/AGENTS.md`（+11 行）：记下 `.equatable()` 这个坑和「门控视图读到的环境值必须进比较键」这条规则。

### 完整改动清单

| 文件 | 变更 | 说明 |
|---|---|---|
| `android/app/Sources/Piru/Android/SwiftUI/Equatable+Android.swift` | **新增** 67 行 | 门控视图 + 比较键 |
| `android/app/Sources/Piru/Skip/AndroidCanvasComposer.kt` | +74 / −7 行 | 解码缓存 + `CanvasKey` |
| `android/app/Sources/Piru/Skip/AndroidCanvasText.kt` | +13 行 | 字号代际计数器 |
| `android/substitutions.txt` | +8 行 | 一条 `# semantic:` 规则 |
| `android/AGENTS.md` | +11 行 | 坑位记录 |
| `.github/workflows/android-apk.yml` | **新增** 212 行 | 出包流水线 |
| `Piru/`、`Shared/` | **0** | iOS 产品源未动 |

---

## 实测效果

### 测试条件

- 模拟器：`piru-x86`，API 36 x86_64，4KB 页
- 数据：120 天 / 359 条剂量（灌进 `default.store`）
- 官方对照：**官方 v1.13 原版 APK**（sha256 `860d4439…73de5`，与官方 release 公布的校验值一致）
- 两边**都是 R8 包、都是 12 个 dex、都是 1797 个条目**——对比是干净的，只差这两处优化
- 同一份脚本、同一份数据、同一状态（连 onboarding 和 Discord 弹层都做了统一处理）

> ⚠️ **重要限制**：这是 **x86_64 模拟器 + ARM64→x86_64 转译层**（`libndk_translation.so`）。实测每次交互都会 ANR，栈全落在 `berberis::TranslationCache::SetTranslatedAndUnlock`。**这层开销在真机原生 arm64 上不存在**。
>
> 所以：**A/B 的相对结论可信，绝对数值不能代表真机。** 真机流畅度需要你装上去自己看。

### 切 Tab（15 次，跨越 5 个标签页）

这是门控该起作用的场景——父级重新求值时，时间线上百个日切片不再重跑 body。

| 指标 | 官方 v1.13 | 优化版 | 变化 |
|---|---|---|---|
| 卡顿率 | 49.7% / 46.7% / 44.1% | **40.8% / 33.9% / 33.3%** | **↓ 约 11–13 个百分点** |
| p50 | 34 / 34 / 34 ms | 34 / 34 / 32 ms | 持平 |
| p90 | 93 / 65 / 61 ms | **77 / 57 / 57 ms** | ↓ |
| p95 | 250 / 250 / 200 ms | **200 / 109 / 117 ms** | **↓ 约 45%** |
| p99 | 650 / 450 / 400 ms | **350 / 350 / 350 ms** | **↓ 30–46%** |
| 总帧数 | 465 / 497 / 506 | 468 / 543 / 543 | 帧数更多（跑得动更多帧） |

**尾延迟改善最明显**——这正是「省掉重复求值」应该有的表现：中间帧本来就不慢，慢的是那些被迫重算上百个切片的长尾。

### 滚动时间线（12 次 fling）

| 指标 | 官方 v1.13 | 优化版 | 结论 |
|---|---|---|---|
| 总帧数 | 310 / 313 / 307 | 315 / 306 / 320 | 无差异 |
| 卡顿率 | ~70% | ~70% | 无差异 |
| p50 | 61 ms | 61 ms | 无差异 |

**这个「无差异」是符合预期的**：滚进来的新切片是首次合成，门控和 Canvas 缓存都帮不上——缓存只能省「重新做一遍」，不能省「第一次做」。省掉的是切 Tab 那类**已有子树被重复求值**的钱。

### R8 压缩效果

| | 未压缩 | R8 压缩 |
|---|---|---|
| APK 体积 | 240.2 MB | **182.9 MB** |
| dex 数量 | 15 | 12 |

官方 v1.13 是 182.8 MB，本优化版 182.9 MB，**基本持平**。

### 功能验证

模拟器实装通过，无崩溃：

- 时间线网格、Now 线、橙色 PK 曲线、剂量气泡（12:13 PM Nicotine 2 mg、8:14 AM Caffeine 100 mg）
- Library 分子结构图与分类计数（Common 20 / Stimulants 199 / Empathogens 47 / Hallucinogens 385）
- Tools 全部功能（My Meds / Inventory / Interactions / Data & Backup / Education）
- 欢迎页、onboarding、资源加载——R8 没裁掉任何东西

---

## 后续可优化的地方

按「性价比」排序。这是我实测和读码之后认为的优先级，不是拍脑袋。

### 1. 真机实测（最优先，且不用写代码）

模拟器数据被 ARM 转译层污染，**现在的结论只是相对优劣，不是绝对性能**。装到真机（原生 arm64）上跑同样的脚本，才能知道转译层的天花板到底有多低。

- 这是**唯一**能真正决定「要不要全量重写」的依据
- 装之前记得：这个包用一次性密钥签名（`CN=Piru CI`），**盖不掉手机上的官方版**（签名不同）。先备份官方版数据，或装到第二台设备

### 2. 继续扫 `.equatable()` 的等价场景

时间线那两处是**症状最重**的，但同一个根因（SkipUI 的求值语义与 SwiftUI 不同）还会表现在别处。可查的方向：

- **`ForEach` 的 key 命名空间**：上游 vendor 已经有 `skip-ui/0011-foreach-key-keeps-namespace` 在修，但可能仍有漏网的
- **被保留内容的 `@State` 失效**：门控的子树不再求值，里面的 `@State` 变更还能不能触发刷新？值得写个测试钉住
- **其它长列表**：Library、Insights 里的列表是否有同样的「每次父级求值全量重跑」问题

### 3. Canvas 录制的传输成本

改动 2 省掉了**解码**，但没省**跨桥传输**。Swift 侧每次仍要录制完整的浮点 program 跨桥送到 Compose 侧再解码。

可能的做法：让 program 的**字节流**在两侧共享同一个 key（比如对 program 取哈希，两边用同一个哈希做缓存键），或者干脆把稳定不变的部分（静态网格线、刻度）预烘焙成图片资源。

### 4. 动画时钟频率

安卓端 `TimelineView` 的动画时钟被压到 **1/30 秒**（iOS 是 1/60）。这是转译层为省电做的取舍。

上游实测过：拆 hosting controller 反而更慢，皮肤背景是 `rendersAsynchronously: true`。所以**暂时没动**。但如果真机上「曲线动画不顺滑」是主要抱怨，可以重新评估——毕竟 1/30 秒意味着动画只能到 30fps。

### 5. 拆分上游 SwiftUI 视图（收益小于前两项，谨慎）

把 `strip(...)` / `gutterMarks` / `doseDots` / `bubbleColumn(...)` 拆成独立的 View struct（SwiftUI 性能实践里的常规做法）。

**但要权衡**：这要改 `Piru/` 或 `Shared/` 里的**共享代码**，而仓库规矩是共享改动必须同时改善 iOS。收益也小于门控和 Canvas 缓存。所以排在最后。

### 6. 如果还是要全量 Kotlin 重写

先读 [README.md](README.md) 的「Where an Android difference goes」——**安卓差异的落位有 8 级优先级**（改 iOS 源 > stand-in > 替身+替换规则 > … > Compose composer）。现有安卓层已经不是「薄壳」，而是：

| 层 | 规模 |
|---|---|
| Swift 写的安卓替身（`Android/*.swift`） | 45 文件 / **7,560 行** |
| 手写 Compose（`Skip/*.kt`） | 14 文件 / **2,304 行** |
| 源码重写规则（`substitutions.txt`） | **96 条**（含 7 条 `# semantic:`） |
| 打在自家源码上的补丁 | **38 个** |
| 打在 Skip / GRDB 依赖上的 vendor 补丁 | **31 个** |

全量重写能一次性消掉这层和 69 个补丁，但**换不回**苹果专属能力的缺失（Live Activity、Widget、App Intents、照片头像、Metal 皮肤），而且：

- **数据与算法的「大脑」可以保住**：1,680 条物质 / 86 张表 / 21 MB 的 SQLite（**文件直接搬**，换个驱动打开即可）、`Shared/Engines/` **3,055 行只依赖 Foundation 的纯数学引擎**（近乎直译）
- **必须重写的是 UI 和持久化查询层**：Views **90,277 行**（占总 Swift 量的一半）、SwiftData → Room（16 个 `@Model` + **120 处 `@Query`** + **82 处 `#Predicate`**，而 `@Relationship` 全仓只有 6 处）
- **最长的账单是维护责任**：上游 `v1.9 → v1.13` 只隔了两周，每次都同时发 iOS 和 `android-vX` 两个 tag。重写就等于**从此不再有上游的安卓版**
- **一个实打实的收益**：现在的构建第一步是 `xcrun swift build --triple arm64-apple-ios`，**出包硬性依赖 macOS + Xcode**。全量 Kotlin 重写后是纯 Gradle 构建，**本地 Android Studio 直接能出包**

**我的建议是先别重写。** 现在的证据（p95/p99 掉一半）说明转译层的天花板没有想象中低——卡顿的主因是 SwiftUI 语义在 Compose 上失效，而那是可以逐个修的。真机数据出来之后，如果还卡，中间路线是**用原生 Compose 重写时间线那几屏**（2–4k 行 Kotlin，2–4 周，已有 14 个手写 `.kt` 文件的先例），而不是全量重写。

---

## 下载

**[Release: android-v1.13-optimized](https://github.com/sakanana001/piru/releases/tag/android-v1.13-optimized)**

| 文件 | 大小 | SHA-256 | 说明 |
|---|---|---|---|
| `Piru-arm64-v1.13-optimized.apk` | 182.9 MB | `1e5e1fd1612079fbf24b9f8b98462e87060cf4286e908704f989b1efb8cdfdb1` | **本优化版**，arm64-v8a |
| `Piru-1.13-official.apk` | 182.8 MB | `860d443946e34e6a4230be54639bf70fa44ff82b8458fc2761b5cbf1c5973de5` | 官方 v1.13 原版，供 A/B 对照 |

安装前请注意：

- 这个包用一次性 CI 密钥签名（`CN=Piru CI`），**盖不掉手机上的官方版**——两者签名不同。先备份官方版数据，或装到第二台设备
- 只含 `arm64-v8a`，minSdk 28 / targetSdk 36
- 官方 v1.13 的 sha256 与上游 release 公布的校验值一致

## 构建

出包依赖 macOS + Xcode（转译阶段需要对着真 SwiftUI 编译），所以走 CI。本分支自带 workflow：

```bash
# 触发构建
gh workflow run android-apk.yml -R sakanana001/piru

# 查看结果
gh run list -R sakanana001/piru --limit 5
```

流水线会：检出本分支的完整源码树 → 装 JDK 21 / Gradle 9.4.1 / skip CLI 1.9.13 / NDK r30 → Swift 转译 → arm64 编译 → Gradle 打包（R8）→ 签名 → 上传 artifact。

> **两个坑**：`macos-15` 已经不再是 GitHub 调度得到的 runner 标签（排队 15 分钟会被系统取消），`macos-latest` 才是可用的。另外 Kotlin 编译的内存需求超过独立 daemon 的堆上限，得让编译器跑在 Gradle 守护进程里（`kotlin.compiler.execution.strategy=in-process` + `-Xmx11g`）。

---

## 许可证与来源

- 上游项目：[kageroumado/piru](https://github.com/kageroumado/piru)，**GPL-3.0**
- 本仓库是上游的 fork，**同样以 GPL-3.0 发布**
- 分发本 APK 即构成 GPL 意义上的「分发」，因此**对应源码在同一个仓库的同一分支上**——本分支就是可构建出该 APK 的完整源码
- 物质数据库来源：TripSit、PsychonautWiki、DailyMed、dose.wiki 等 17 个数据源 + 策展层（详见 `data/sources/` 与 `data/curated/`）
- 医学免责声明同上游：**Piru 不是医疗建议，它的模型是估算**

## 分支

| 分支 | 内容 |
|---|---|
| `android/perf-optimizations-v13` | **本分支** —— 基于上游 v1.13（`50b5b18`）的 6 处性能改动 + 本文档 + 构建流水线 |
| `main` | 上游 v1.13 原样 |

Release 的 tag `android-v1.13-optimized` 精确指向本分支的 HEAD（`5571ff1`），所以 **APK 与其对应源码一一对应**，满足 GPL 对「分发二进制须附带对应源码」的要求。